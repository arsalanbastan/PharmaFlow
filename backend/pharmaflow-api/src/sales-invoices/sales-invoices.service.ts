import { Prisma } from '@prisma/client';
import { createHash } from 'node:crypto';
import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';

import { AuditLogService } from '../audit/audit-log.service';
import { PrismaService } from '../database/prisma/prisma.service';
import { CreateSalesInvoiceDto } from './dto/create-sales-invoice.dto';
import { verifyPosReceipt } from '../staff-settings/pos-crypto';
import { UpdateSalesInvoiceProfileDto } from './dto/update-sales-invoice-profile.dto';

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const PAGE_SIZES = new Set([25, 50, 100]);

type SalesInvoiceFilters = {
  q?: string;
  page?: string;
  pageSize?: string;
};

@Injectable()
export class SalesInvoicesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly auditLog: AuditLogService,
  ) {}

  async profile() {
    try {
      return await this.prisma.salesInvoiceProfile.upsert({
        where: { id: 'default' },
        create: { id: 'default', sellerName: 'داروخانه دکتر خسروانی', manualServiceTariff: 81000, freeServiceTariff: 727000 },
        update: {},
      });
    } catch (error) {
      // Concurrent first use can race on the singleton insert.
      if (!(error instanceof Prisma.PrismaClientKnownRequestError) || error.code !== 'P2002') throw error;
      const existing = await this.prisma.salesInvoiceProfile.findUnique({ where: { id: 'default' } });
      if (!existing) throw error;
      return existing;
    }
  }

  updateProfile(dto: UpdateSalesInvoiceProfileDto) {
    const sellerName = dto.sellerName.trim();
    if (sellerName.length === 0) {
      throw new BadRequestException('sellerName is required.');
    }

    const data = {
      sellerName,
      legalName: this.optional(dto.legalName),
      nationalId: this.optional(dto.nationalId),
      economicCode: this.optional(dto.economicCode),
      phone: this.optional(dto.phone),
      address: this.optional(dto.address),
      logoData: this.optional(dto.logoData),
      ...(dto.manualServiceTariff == null ? {} : { manualServiceTariff: new Prisma.Decimal(dto.manualServiceTariff) }),
      ...(dto.freeServiceTariff == null ? {} : { freeServiceTariff: new Prisma.Decimal(dto.freeServiceTariff) }),
    };

    return this.prisma.salesInvoiceProfile.upsert({
      where: { id: 'default' },
      create: { id: 'default', ...data },
      update: data,
    });
  }

  async findAll(filters: SalesInvoiceFilters = {}) {
    const page = this.positiveInteger(filters.page, 'page') ?? 1;
    const pageSize = this.pageSize(filters.pageSize);
    const q = filters.q?.trim();
    const where: Prisma.SalesInvoiceWhereInput = q
      ? {
          OR: [
            { invoiceNumber: { contains: q, mode: 'insensitive' } },
            { buyerName: { contains: q, mode: 'insensitive' } },
            { buyerPhone: { contains: q, mode: 'insensitive' } },
            { buyerNationalId: { contains: q, mode: 'insensitive' } },
          ],
        }
      : {};
    const totalCount = await this.prisma.salesInvoice.count({ where });
    const totalPages = Math.max(1, Math.ceil(totalCount / pageSize));
    const boundedPage = Math.min(page, totalPages);
    const rows = await this.prisma.salesInvoice.findMany({
      where,
      select: {
        id: true,
        sequence: true,
        invoiceNumber: true,
        issueDate: true,
        buyerName: true,
        buyerPhone: true,
        subtotal: true,
        discount: true,
        payableAmount: true,
        invoiceType: true,
        serviceTariff: true,
        status: true,
        createdAt: true,
        _count: { select: { items: true } },
      },
      orderBy: [{ issueDate: 'desc' }, { sequence: 'desc' }],
      skip: (boundedPage - 1) * pageSize,
      take: pageSize,
    });

    return {
      items: rows.map((row) => ({
        id: row.id,
        sequence: row.sequence.toString(),
        invoiceNumber: row.invoiceNumber,
        issueDate: row.issueDate,
        buyerName: row.buyerName,
        buyerPhone: row.buyerPhone,
        subtotal: row.subtotal.toString(),
        discount: row.discount.toString(),
        payableAmount: row.payableAmount.toString(),
        invoiceType: row.invoiceType,
        serviceTariff: row.serviceTariff.toString(),
        status: row.status,
        itemCount: row._count.items,
        createdAt: row.createdAt,
      })),
      page: boundedPage,
      pageSize,
      totalCount,
      totalPages,
    };
  }

  async findOne(id: string) {
    const normalized = id.trim();
    if (!UUID_PATTERN.test(normalized)) {
      throw new BadRequestException('Invalid sales invoice id.');
    }

    const invoice = await this.prisma.salesInvoice.findUnique({
      where: { id: normalized },
      include: { items: { orderBy: { createdAt: 'asc' } } },
    });
    if (invoice == null) {
      throw new NotFoundException('Sales invoice not found.');
    }

    return this.serializeInvoice(invoice);
  }

  async createCompanySale(dto: CreateSalesInvoiceDto) {
    if (!dto.buyerCompanyId || !dto.accountingRequestId ||
        !UUID_PATTERN.test(dto.buyerCompanyId) || !UUID_PATTERN.test(dto.accountingRequestId) ||
        !['CASH','CREDIT'].includes(dto.settlementMode ?? '')) {
      throw new BadRequestException('Company, settlement mode and unique request ID are required.');
    }
    if (dto.posPayment != null) throw new BadRequestException('Company sales currently require manual confirmation of cash or credit.');
    const canonical = (value: any): any => Array.isArray(value) ? value.map(canonical) :
      value != null && typeof value === 'object' ? Object.fromEntries(Object.keys(value).sort()
        .filter(key => value[key] !== undefined).map(key => [key, canonical(value[key])])) : value;
    const hash = createHash('sha256').update(JSON.stringify(canonical(dto))).digest('hex');
    const replay = async () => {
      const row = await this.prisma.salesInvoice.findUnique({where:{id:dto.accountingRequestId!},include:{items:{orderBy:{createdAt:'asc'}}}});
      if (row && row.accountingRequestHash !== hash) throw new ConflictException('Sales request ID already used with different data.');
      return row ? this.serializeInvoice(row) : null;
    };
    const previous = await replay();
    if (previous) return previous;
    try {
      return await this.create(dto, hash);
    } catch (error) {
      const committed = await replay();
      if (committed) return committed;
      throw error;
    }
  }

  async create(dto: CreateSalesInvoiceDto, accountingRequestHash?: string) {
    const companySale = accountingRequestHash != null;
    if (!companySale && (dto.buyerCompanyId != null || dto.settlementMode != null || dto.accountingRequestId != null)) {
      throw new BadRequestException('Company sales require the Manager endpoint.');
    }
    const buyerName = dto.buyerName?.trim() ?? '';

    const catalogIds = dto.items.map((item) => item.catalogItemId);
    if (new Set(catalogIds).size !== catalogIds.length) {
      throw new BadRequestException(
        'Duplicate catalog items are not allowed in one invoice.',
      );
    }

    const [profile, catalogItems] = await Promise.all([
      this.profile(),
      this.prisma.arsenCatalogItem.findMany({
        where: { id: { in: catalogIds }, isActive: true },
      }),
    ]);
    if (catalogItems.length !== catalogIds.length) {
      throw new BadRequestException(
        'One or more selected catalog items are unavailable.',
      );
    }

    const byId = new Map(catalogItems.map((item) => [item.id, item]));
    const invoiceType = dto.invoiceType ?? 'LEGACY';
    const containsDrug = catalogItems.some((item) => item.category === 'DRUG');
    const serviceTariff = !containsDrug || invoiceType === 'GOODS' || invoiceType === 'LEGACY'
      ? new Prisma.Decimal(0)
      : new Prisma.Decimal((invoiceType === 'OTC' || invoiceType === 'MANUAL') ? profile.manualServiceTariff : profile.freeServiceTariff);
    let subtotal = new Prisma.Decimal(0);
    const items = dto.items.map((requested) => {
      const catalog = byId.get(requested.catalogItemId)!;
      const quantity = new Prisma.Decimal(requested.quantity);
      const unitPrice = new Prisma.Decimal(requested.unitPrice);
      const lineDiscount = new Prisma.Decimal(requested.lineDiscount ?? 0);
      const gross = quantity.mul(unitPrice);
      if (lineDiscount.gt(gross)) {
        throw new BadRequestException(
          'An item discount cannot exceed its gross amount.',
        );
      }
      const lineTotal = gross.minus(lineDiscount);
      subtotal = subtotal.plus(lineTotal);
      const genericName = catalog.genericName?.trim() || catalog.persianName?.trim() ||
        catalog.persianBrandName?.trim() || `Arsen #${catalog.arsenDrugId.toString()}`;
      const brandName = catalog.persianBrandName?.trim() || catalog.brandName?.trim();
      const itemName = [
        genericName,
        catalog.shapeName?.trim(),
        catalog.unit?.trim(),
        brandName,
      ].filter((value, index, values) => Boolean(value) && values.indexOf(value) === index).join(' • ');

      return {
        catalogItemId: catalog.id,
        arsenDrugId: catalog.arsenDrugId,
        itemName,
        unit: catalog.unit,
        quantity,
        unitPrice,
        lineDiscount,
        lineTotal,
      };
    });

    const discount = new Prisma.Decimal(dto.discount ?? 0);
    if (discount.gt(subtotal.plus(serviceTariff))) {
      throw new BadRequestException('Invoice discount cannot exceed the invoice total.');
    }
    const payableAmount = subtotal.plus(serviceTariff).minus(discount);

    let posPayment: null | {
      requestId: string;
      status: string;
      deviceId: string;
      deviceName: string;
      terminalId: string;
      traceNumber: string | null;
      rrn: string | null;
      responseCode: string;
      responseDescription: string | null;
      paidAmount: Prisma.Decimal;
      paidAt: Date;
    } = null;

    if (dto.posPayment != null) {
      const receipt = verifyPosReceipt(dto.posPayment.receipt);
      if (receipt.deviceId !== dto.posPayment.deviceId.trim() ||
          receipt.terminalId !== dto.posPayment.terminalId.trim() ||
          receipt.amount !== dto.posPayment.paidAmount) {
        throw new BadRequestException('POS receipt does not match the invoice payment.');
      }
      const configuredDevices = await this.prisma.staffWebSettings.findUnique({ where: { id: 'default' } });
      const saved = configuredDevices?.posDevices;
      const deviceIsKnown = Array.isArray(saved) && saved.some((item) => {
        if (item == null || typeof item !== 'object' || Array.isArray(item)) return false;
        const entry = item as Prisma.JsonObject;
        return String(entry.id ?? '') === receipt.deviceId &&
          String(entry.terminalId ?? '') === receipt.terminalId;
      });
      if (!deviceIsKnown) {
        throw new BadRequestException('POS receipt device is not registered.');
      }
      const paidAmount = new Prisma.Decimal(receipt.amount);
      if (!paidAmount.equals(payableAmount)) {
        throw new BadRequestException('POS paid amount must equal the invoice payable amount.');
      }
      posPayment = {
        requestId: receipt.requestId,
        status: 'SUCCESS',
        deviceId: dto.posPayment.deviceId.trim(),
        deviceName: dto.posPayment.deviceName.trim(),
        terminalId: dto.posPayment.terminalId.trim(),
        traceNumber: this.optional(receipt.traceNumber),
        rrn: this.optional(receipt.rrn),
        responseCode: receipt.responseCode,
        responseDescription: this.optional(receipt.responseDescription),
        paidAmount,
        paidAt: new Date(receipt.paidAt),
      };
    }

    return this.prisma.$transaction(async (tx) => {
      const company = companySale ? await tx.company.findFirst({where:{id:dto.buyerCompanyId!,deletedAt:null,archivedAt:null}}) : null;
      if (companySale && !company) throw new NotFoundException('Company not found.');
      const issueDate = new Date(dto.issueDate);
      const effectiveIso = new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Tehran',year:'numeric',month:'2-digit',day:'2-digit'}).format(issueDate);
      const today = new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Tehran',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
      if (companySale && effectiveIso !== today) throw new BadRequestException('Company sale date must be today.');
      if (companySale && (payableAmount.lte(0) || payableAmount.decimalPlaces() > 4)) throw new BadRequestException('Company sale requires a positive exact payable amount.');
      const created = await tx.salesInvoice.create({
        data: {
          issueDate,
          invoiceType,
          serviceTariff,
          buyerName: company?.name ?? buyerName,
          ...(companySale ? {id:dto.accountingRequestId!,buyerCompanyId:company!.id,settlementMode:dto.settlementMode!,accountingRequestHash} : {}),
          buyerNationalId: this.optional(dto.buyerNationalId),
          buyerPhone: this.optional(dto.buyerPhone),
          buyerAddress: this.optional(dto.buyerAddress),
          sellerName: profile.sellerName,
          sellerLegalName: profile.legalName,
          sellerNationalId: profile.nationalId,
          sellerEconomicCode: profile.economicCode,
          sellerPhone: profile.phone,
          sellerAddress: profile.address,
          sellerLogoData: profile.logoData,
          subtotal,
          discount,
          payableAmount,
          notes: this.optional(dto.notes),
          ...(posPayment == null
            ? {}
            : {
                posPaymentRequestId: posPayment.requestId,
                posPaymentStatus: posPayment.status,
                posPaymentDeviceId: posPayment.deviceId,
                posPaymentDeviceName: posPayment.deviceName,
                posPaymentTerminalId: posPayment.terminalId,
                posPaymentTraceNumber: posPayment.traceNumber,
                posPaymentRrn: posPayment.rrn,
                posPaymentResponseCode: posPayment.responseCode,
                posPaymentResponseDescription: posPayment.responseDescription,
                posPaymentPaidAmount: posPayment.paidAmount,
                posPaymentAt: posPayment.paidAt,
              }),
          items: { create: items },
        },
        include: { items: { orderBy: { createdAt: 'asc' } } },
      });
      const invoiceNumber = `PF-${created.sequence.toString().padStart(8, '0')}`;
      const updated = await tx.salesInvoice.update({
        where: { id: created.id },
        data: { invoiceNumber },
        include: { items: { orderBy: { createdAt: 'asc' } } },
      });
      if (company && dto.settlementMode === 'CREDIT') {
        const entry = await tx.companyReceivableEntry.create({data:{
          id: updated.id,companyId:company.id,kind:'RECEIVABLE',amount:payableAmount,
          effectiveDate:new Date(effectiveIso+'T00:00:00Z'),reference:invoiceNumber,
          description:'مطالبه ناشی از فروش نسیه فارمافلو',
        }});
        await this.auditLog.record({action:'CREATE_COMPANY_RECEIVABLE_ENTRY',entityType:'COMPANY_RECEIVABLE_ENTRY',entityId:entry.id,after:entry},tx);
      }
      await this.auditLog.record(
        {
          action: 'CREATE_SALES_INVOICE',
          entityType: 'SALES_INVOICE',
          entityId: updated.id,
          after: {
            invoiceNumber,
            buyerName: company?.name ?? buyerName,
            ...(companySale ? {buyerCompanyId:company!.id,settlementMode:dto.settlementMode} : {}),
            payableAmount: payableAmount.toString(),
            itemCount: items.length,
            ...(posPayment == null
              ? {}
              : {
                  posPayment: {
                    deviceName: posPayment.deviceName,
                    terminalId: posPayment.terminalId,
                    traceNumber: posPayment.traceNumber,
                    rrn: posPayment.rrn,
                    paidAmount: posPayment.paidAmount.toString(),
                  },
                }),
          },
        },
        tx,
      );
      return this.serializeInvoice(updated);
    });
  }

  private serializeInvoice(invoice: {
    id: string;
    sequence: bigint;
    invoiceNumber: string | null;
    issueDate: Date;
    invoiceType: string;
    serviceTariff: Prisma.Decimal;
    buyerName: string;
    buyerNationalId: string | null;
    buyerPhone: string | null;
    buyerAddress: string | null;
    sellerName: string;
    sellerLegalName: string | null;
    sellerNationalId: string | null;
    sellerEconomicCode: string | null;
    sellerPhone: string | null;
    sellerAddress: string | null;
    sellerLogoData: string | null;
    subtotal: Prisma.Decimal;
    discount: Prisma.Decimal;
    payableAmount: Prisma.Decimal;
    notes: string | null;
    posPaymentRequestId: string | null;
    posPaymentStatus: string | null;
    posPaymentDeviceId: string | null;
    posPaymentDeviceName: string | null;
    posPaymentTerminalId: string | null;
    posPaymentTraceNumber: string | null;
    posPaymentRrn: string | null;
    posPaymentResponseCode: string | null;
    posPaymentResponseDescription: string | null;
    posPaymentPaidAmount: Prisma.Decimal | null;
    posPaymentAt: Date | null;
    status: string;
    createdAt: Date;
    updatedAt: Date;
    items: Array<{
      id: string;
      catalogItemId: string | null;
      arsenDrugId: bigint | null;
      itemName: string;
      barcode: string | null;
      unit: string | null;
      quantity: Prisma.Decimal;
      unitPrice: Prisma.Decimal;
      lineDiscount: Prisma.Decimal;
      lineTotal: Prisma.Decimal;
    }>;
  }) {
    return {
      ...invoice,
      invoiceType: invoice.invoiceType ?? 'LEGACY',
      sequence: invoice.sequence.toString(),
      subtotal: invoice.subtotal.toString(),
      discount: invoice.discount.toString(),
      payableAmount: invoice.payableAmount.toString(),
      serviceTariff: (invoice.serviceTariff ?? new Prisma.Decimal(0)).toString(),
      posPaymentPaidAmount: invoice.posPaymentPaidAmount?.toString() ?? null,
      items: invoice.items.map((item) => ({
        ...item,
        arsenDrugId: item.arsenDrugId?.toString() ?? null,
        quantity: item.quantity.toString(),
        unitPrice: item.unitPrice.toString(),
        lineDiscount: item.lineDiscount.toString(),
        lineTotal: item.lineTotal.toString(),
      })),
    };
  }

  private optional(value: string | undefined): string | null {
    const normalized = value?.trim();
    return normalized == null || normalized.length === 0 ? null : normalized;
  }

  private positiveInteger(raw: string | undefined, field: string) {
    const normalized = raw?.trim();
    if (normalized == null || normalized.length === 0) {
      return null;
    }
    if (!/^\d+$/.test(normalized)) {
      throw new BadRequestException(`${field} must be a positive integer.`);
    }
    const value = Number(normalized);
    if (!Number.isSafeInteger(value) || value < 1) {
      throw new BadRequestException(`${field} must be a positive integer.`);
    }
    return value;
  }

  private pageSize(raw: string | undefined) {
    const value = this.positiveInteger(raw, 'pageSize') ?? 25;
    if (!PAGE_SIZES.has(value)) {
      throw new BadRequestException('pageSize must be one of 25, 50, or 100.');
    }
    return value;
  }
}
