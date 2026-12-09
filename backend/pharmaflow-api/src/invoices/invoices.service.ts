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
import {
  enqueueCashPaymentCreatedPush,
  enqueueChequeCreatedPush,
} from '../push/push-outbox.service';
import { CreateInvoiceSettlementDto } from './dto/create-invoice-settlement.dto';
import { invoiceDueDate, sourceDateToIso } from './invoice-due-date';
import { fiscalPurchaseSummary } from './fiscal-purchase-summary';
import { weightedMaturity } from './settlement-maturity';
import { manualAllocation, proportionalAllocation } from './settlement-allocation';

type InvoiceListFilters = {
  q?: string;
  companyId?: string;
  dateFrom?: string;
  dateTo?: string;
  page?: string;
  pageSize?: string;
};

const DEFAULT_PAGE_SIZE = 50;
const ALLOWED_PAGE_SIZES = new Set([25, 50, 100]);
const JALALI_DATE_PATTERN = /^\d{4}\/\d{2}\/\d{2}$/;
const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

@Injectable()
export class InvoicesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly auditLog: AuditLogService,
  ) {}

  async findAll(filters: InvoiceListFilters = {}) {
    const where = this.buildWhere(filters);
    const requestedPage = this.readPositiveInteger(filters.page, 'page') ?? 1;
    const pageSize = this.readPageSize(filters.pageSize);

    const totalCount = await this.prisma.arsenInvoice.count({ where });
    const totalPages = Math.max(1, Math.ceil(totalCount / pageSize));
    const page = Math.min(requestedPage, totalPages);
    const skip = (page - 1) * pageSize;

    const rows = await this.prisma.arsenInvoice.findMany({
      where,
      select: {
        id: true,
        arsenFactorId: true,
        invoiceNumber: true,
        invoiceDate: true,
        settlementDate: true,
        factorDocType: true,
        factorDocTypeName: true,
        factorPayablePrice: true,
        paymentDays: true,
        itemCount: true,
        isDeletedInArsen: true,
        chequeAllocations: {
          where: { cheque: { deletedAt: null, AND: [{ OR: [{ clearingStatus: null }, { clearingStatus: { notIn: ['BOUNCED', 'VOIDED'] } }] }], OR: [{ status: null }, { status: { notIn: ['CANCELLED', 'Cancelled', 'BOUNCED', 'VOIDED'] } }] } },
          select: { amount: true },
        },
        cashPaymentAllocations: {
          where: { cashPayment: { deletedAt: null } },
          select: { amount: true },
        },
        discountAllocations: {
          select: { amount: true },
        },
        offsetAllocations: { select: { amount: true } },
        company: {
          select: {
            id: true,
            name: true,
          },
        },
      },
      orderBy: {
        ingestSequence: 'desc',
      },
      skip,
      take: pageSize,
    });

    return {
      items: rows.map((row) => {
        const payment = this.paymentSummary(row);

        return {
          id: row.id,
          arsenFactorId: row.arsenFactorId,
          invoiceNumber: row.invoiceNumber,
          invoiceDate: row.invoiceDate,
          settlementDate: row.settlementDate,
          dueDate: invoiceDueDate(row),
          factorDocType: row.factorDocType,
          factorDocTypeName: row.factorDocTypeName,
          factorPayablePrice: this.decimalString(row.factorPayablePrice),
          paymentDays: row.paymentDays,
          itemCount: row.itemCount,
          isDeletedInArsen: row.isDeletedInArsen,
          ...payment,
          company: row.company,
        };
      }),
      page,
      pageSize,
      totalCount,
      totalPages,
    };
  }

  async accountingSummary(companyId: string, yearText: string) {
    if (!UUID_PATTERN.test(companyId) || !/^\d{4}$/.test(yearText)) throw new BadRequestException('Invalid company or fiscal year.');
    const year = Number(yearText);
    if (year < 1300 || year >= 1500) throw new BadRequestException('Invalid fiscal year.');
    const start = sourceDateToIso(year + '/01/01')!;
    const end = sourceDateToIso((year + 1) + '/01/01')!;
    const civilDate = (date: Date) => new Intl.DateTimeFormat('en-CA', {timeZone: 'Asia/Tehran', year: 'numeric', month: '2-digit', day: '2-digit'}).formatToParts(date);
    const dateString = (date: Date) => {
      const parts = civilDate(date);
      return ['year','month','day'].map(key => parts.find(part => part.type === key)!.value).join('-');
    };
    const rows = await this.prisma.arsenInvoice.findMany({
      where: { companyId, isDeletedInArsen: false },
      select: {
        id: true, invoiceDate: true, factorDocType: true, factorPayablePrice: true,
        chequeAllocations: { where: { cheque: { deletedAt: null, AND: [{ OR: [{ clearingStatus: null }, { clearingStatus: { notIn: ['BOUNCED', 'VOIDED'] } }] }], OR: [{status: null}, {status: {notIn: ['CANCELLED', 'Cancelled', 'BOUNCED', 'VOIDED']}}] } }, select: { amount: true, cheque: {select: {chequeDate: true}} } },
        cashPaymentAllocations: { where: { cashPayment: {deletedAt: null} }, select: {amount: true, cashPayment: {select: {paymentDate: true}}} },
        discountAllocations: {select: {amount: true, createdAt: true}},
        offsetAllocations: {select: {amount: true, offset: {select: {effectiveDate: true}}}},
      },
    });
    const purchase = fiscalPurchaseSummary(rows.map(row => ({
      ...row,
      cash: row.cashPaymentAllocations.map(a => ({amount: a.amount, date: dateString(a.cashPayment.paymentDate)})),
      cheques: row.chequeAllocations.map(a => ({amount: a.amount, date: dateString(a.cheque.chequeDate)})),
      discounts: row.discountAllocations.map(a => ({amount: a.amount, date: dateString(a.createdAt)})),
      offsets: row.offsetAllocations.map(a => ({amount: a.amount, date: a.offset.effectiveDate.toISOString().slice(0,10)})),
    })), start, end);
    // Company ledger counts original instruments once, independent of allocations.
    const [companyCash, companyCheques] = await Promise.all([
      this.prisma.cashPayment.findMany({where:{companyId,deletedAt:null},select:{id:true,amount:true,paymentDate:true,invoiceAllocations:{select:{amount:true}}}}),
      this.prisma.cheque.findMany({where:{companyId,deletedAt:null,AND:[
        {OR:[{clearingStatus:null},{clearingStatus:{notIn:['BOUNCED','VOIDED']}}]},
        {OR:[{status:null},{status:{notIn:['CANCELLED','Cancelled','BOUNCED','VOIDED']}}]},
      ]},select:{id:true,amount:true,chequeDate:true,invoiceAllocations:{select:{amount:true}}}}),
    ]);
    const zero = () => new Prisma.Decimal(0);
    const payments = [
      ...companyCash.map(p=>({amount:p.amount,date:dateString(p.paymentDate),kind:'CASH',allocations:p.invoiceAllocations})),
      ...companyCheques.map(p=>({amount:p.amount,date:dateString(p.chequeDate),kind:'CHEQUE',allocations:p.invoiceAllocations})),
    ];
    const sum = (items: typeof payments) => items.reduce((a,p)=>a.plus(p.amount),zero());
    const before = payments.filter(p=>p.date<start);
    const during = payments.filter(p=>p.date>=start && p.date<end);
    // Reconstruct opening purchases and non-payment credits directly from invoice data.
    let grossOpening=zero(), openingDiscount=zero(), openingOffset=zero();
    for (const row of rows) {
      const date=sourceDateToIso(row.invoiceDate);
      if (!date || row.factorDocType!==1 || row.factorPayablePrice==null || row.factorPayablePrice.lt(0)) continue;
      if (date<start) grossOpening=grossOpening.plus(row.factorPayablePrice);
      for (const d of row.discountAllocations) if (dateString(d.createdAt)<start) openingDiscount=openingDiscount.plus(d.amount);
      for (const o of row.offsetAllocations) if (o.offset.effectiveDate.toISOString().slice(0,10)<start) openingOffset=openingOffset.plus(o.amount);
    }
    const adjustments = await this.prisma.companyOpeningAdjustment.findMany({
      where:{companyId,effectiveDate:{lt:new Date(end+'T00:00:00Z')}},
      orderBy:[{effectiveDate:'asc'},{createdAt:'asc'}],
    });
    let adjustmentsBefore=zero(), adjustmentsInYear=zero();
    for(const a of adjustments) {
      if(a.effectiveDate.toISOString().slice(0,10)<start) adjustmentsBefore=adjustmentsBefore.plus(a.amount);
      else adjustmentsInYear=adjustmentsInYear.plus(a.amount);
    }
    const openingRecorded=grossOpening.minus(sum(before)).minus(openingDiscount).minus(openingOffset).plus(adjustmentsBefore);
    const cashRecorded=sum(during.filter(p=>p.kind==='CASH'));
    const chequesRecorded=sum(during.filter(p=>p.kind==='CHEQUE'));
    const closingRecorded=openingRecorded.plus(purchase.purchases).minus(cashRecorded).minus(chequesRecorded)
      .minus(purchase.discountsAllocated).minus(purchase.offsetsAllocated).plus(adjustmentsInYear);
    const unallocated=payments.filter(p=>p.date<end).reduce((a,p)=>{
      const free=p.amount.minus(p.allocations.reduce((b,x)=>b.plus(x.amount),zero()));
      return free.gt(0)?a.plus(free):a;
    },zero());
    const latestRecorded=payments.filter(p=>p.date<end).map(p=>p.date).sort().at(-1) ?? null;
    const entries = await this.prisma.companyReceivableEntry.findMany({
      where: { companyId, effectiveDate: { lt: new Date(end + 'T00:00:00Z') } },
      orderBy: [{ effectiveDate: 'asc' }, { createdAt: 'asc' }],
    });
    let openingReceivable = new Prisma.Decimal(0), newReceivables = new Prisma.Decimal(0), receipts = new Prisma.Decimal(0);
    for (const entry of entries) {
      const signed = entry.kind === 'RECEIVABLE' ? entry.amount : entry.amount.negated();
      if (entry.effectiveDate.toISOString().slice(0,10) < start) openingReceivable = openingReceivable.plus(signed);
      else if (entry.kind === 'RECEIVABLE') newReceivables = newReceivables.plus(entry.amount);
      else receipts = receipts.plus(entry.amount);
    }
    const offsets = await this.prisma.companyOffset.findMany({ where: { companyId, effectiveDate: { lt: new Date(end + 'T00:00:00Z') } } });
    let offsetsInYear = new Prisma.Decimal(0);
    for (const offset of offsets) {
      if (offset.effectiveDate.toISOString().slice(0,10) < start) openingReceivable = openingReceivable.minus(offset.amount);
      else offsetsInYear = offsetsInYear.plus(offset.amount);
    }
    const receivable = openingReceivable.plus(newReceivables).minus(receipts).minus(offsetsInYear);
    return { ...purchase, openingAdjustmentsBefore: adjustmentsBefore.toString(), openingAdjustmentsInYear: adjustmentsInYear.toString(), openingPayable: openingRecorded.toString(), closingPayable: closingRecorded.toString(), cashRecorded: cashRecorded.toString(), chequesRecorded: chequesRecorded.toString(), unallocatedPayments: unallocated.toString(), latestPaymentDate: latestRecorded, basis: 'RECORDED_COMPANY_PAYMENTS', openingReceivable: openingReceivable.toString(), newReceivables: newReceivables.toString(),
      receipts: receipts.toString(), receivableOffsets: offsetsInYear.toString(), receivable: receivable.toString(),
      recordedNetPayable: closingRecorded.minus(receivable).toString(),
      receivableBasis: 'EXPLICIT_LEDGER_ONLY', receivableEntryCount: entries.length };
  }

  async listOpeningAdjustments(companyId:string) {
    if(!UUID_PATTERN.test(companyId)) throw new BadRequestException('Invalid company.');
    return (await this.prisma.companyOpeningAdjustment.findMany({where:{companyId},
      orderBy:[{effectiveDate:'desc'},{createdAt:'desc'}]})).map(a=>({...a,amount:a.amount.toString()}));
  }

  async createOpeningAdjustment(companyId:string, body:{id:string;effectiveDate:string;amount:string;reason:string}) {
    if(!UUID_PATTERN.test(companyId) || typeof body?.id!=='string' || !UUID_PATTERN.test(body.id) ||
      typeof body.amount!=='string' || !/^-?\d{1,16}(?:\.\d{1,4})?$/.test(body.amount) ||
      typeof body.reason!=='string' || !body.reason.trim() || body.reason.length>1000 ||
      typeof body.effectiveDate!=='string' || !/^\d{4}-\d{2}-\d{2}$/.test(body.effectiveDate))
      throw new BadRequestException('Invalid opening adjustment.');
    const amount=new Prisma.Decimal(body.amount);
    const date=new Date(body.effectiveDate+'T00:00:00Z');
    if(amount.isZero() || !Number.isFinite(date.getTime()) || date.toISOString().slice(0,10)!==body.effectiveDate)
      throw new BadRequestException('Invalid amount or date.');
    const today=new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Tehran',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
    const replay=async()=>{
      const row=await this.prisma.companyOpeningAdjustment.findUnique({where:{id:body.id}});
      if(!row)return null;
      if(row.companyId!==companyId || !row.amount.equals(amount) || row.effectiveDate.getTime()!==date.getTime() || row.reason!==body.reason.trim())
        throw new ConflictException('Adjustment ID already used with different data.');
      return {...row,amount:row.amount.toString()};
    };
    const previous=await replay(); if(previous)return previous;
    if(body.effectiveDate>today)throw new BadRequestException('Future adjustment not permitted.');
    try{
      return await this.prisma.$transaction(async tx=>{
        const company=await tx.company.findFirst({where:{id:companyId,deletedAt:null,archivedAt:null}});
        if(!company)throw new NotFoundException('Company not found.');
        const row=await tx.companyOpeningAdjustment.create({data:{id:body.id,companyId,effectiveDate:date,amount,reason:body.reason.trim()}});
        await this.auditLog.record({action:'CREATE_COMPANY_OPENING_ADJUSTMENT',entityType:'COMPANY_OPENING_ADJUSTMENT',entityId:row.id,
          after:{companyId,amount:amount.toString(),effectiveDate:body.effectiveDate,reason:row.reason}},tx);
        return {...row,amount:row.amount.toString()};
      },{isolationLevel:Prisma.TransactionIsolationLevel.Serializable});
    }catch(error){const committed=await replay();if(committed)return committed;throw error;}
  }

  async createCompanyOffset(companyId: string, body: { id: string; invoiceIds: string[]; amount: string; effectiveDate: string; reference: string; description: string }) {
    if (!UUID_PATTERN.test(companyId) || !body || !UUID_PATTERN.test(body.id ?? '') ||
        !Array.isArray(body.invoiceIds) || body.invoiceIds.length > 200 ||
        body.invoiceIds.some(id => typeof id !== 'string') ||
        typeof body.amount !== 'string' || !/^\d{1,16}(\.\d{1,4})?$/.test(body.amount) ||
        typeof body.reference !== 'string' || !body.reference.trim() || body.reference.length > 200 ||
        typeof body.description !== 'string' || !body.description.trim() || body.description.length > 1000 ||
        typeof body.effectiveDate !== 'string') throw new BadRequestException('Invalid offset document.');
    const invoiceIds = this.uniqueInvoiceIds(body.invoiceIds);
    const iso = sourceDateToIso(body.effectiveDate);
    const amount = new Prisma.Decimal(body.amount);
    if (!iso || amount.lte(0)) throw new BadRequestException('Invalid offset date or amount.');
    const today = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Asia/Tehran', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
    const effectiveDate = new Date(iso + 'T00:00:00Z');
    const reference = body.reference.trim(), description = body.description.trim();
    const requestHash = createHash('sha256').update(JSON.stringify({companyId,invoiceIds,amount:amount.toString(),iso,reference,description})).digest('hex');
    const replay = async () => {
      const row = await this.prisma.companyOffset.findUnique({where:{id:body.id},include:{allocations:true}});
      if (row && row.requestHash !== requestHash) throw new ConflictException('Offset ID already used with different data.');
      return row;
    };
    const previous = await replay();
    if (previous) return previous;
    if (iso !== today) throw new BadRequestException('Offset effective date must be today to avoid backdated or future balance distortion.');
    try {
      return await this.prisma.$transaction(async tx => {
        await tx.$queryRaw`SELECT "id" FROM "companies" WHERE "id"::text = ${companyId} FOR UPDATE`;
        const company = await tx.company.findFirst({where:{id:companyId,deletedAt:null}});
        if (!company) throw new NotFoundException('Company not found.');
        await tx.$queryRaw`SELECT "id" FROM "arsen_invoices" WHERE "id"::text IN (${Prisma.join(invoiceIds)}) ORDER BY "id" FOR UPDATE`;
        const rows = await tx.arsenInvoice.findMany({where:{id:{in:invoiceIds}},select:this.settlementInvoiceSelect()});
        const invoices = this.validateSettlementInvoices(invoiceIds,rows);
        if (invoices.some(invoice => invoice.company.id !== companyId ||
            !sourceDateToIso(invoice.invoiceDate) || sourceDateToIso(invoice.invoiceDate)! > iso))
          throw new BadRequestException('Invoices must belong to this company and not be future dated.');
        const entries = await tx.companyReceivableEntry.findMany({where:{companyId,effectiveDate:{lte:effectiveDate}}});
        const offsets = await tx.companyOffset.findMany({where:{companyId}});
        const receivable = entries.reduce((sum,e)=>e.kind==='RECEIVABLE'?sum.plus(e.amount):sum.minus(e.amount),new Prisma.Decimal(0))
          .minus(offsets.reduce((sum,e)=>sum.plus(e.amount),new Prisma.Decimal(0)));
        if (amount.gt(receivable)) throw new BadRequestException('Offset exceeds recorded receivable balance.');
        invoices.sort((a,b)=>(invoiceDueDate(a)??'9999-12-31').localeCompare(invoiceDueDate(b)??'9999-12-31') || a.id.localeCompare(b.id));
        const balances = new Map(invoices.map(invoice=>[invoice.id,new Prisma.Decimal(this.paymentSummary(invoice).remainingAmount)]));
        const payable = [...balances.values()].reduce((sum,value)=>sum.plus(value),new Prisma.Decimal(0));
        if (amount.gt(payable)) throw new BadRequestException('Offset exceeds selected invoice balance.');
        const allocations = this.allocateAmount(amount,invoices,balances);
        const result = await tx.companyOffset.create({data:{id:body.id,companyId,amount,effectiveDate,reference,description,requestHash,
          allocations:{create:allocations.map(a=>({invoiceId:a.invoiceId,amount:a.amount}))}},include:{allocations:true}});
        await this.auditLog.record({action:'CREATE_COMPANY_OFFSET',entityType:'COMPANY_OFFSET',entityId:result.id,after:result},tx);
        return result;
      },{isolationLevel:Prisma.TransactionIsolationLevel.Serializable});
    } catch (error) {
      const committed = await replay();
      if (committed) return committed;
      throw error;
    }
  }

  async listReceivableEntries(companyId: string) {
    if (!UUID_PATTERN.test(companyId)) throw new BadRequestException('Invalid company id.');
    const [entries, offsets] = await this.prisma.$transaction([
      this.prisma.companyReceivableEntry.findMany({where:{companyId}}),
      this.prisma.companyOffset.findMany({where:{companyId},include:{allocations:{include:{invoice:{select:{invoiceNumber:true,arsenFactorId:true}}}}}}),
    ]);
    return [...entries, ...offsets.map(({requestHash, ...offset}) => ({...offset,kind:'OFFSET'}))]
      .sort((a,b)=>b.effectiveDate.getTime()-a.effectiveDate.getTime() || b.createdAt.getTime()-a.createdAt.getTime());
  }

  async createReceivableEntry(companyId: string, body: { id: string; kind: string; amount: string; effectiveDate: string; reference: string; description: string }) {
    if (!UUID_PATTERN.test(companyId) || !body || !UUID_PATTERN.test(body.id ?? '') ||
      !['RECEIVABLE','RECEIPT'].includes(body.kind) || typeof body.amount !== 'string' ||
      !/^\d{1,16}(\.\d{1,4})?$/.test(body.amount) ||
      typeof body.reference !== 'string' || !body.reference.trim() || body.reference.length > 200 ||
      typeof body.description !== 'string' || !body.description.trim() || body.description.length > 1000)
      throw new BadRequestException('Invalid receivable entry.');
    const iso = sourceDateToIso(body.effectiveDate);
    const amount = new Prisma.Decimal(body.amount);
    if (!iso || amount.lte(0)) throw new BadRequestException('Invalid date or amount.');
    const effectiveDate = new Date(iso + 'T00:00:00Z');
    const data = { id: body.id, companyId, kind: body.kind, amount, effectiveDate,
      reference: body.reference.trim(), description: body.description.trim() };
    return this.prisma.$transaction(async tx => {
      const existing = await tx.companyReceivableEntry.findUnique({ where: { id: data.id } });
      if (existing) {
        if (existing.companyId !== companyId || existing.kind !== data.kind || !existing.amount.equals(amount) ||
          existing.effectiveDate.getTime() !== effectiveDate.getTime() || existing.reference !== data.reference ||
          existing.description !== data.description) throw new ConflictException('Request ID reused with different information.');
        return existing;
      }
      const company = await tx.company.findFirst({ where: { id: companyId, deletedAt: null } });
      if (!company) throw new NotFoundException('Company not found.');
      const entry = await tx.companyReceivableEntry.create({ data });
      await this.auditLog.record({ action: 'CREATE_COMPANY_RECEIVABLE_ENTRY', entityType: 'COMPANY_RECEIVABLE_ENTRY',
        entityId: entry.id, after: entry }, tx);
      return entry;
    }, { isolationLevel: Prisma.TransactionIsolationLevel.Serializable });
  }

  async closedChequeCommitments() {
    const rows = await this.prisma.cheque.findMany({
      where: { OR: [
        { deletedAt: { not: null } },
        { status: { in: ['CANCELLED', 'Cancelled', 'BOUNCED', 'VOIDED'] } },
        { clearingStatus: { in: ['CLEARED', 'BOUNCED', 'VOIDED'] } },
      ] },
      select: { id: true },
    });
    return { chequeIds: rows.map(row => row.id) };
  }

  async accountingCompanies() {
    return this.prisma.company.findMany({ where: { deletedAt: null }, select: { id: true, name: true }, orderBy: { name: 'asc' } });
  }

  async updateChequeClearing(invoiceId: string, chequeId: string, status: string, reason: string, expectedStatus: string | null) {
    if (!UUID_PATTERN.test(invoiceId) || !UUID_PATTERN.test(chequeId) ||
        !['CLEARED','BOUNCED','VOIDED'].includes(status) || typeof reason !== 'string' ||
        !reason.trim() || reason.length > 1000) throw new BadRequestException('Invalid cheque clearing request.');
    return this.prisma.$transaction(async tx => {
      const allocation = await tx.chequeInvoiceAllocation.findUnique({
        where: { invoiceId_chequeId: { invoiceId, chequeId } },
      });
      if (!allocation) throw new NotFoundException('Cheque allocation not found.');
      const previous = await tx.cheque.findUnique({ where: { id: chequeId } });
      if (!previous || previous.deletedAt || ['CANCELLED','Cancelled','BOUNCED','VOIDED'].includes(previous.status ?? '')) {
        throw new ConflictException('Cheque is no longer active.');
      }
      if (previous.clearingStatus === status) return { status, updatedAt: previous.clearingUpdatedAt };
      if (previous.clearingStatus !== expectedStatus) throw new ConflictException('Cheque status changed; reload history.');
      if (previous.clearingStatus && ['BOUNCED','VOIDED'].includes(previous.clearingStatus)) {
        throw new ConflictException('Reversed cheque cannot be reinstated automatically.');
      }
      if (previous.clearingStatus === 'CLEARED') throw new ConflictException('Cleared cheque requires a separate correction process.');
      const updated = await tx.cheque.update({ where: { id: chequeId }, data: { clearingStatus: status, clearingUpdatedAt: new Date() } });
      await this.auditLog.record({ action: 'UPDATE_CHEQUE_CLEARING', entityType: 'CHEQUE', entityId: chequeId,
        before: { clearingStatus: previous.clearingStatus },
        after: { clearingStatus: status, reason: reason.trim(), invoiceId, clearingUpdatedAt: updated.clearingUpdatedAt } }, tx);
      return { status, updatedAt: updated.clearingUpdatedAt };
    }, { isolationLevel: Prisma.TransactionIsolationLevel.Serializable });
  }

  async releasePaymentAllocation(invoiceId: string, allocationId: string, body: {kind: string; expectedAmount: string; expectedUpdatedAt: string; reason: string}) {
    if (!UUID_PATTERN.test(invoiceId) || !UUID_PATTERN.test(allocationId) ||
        !['CHEQUE','CASH'].includes(body?.kind) || typeof body?.expectedAmount !== 'string' ||
        !/^\d+(?:\.\d{1,4})?$/.test(body.expectedAmount) ||
        typeof body.expectedUpdatedAt !== 'string' || !Number.isFinite(Date.parse(body.expectedUpdatedAt)) ||
        typeof body.reason !== 'string' || !body.reason.trim() || body.reason.length > 1000)
      throw new BadRequestException('Invalid allocation release request.');
    return this.prisma.$transaction(async tx => {
      await tx.$queryRaw`SELECT "id" FROM "arsen_invoices" WHERE "id"::text = ${invoiceId} FOR UPDATE`;
      const invoice = await tx.arsenInvoice.findUnique({where:{id:invoiceId},select:{id:true,companyId:true}});
      if (!invoice) throw new NotFoundException('Invoice not found.');
      const allocation = body.kind === 'CHEQUE'
        ? await tx.chequeInvoiceAllocation.findFirst({where:{id:allocationId,invoiceId},include:{cheque:{select:{id:true,companyId:true}}}})
        : await tx.cashPaymentInvoiceAllocation.findFirst({where:{id:allocationId,invoiceId},include:{cashPayment:{select:{id:true,companyId:true}}}});
      if (!allocation) throw new ConflictException('Allocation no longer exists; reload history.');
      const payment = 'cheque' in allocation ? allocation.cheque : allocation.cashPayment;
      if (payment.companyId !== invoice.companyId) throw new ConflictException('Payment company mismatch.');
      if (body.kind === 'CHEQUE') {
        await tx.$queryRaw`SELECT "id" FROM "cheques" WHERE "id"::text = ${payment.id} FOR UPDATE`;
      } else {
        await tx.$queryRaw`SELECT "id" FROM "cash_payments" WHERE "id"::text = ${payment.id} FOR UPDATE`;
      }
      if (!allocation.amount.equals(body.expectedAmount) ||
          allocation.updatedAt.getTime() !== Date.parse(body.expectedUpdatedAt))
        throw new ConflictException('Allocation changed; reload history.');
      if (body.kind === 'CHEQUE') await tx.chequeInvoiceAllocation.delete({where:{id:allocationId}});
      else await tx.cashPaymentInvoiceAllocation.delete({where:{id:allocationId}});
      await this.auditLog.record({action:'RELEASE_INVOICE_PAYMENT_ALLOCATION',entityType:'ARSEN_INVOICE',entityId:invoiceId,
        before:{allocationId,paymentId:payment.id,kind:body.kind,amount:allocation.amount.toString(),updatedAt:allocation.updatedAt},
        after:{released:true,reason:body.reason.trim(),paymentPreserved:true}},tx);
      return {allocationId,paymentId:payment.id,releasedAmount:allocation.amount.toString(),released:true};
    }, {isolationLevel:Prisma.TransactionIsolationLevel.Serializable});
  }

  async settlementHistory(id: string) {
    if (!UUID_PATTERN.test(id)) throw new BadRequestException('Invalid invoice id.');
    const attachments = { where: { deletedAt: null }, select: { id: true, fileName: true, mimeType: true, fileSize: true } } as const;
    const invoice = await this.prisma.arsenInvoice.findUnique({
      where: { id },
      select: {
        id: true,
        chequeAllocations: { select: { id: true, amount: true, createdAt: true, updatedAt: true, cheque: { select: {
          id: true, chequeNumber: true, chequeDate: true, dueDate: true, status: true, clearingStatus: true, clearingUpdatedAt: true, deletedAt: true,
          isRegisteredInSayad: true, amount: true, description: true,
          bankAccount: { select: { bankName: true, accountTitle: true } }, attachments,
        } } } },
        cashPaymentAllocations: { select: { id: true, amount: true, createdAt: true, updatedAt: true, cashPayment: { select: {
          id: true, paymentDate: true, paymentMethod: true, trackingNumber: true, deletedAt: true, amount: true, description: true,
          bankAccount: { select: { bankName: true, accountTitle: true } }, attachments,
        } } } },
        discountAllocations: { select: { id: true, amount: true, createdAt: true, description: true } },
        offsetAllocations: { select: { id: true, amount: true, offset: true } },
      },
    });
    if (!invoice) throw new NotFoundException('Invoice not found.');
    return {
      items: [
        ...invoice.chequeAllocations.map(a => ({
          id: a.id, type: 'CHEQUE', amount: a.amount.toString(), date: a.cheque.chequeDate,
          createdAt: a.createdAt, updatedAt: a.updatedAt, paymentId: a.cheque.id, paymentAmount: a.cheque.amount.toString(),
          reference: a.cheque.chequeNumber, dueDate: a.cheque.dueDate, status: a.cheque.status, clearingStatus: a.cheque.clearingStatus, clearingUpdatedAt: a.cheque.clearingUpdatedAt,
          isRegisteredInSayad: a.cheque.isRegisteredInSayad,
          active: a.cheque.deletedAt == null && !['CANCELLED', 'Cancelled', 'BOUNCED', 'VOIDED'].includes(a.cheque.status ?? '') && !['BOUNCED','VOIDED'].includes(a.cheque.clearingStatus ?? ''),
          deleted: a.cheque.deletedAt != null, description: a.cheque.description, bank: a.cheque.bankAccount, attachments: a.cheque.attachments,
        })),
        ...invoice.cashPaymentAllocations.map(a => ({
          id: a.id, type: 'CASH', amount: a.amount.toString(), date: a.cashPayment.paymentDate,
          createdAt: a.createdAt, updatedAt: a.updatedAt, paymentId: a.cashPayment.id, paymentAmount: a.cashPayment.amount.toString(),
          reference: a.cashPayment.trackingNumber, status: a.cashPayment.paymentMethod,
          active: a.cashPayment.deletedAt == null, deleted: a.cashPayment.deletedAt != null,
          description: a.cashPayment.description, bank: a.cashPayment.bankAccount, attachments: a.cashPayment.attachments,
        })),
        ...invoice.offsetAllocations.map(a => ({ id: a.id, type: 'OFFSET', amount: a.amount.toString(), date: a.offset.effectiveDate, createdAt: a.offset.createdAt, paymentId: a.offset.id, reference: a.offset.reference, description: a.offset.description, active: true, attachments: [] })),
        ...invoice.discountAllocations.map(a => ({
          id: a.id, type: 'DISCOUNT', amount: a.amount.toString(), date: a.createdAt, createdAt: a.createdAt,
          active: true, description: a.description, attachments: [],
        })),
      ].sort((a,b) => b.date.getTime() - a.date.getTime()),
    };
  }

  async findOne(id: string) {
    const normalizedId = id.trim();

    if (!UUID_PATTERN.test(normalizedId)) {
      throw new BadRequestException('Invalid invoice id.');
    }

    const invoice = await this.prisma.arsenInvoice.findUnique({
      where: {
        id: normalizedId,
      },
      include: {
        company: {
          select: {
            id: true,
            name: true,
          },
        },
        items: {
          orderBy: [
            {
              arsenFactorDetailsId: 'asc',
            },
            {
              arsenFactorDetailId: 'asc',
            },
          ],
        },
        chequeAllocations: {
          where: { cheque: { deletedAt: null, AND: [{ OR: [{ clearingStatus: null }, { clearingStatus: { notIn: ['BOUNCED', 'VOIDED'] } }] }], OR: [{ status: null }, { status: { notIn: ['CANCELLED', 'Cancelled', 'BOUNCED', 'VOIDED'] } }] } },
          select: { amount: true },
        },
        cashPaymentAllocations: {
          where: { cashPayment: { deletedAt: null } },
          select: { amount: true },
        },
        discountAllocations: {
          select: { amount: true },
        },
        offsetAllocations: { select: { amount: true } },
      },
    });

    if (invoice == null) {
      throw new NotFoundException('Invoice not found.');
    }

    const payment = this.paymentSummary(invoice);

    return {
      id: invoice.id,
      arsenFactorId: invoice.arsenFactorId,
      invoiceNumber: invoice.invoiceNumber,
      invoiceDate: invoice.invoiceDate,
      docDate: invoice.docDate,
      settlementDate: invoice.settlementDate,
      description: invoice.description,

      factorDocType: invoice.factorDocType,
      factorDocTypeName: invoice.factorDocTypeName,
      factorType: invoice.factorType,
      factorTypeName: invoice.factorTypeName,
      factorItemType: invoice.factorItemType,

      arsenBusinessPartnerId: invoice.arsenBusinessPartnerId,
      arsenBusinessPartnerName: invoice.arsenBusinessPartnerName,

      factorTotalPrice: this.decimalString(invoice.factorTotalPrice),
      factorDiscount: this.decimalString(invoice.factorDiscount),
      factorTax: this.decimalString(invoice.factorTax),
      factorPayablePrice: this.decimalString(invoice.factorPayablePrice),
      barbariPrice: this.decimalString(invoice.barbariPrice),
      paymentDays: invoice.paymentDays,

      itemCount: invoice.itemCount,
      isDeletedInArsen: invoice.isDeletedInArsen,
      isLockedInArsen: invoice.isLockedInArsen,
      ...payment,

      company: invoice.company,

      items: invoice.items.map((item) => ({
        id: item.id,
        arsenFactorDetailId: item.arsenFactorDetailId.toString(),
        arsenFactorDetailsId: item.arsenFactorDetailsId,
        arsenDrugId: item.arsenDrugId?.toString() ?? null,
        drugName: item.drugName,
        barcode: item.barcode,
        packetQuantity: item.packetQuantity,
        quantity: item.quantity,
        salePrice: this.decimalString(item.salePrice),
        purchasePrice: this.decimalString(item.purchasePrice),
        rowDiscount: this.decimalString(item.rowDiscount),
        hasTax: item.hasTax,
        expireDate: item.expireDate,
        batchNumber: item.batchNumber,
      })),
    };
  }

  async updatePaymentStatus(id: string, _isPaid: boolean) {
    const normalizedId = id.trim();

    if (!UUID_PATTERN.test(normalizedId)) {
      throw new BadRequestException('Invalid invoice id.');
    }

    const existing = await this.prisma.arsenInvoice.findUnique({
      where: {
        id: normalizedId,
      },
      select: {
        id: true,
      },
    });

    if (existing == null) {
      throw new NotFoundException('Invoice not found.');
    }

    throw new BadRequestException(
      'Invoice payment status is calculated from payment allocations. Use the settlement endpoint.',
    );
  }

  // Read authoritative available credit, including partially allocated payments.
  async unallocatedPayments() {
    return this.prisma.$transaction(async tx => {
      const [cheques, cash] = await Promise.all([
        tx.cheque.findMany({where:{deletedAt:null,company:{deletedAt:null},AND:[
          {OR:[{clearingStatus:null},{clearingStatus:{notIn:['BOUNCED','VOIDED']}}]},
          {OR:[{status:null},{status:{notIn:['CANCELLED','Cancelled','BOUNCED','VOIDED']}}]},
        ]},select:{id:true,amount:true,chequeNumber:true,chequeDate:true,dueDate:true,company:{select:{id:true,name:true}},invoiceAllocations:{select:{amount:true}}}}),
        tx.cashPayment.findMany({where:{deletedAt:null,company:{deletedAt:null}},select:{id:true,amount:true,paymentDate:true,trackingNumber:true,company:{select:{id:true,name:true}},invoiceAllocations:{select:{amount:true}}}}),
      ]);
      const credit=(p:{amount:Prisma.Decimal;invoiceAllocations:{amount:Prisma.Decimal}[]})=>{
        const allocated=p.invoiceAllocations.reduce((sum,a)=>sum.plus(a.amount),new Prisma.Decimal(0));
        return {amount:p.amount.toString(),allocated:allocated.toString(),available:p.amount.minus(allocated).toString()};
      };
      return [
        ...cheques.map(p=>({paymentId:p.id,kind:'CHEQUE',reference:p.chequeNumber,date:p.chequeDate,dueDate:p.dueDate,company:p.company,...credit(p)})),
        ...cash.map(p=>({paymentId:p.id,kind:'CASH',reference:p.trackingNumber,date:p.paymentDate,dueDate:null,company:p.company,...credit(p)})),
      ].filter(p=>new Prisma.Decimal(p.available).gt(0)).sort((a,b)=>b.date.getTime()-a.date.getTime()||a.paymentId.localeCompare(b.paymentId));
    },{isolationLevel:Prisma.TransactionIsolationLevel.RepeatableRead});
  }

  async unallocatedPaymentDetails(kind:string,id:string) {
    if(!UUID_PATTERN.test(id)||!['CHEQUE','CASH'].includes(kind))throw new BadRequestException('Invalid payment.');
    return this.prisma.$transaction(async tx=>{
      const payment=kind==='CHEQUE'
        ?await tx.cheque.findFirst({where:{id,deletedAt:null,company:{deletedAt:null},AND:[
          {OR:[{clearingStatus:null},{clearingStatus:{notIn:['BOUNCED','VOIDED']}}]},
          {OR:[{status:null},{status:{notIn:['CANCELLED','Cancelled','BOUNCED','VOIDED']}}]},
        ]},select:{id:true,companyId:true,amount:true,invoiceAllocations:{select:{amount:true,invoiceId:true,invoice:{select:{invoiceNumber:true,invoiceDate:true}}}}}})
        :await tx.cashPayment.findFirst({where:{id,deletedAt:null,company:{deletedAt:null}},select:{id:true,companyId:true,amount:true,invoiceAllocations:{select:{amount:true,invoiceId:true,invoice:{select:{invoiceNumber:true,invoiceDate:true}}}}}});
      if(!payment)throw new NotFoundException('Eligible payment not found.');
      const allocated=payment.invoiceAllocations.reduce((sum,a)=>sum.plus(a.amount),new Prisma.Decimal(0));
      const rows=await tx.arsenInvoice.findMany({where:{companyId:payment.companyId,factorDocType:1,isDeletedInArsen:false},select:this.settlementInvoiceSelect()});
      return {
        companyId:payment.companyId,available:payment.amount.minus(allocated).toString(),
        history:payment.invoiceAllocations.map(a=>({invoiceId:a.invoiceId,invoiceNumber:a.invoice.invoiceNumber,invoiceDate:a.invoice.invoiceDate,amount:a.amount.toString()})),
        invoices:rows.map(r=>({id:r.id,invoiceNumber:r.invoiceNumber,invoiceDate:r.invoiceDate,dueDate:invoiceDueDate(r),remainingAmount:this.paymentSummary(r).remainingAmount})).filter(r=>new Prisma.Decimal(r.remainingAmount).gt(0)).sort((a,b)=>(a.dueDate??'9999-12-31').localeCompare(b.dueDate??'9999-12-31')||a.id.localeCompare(b.id)),
      };
    },{isolationLevel:Prisma.TransactionIsolationLevel.RepeatableRead});
  }

  async prepareSettlement(invoiceIdsText: string) {
    const invoiceIds = this.readInvoiceIds(invoiceIdsText);
    const [rows, bankAccounts] = await Promise.all([
      this.prisma.arsenInvoice.findMany({
        where: { id: { in: invoiceIds } },
        select: this.settlementInvoiceSelect(),
      }),
      this.prisma.bankAccount.findMany({
        where: { deletedAt: null },
        select: {
          id: true,
          bankName: true,
          accountTitle: true,
          accountNumber: true,
        },
        orderBy: [{ bankName: 'asc' }, { accountTitle: 'asc' }],
      }),
    ]);
    const invoices = this.validateSettlementInvoices(invoiceIds, rows);

    const maturityEntries = invoices.map(invoice => ({
      amount: new Prisma.Decimal(this.paymentSummary(invoice).remainingAmount).toFixed(4),
      date: invoiceDueDate(invoice),
    }));
    const missingDueDateInvoiceIds = invoices.filter((_, index) => maturityEntries[index].date == null).map(invoice => invoice.id);
    const weightedDueDate = missingDueDateInvoiceIds.length === 0
      ? weightedMaturity(maturityEntries.map(entry => ({ amount: entry.amount, date: entry.date! })))
      : null;

    const companyId = invoices[0].company.id;
    const [oldCheques, oldCash] = await Promise.all([
      this.prisma.cheque.findMany({where:{companyId,deletedAt:null,AND:[
        {OR:[{clearingStatus:null},{clearingStatus:{notIn:['BOUNCED','VOIDED']}}]},
        {OR:[{status:null},{status:{notIn:['CANCELLED','Cancelled','BOUNCED','VOIDED']}}]},
      ]},select:{id:true,amount:true,chequeNumber:true,chequeDate:true,dueDate:true,invoiceAllocations:{select:{amount:true}}}}),
      this.prisma.cashPayment.findMany({where:{companyId,deletedAt:null},select:{id:true,amount:true,paymentDate:true,trackingNumber:true,invoiceAllocations:{select:{amount:true}}}}),
    ]);
    const available = (p: {amount: Prisma.Decimal; invoiceAllocations: {amount: Prisma.Decimal}[]}) =>
      p.amount.minus(p.invoiceAllocations.reduce((sum,a)=>sum.plus(a.amount),new Prisma.Decimal(0)));
    const existingPayments = [
      ...oldCheques.map(p=>({paymentId:p.id,kind:'CHEQUE',reference:p.chequeNumber,date:p.chequeDate,dueDate:p.dueDate,amount:p.amount.toString(),available:available(p).toString()})),
      ...oldCash.map(p=>({paymentId:p.id,kind:'CASH',reference:p.trackingNumber,date:p.paymentDate,dueDate:null,amount:p.amount.toString(),available:available(p).toString()})),
    ].filter(p=>new Prisma.Decimal(p.available).gt(0)).sort((a,b)=>a.date.getTime()-b.date.getTime());
    return {
      existingPayments,
      weightedDueDate,
      missingDueDateInvoiceIds,
      company: invoices[0].company,
      invoices: invoices.map((invoice) => ({
        id: invoice.id,
        invoiceNumber: invoice.invoiceNumber,
        invoiceDate: invoice.invoiceDate,
        dueDate: invoiceDueDate(invoice),
        factorPayablePrice: this.decimalString(invoice.factorPayablePrice),
        ...this.paymentSummary(invoice),
      })),
      totalRemainingAmount: invoices
        .reduce(
          (sum, invoice) =>
            sum.plus(this.paymentSummary(invoice).remainingAmount),
          new Prisma.Decimal(0),
        )
        .toString(),
      bankAccounts,
    };
  }

  async createSettlement(dto: CreateInvoiceSettlementDto) {
    const canonical = (value: unknown): unknown => {
      if (Array.isArray(value)) return value.map(canonical);
      if (value !== null && typeof value === 'object') {
        return Object.fromEntries(Object.entries(value).filter(([key, v]) => key !== 'requestId' && v !== undefined)
          .sort(([a],[b]) => a < b ? -1 : a > b ? 1 : 0).map(([key,v]) => [key, canonical(v)]));
      }
      return value;
    };
    const requestId = dto.requestId;
    const requestHash = createHash('sha256').update(JSON.stringify(canonical(dto))).digest('hex');
    const replay = async () => {
      if (!requestId) return null;
      const previous = await this.prisma.invoiceSettlementRequest.findUnique({ where: { id: requestId } });
      if (!previous) return null;
      if (previous.requestHash !== requestHash) throw new ConflictException('Settlement request ID was already used with different data.');
      return previous.result;
    };
    const previous = await replay();
    if (previous !== null) return previous;
    const invoiceIds = this.uniqueInvoiceIds(dto.invoiceIds);
    if (dto.cheque != null && dto.cheques != null) {
      throw new BadRequestException('Use either cheque or cheques, not both.');
    }
    const cheques = dto.cheques ?? (dto.cheque == null ? [] : [dto.cheque]);
    const chequeKeys = new Set<string>();
    for (const cheque of cheques) {
      const key = cheque.bankAccountId + ':' + cheque.chequeNumber.trim();
      if (!cheque.chequeNumber.trim() || chequeKeys.has(key)) {
        throw new BadRequestException('Duplicate or empty cheque number in settlement.');
      }
      if (dto.cheques != null && !cheque.dueDate) {
        throw new BadRequestException('Every cheque requires a due date.');
      }
      chequeKeys.add(key);
    }
    const chequeAmount = cheques.reduce((sum, cheque) => sum.plus(cheque.amount), new Prisma.Decimal(0));
    const combinedChequeDueDate = cheques.length > 0 && cheques.every(cheque => cheque.dueDate)
      ? weightedMaturity(cheques.map(cheque => ({
          amount: new Prisma.Decimal(cheque.amount).toFixed(4),
          date: cheque.dueDate!.slice(0, 10),
        })))
      : null;
    const cashAmount = new Prisma.Decimal(dto.cash?.amount ?? 0);
    const discountAmount = new Prisma.Decimal(dto.discountAmount ?? 0);
    const existingPayments = dto.existingPayments ?? [];
    const paymentKeys = new Set<string>();
    for (const p of existingPayments) {
      const key = p.kind+':'+p.paymentId;
      if (!UUID_PATTERN.test(p.paymentId) || !['CHEQUE','CASH'].includes(p.kind) || paymentKeys.has(key) ||
          !Number.isFinite(p.amount) || p.amount<=0 || new Prisma.Decimal(p.amount).decimalPlaces()>4) {
        throw new BadRequestException('Invalid or duplicate existing payment.');
      }
      paymentKeys.add(key);
    }
    if (existingPayments.length && !requestId) throw new BadRequestException('Existing payment allocation requires a request ID.');
    const existingAmount = existingPayments.reduce((sum,p)=>sum.plus(p.amount),new Prisma.Decimal(0));
    const requestedTotal = chequeAmount.plus(cashAmount).plus(discountAmount).plus(existingAmount);

    if (requestedTotal.lte(0)) {
      throw new BadRequestException(
        'At least one cheque, cash payment, or cash discount is required.',
      );
    }

    try {
      return await this.prisma.$transaction(
      async (tx) => {
        if (requestId) {
          await tx.invoiceSettlementRequest.create({ data: { id: requestId, requestHash, result: {} } });
        }
        await tx.$queryRaw`SELECT "id" FROM "arsen_invoices" WHERE "id"::text IN (${Prisma.join(invoiceIds)}) FOR UPDATE`;

        const rows = await tx.arsenInvoice.findMany({
          where: { id: { in: invoiceIds } },
          select: this.settlementInvoiceSelect(),
        });
        const invoices = this.validateSettlementInvoices(invoiceIds, rows);
        if (dto.allocationOrder === 'OLDEST_DUE_FIRST') {
          invoices.sort((a, b) => {
            const first = invoiceDueDate(a) ?? '9999-12-31';
            const second = invoiceDueDate(b) ?? '9999-12-31';
            return first < second ? -1 : first > second ? 1 : a.id < b.id ? -1 : a.id > b.id ? 1 : 0;
          });
        }
        const remainingByInvoice = new Map<string, Prisma.Decimal>();

        for (const invoice of invoices) {
          remainingByInvoice.set(
            invoice.id,
            new Prisma.Decimal(this.paymentSummary(invoice).remainingAmount),
          );
        }

        const totalRemaining = [...remainingByInvoice.values()].reduce(
          (sum, amount) => sum.plus(amount),
          new Prisma.Decimal(0),
        );

        if (requestedTotal.gt(totalRemaining)) {
          throw new BadRequestException(
            'Settlement total cannot exceed the selected invoices remaining amount.',
          );
        }

        const initialBalances = new Map(remainingByInvoice);
        const toUnits = (amount: Prisma.Decimal) => BigInt(amount.times(10000).toFixed(0));
        const fromUnits = (amount: bigint) => new Prisma.Decimal(amount.toString()).div(10000);
        const allocationBalances = invoices.map(invoice => ({ id: invoice.id, balance: toUnits(remainingByInvoice.get(invoice.id)!) }));
        if (dto.manualAllocations != null && dto.allocationOrder !== 'MANUAL') {
          throw new BadRequestException('Manual allocations require MANUAL strategy.');
        }
        try {
          const plan = dto.allocationOrder === 'PROPORTIONAL'
            ? proportionalAllocation(allocationBalances, toUnits(requestedTotal))
            : dto.allocationOrder === 'MANUAL'
              ? manualAllocation(allocationBalances, toUnits(requestedTotal), (dto.manualAllocations ?? []).map(row => ({
                  id: row.invoiceId, amount: toUnits(new Prisma.Decimal(row.amount)),
                })))
              : null;
          if (plan != null) {
            for (const invoice of invoices) remainingByInvoice.set(invoice.id, fromUnits(plan.get(invoice.id) ?? 0n));
          }
        } catch {
          throw new BadRequestException('Invalid settlement allocation amounts.');
        }
        const allocatedBalances = new Map(remainingByInvoice);

        await this.validateSettlementBankAccounts(tx, dto);

        const chequeIds: string[] = [];
        let cashPaymentId: string | null = null;

        // Lock original instruments in deterministic order. Serializable isolation
        // protects concurrent allocation attempts; no new payment is created here.
        const existingAllocations: {kind:string;paymentId:string;invoiceId:string;amount:string}[] = [];
        for (const p of [...existingPayments].sort((a,b)=>(a.kind+':'+a.paymentId).localeCompare(b.kind+':'+b.paymentId))) {
          const amount = new Prisma.Decimal(p.amount);
          const companyId = invoices[0].company.id;
          if (p.kind === 'CHEQUE') {
            await tx.$queryRaw`SELECT "id" FROM "cheques" WHERE "id"::text = ${p.paymentId} FOR UPDATE`;
            const original = await tx.cheque.findFirst({where:{id:p.paymentId,companyId,deletedAt:null,AND:[
              {OR:[{clearingStatus:null},{clearingStatus:{notIn:['BOUNCED','VOIDED']}}]},
              {OR:[{status:null},{status:{notIn:['CANCELLED','Cancelled','BOUNCED','VOIDED']}}]},
            ]},select:{amount:true,invoiceAllocations:{select:{amount:true}}}});
            if (!original || original.amount.minus(original.invoiceAllocations.reduce((sum,a)=>sum.plus(a.amount),new Prisma.Decimal(0))).lt(amount))
              throw new ConflictException('Existing cheque credit is unavailable or insufficient.');
            const allocations = this.allocateAmount(amount,invoices,remainingByInvoice);
            for (const a of allocations) {
              await tx.chequeInvoiceAllocation.upsert({
                where:{invoiceId_chequeId:{invoiceId:a.invoiceId,chequeId:p.paymentId}},
                create:{invoiceId:a.invoiceId,chequeId:p.paymentId,amount:a.amount},
                update:{amount:{increment:a.amount}},
              });
              existingAllocations.push({kind:p.kind,paymentId:p.paymentId,invoiceId:a.invoiceId,amount:a.amount.toString()});
            }
          } else {
            await tx.$queryRaw`SELECT "id" FROM "cash_payments" WHERE "id"::text = ${p.paymentId} FOR UPDATE`;
            const original = await tx.cashPayment.findFirst({where:{id:p.paymentId,companyId,deletedAt:null},
              select:{amount:true,invoiceAllocations:{select:{amount:true}}}});
            if (!original || original.amount.minus(original.invoiceAllocations.reduce((sum,a)=>sum.plus(a.amount),new Prisma.Decimal(0))).lt(amount))
              throw new ConflictException('Existing cash credit is unavailable or insufficient.');
            const allocations = this.allocateAmount(amount,invoices,remainingByInvoice);
            for (const a of allocations) {
              await tx.cashPaymentInvoiceAllocation.upsert({
                where:{invoiceId_cashPaymentId:{invoiceId:a.invoiceId,cashPaymentId:p.paymentId}},
                create:{invoiceId:a.invoiceId,cashPaymentId:p.paymentId,amount:a.amount},
                update:{amount:{increment:a.amount}},
              });
              existingAllocations.push({kind:p.kind,paymentId:p.paymentId,invoiceId:a.invoiceId,amount:a.amount.toString()});
            }
          }
        }

        for (const cheque of cheques) {
          const amount = new Prisma.Decimal(cheque.amount);
          const payment = await tx.cheque.create({
            data: {
              chequeNumber: cheque.chequeNumber.trim(),
              amount,
              chequeDate: new Date(cheque.chequeDate),
              dueDate:
                cheque.dueDate == null
                  ? null
                  : new Date(cheque.dueDate),
              companyId: invoices[0].company.id,
              bankAccountId: cheque.bankAccountId,
              status: 'Issued',
              isRegisteredInSayad: false,
              ...(cheque.sayadId ? { sayadId: cheque.sayadId } : {}),
              description:
                cheque.description?.trim() || dto.notes?.trim() || null,
            },
          });
          chequeIds.push(payment.id);
          const allocations = this.allocateAmount(
            amount,
            invoices,
            remainingByInvoice,
          );
          await tx.chequeInvoiceAllocation.createMany({
            data: allocations.map((allocation) => ({
              invoiceId: allocation.invoiceId,
              chequeId: payment.id,
              amount: allocation.amount,
            })),
          });
          await enqueueChequeCreatedPush(payment.id, tx);
        }

        if (dto.cash != null) {
          const payment = await tx.cashPayment.create({
            data: {
              amount: cashAmount,
              paymentDate: new Date(dto.cash.paymentDate),
              companyId: invoices[0].company.id,
              bankAccountId: dto.cash.bankAccountId,
              paymentMethod: dto.cash.paymentMethod,
              trackingNumber: dto.cash.trackingNumber?.trim() || null,
              description:
                dto.cash.description?.trim() || dto.notes?.trim() || null,
              notes: dto.notes?.trim() || null,
            },
          });
          cashPaymentId = payment.id;
          const allocations = this.allocateAmount(
            cashAmount,
            invoices,
            remainingByInvoice,
          );
          await tx.cashPaymentInvoiceAllocation.createMany({
            data: allocations.map((allocation) => ({
              invoiceId: allocation.invoiceId,
              cashPaymentId: payment.id,
              amount: allocation.amount,
            })),
          });
          await enqueueCashPaymentCreatedPush(payment.id, tx);
        }

        if (discountAmount.gt(0)) {
          const allocations = this.allocateAmount(
            discountAmount,
            invoices,
            remainingByInvoice,
          );
          await tx.invoiceDiscountAllocation.createMany({
            data: allocations.map((allocation) => ({
              invoiceId: allocation.invoiceId,
              amount: allocation.amount,
              description:
                dto.discountDescription?.trim() || 'تخفیف پرداخت نقدی',
            })),
          });
        }

        const result = {
          invoiceIds,
          company: invoices[0].company,
          chequeId: chequeIds[0] ?? null,
          chequeIds,
          combinedChequeDueDate,
          cashPaymentId,
          chequeAmount: chequeAmount.toString(),
          cashAmount: cashAmount.toString(),
          discountAmount: discountAmount.toString(),
          existingPaymentAmount: existingAmount.toString(),
          existingAllocations,
          settledAmount: requestedTotal.toString(),
          allocationOrder: dto.allocationOrder ?? null,
          invoiceBalances: invoices.map(invoice => ({ invoiceId: invoice.id, remainingAmount: initialBalances.get(invoice.id)!.minus(allocatedBalances.get(invoice.id)!.minus(remainingByInvoice.get(invoice.id)!)).toString() })),
          remainingAmount: totalRemaining.minus(requestedTotal).toString(),
        };

        await this.auditLog.record(
          {
            action: 'CREATE_INVOICE_SETTLEMENT',
            entityType: 'ARSEN_INVOICE_SETTLEMENT',
            entityId: chequeIds[0] ?? cashPaymentId ?? invoiceIds[0],
            after: result,
          },
          tx,
        );

        if (requestId) await tx.invoiceSettlementRequest.update({
          where: { id: requestId }, data: { result: result as Prisma.InputJsonValue },
        });
        return result;
      },
      { isolationLevel: Prisma.TransactionIsolationLevel.Serializable },
    );
    } catch (error) {
      // A concurrent retry may have committed the original request first.
      const committed = await replay();
      if (committed !== null) return committed;
      throw error;
    }
  }

  private buildWhere(
    filters: InvoiceListFilters,
  ): Prisma.ArsenInvoiceWhereInput {
    const where: Prisma.ArsenInvoiceWhereInput = {};

    const q = filters.q?.trim();

    if (q != null && q.length > 0) {
      const conditions: Prisma.ArsenInvoiceWhereInput[] = [
        {
          invoiceNumber: {
            contains: q,
            mode: 'insensitive',
          },
        },
        {
          arsenBusinessPartnerName: {
            contains: q,
            mode: 'insensitive',
          },
        },
        {
          company: {
            name: {
              contains: q,
              mode: 'insensitive',
            },
          },
        },
      ];

      const numericFactorId = Number(q);

      if (
        Number.isInteger(numericFactorId) &&
        numericFactorId >= 0 &&
        numericFactorId <= 2147483647
      ) {
        conditions.push({
          arsenFactorId: numericFactorId,
        });
      }

      where.OR = conditions;
    }

    const companyId = filters.companyId?.trim();

    if (companyId != null && companyId.length > 0) {
      if (!UUID_PATTERN.test(companyId)) {
        throw new BadRequestException('Invalid companyId.');
      }

      where.companyId = companyId;
    }

    const dateFrom = this.readJalaliDate(filters.dateFrom, 'dateFrom');
    const dateTo = this.readJalaliDate(filters.dateTo, 'dateTo');

    if (dateFrom != null && dateTo != null && dateFrom > dateTo) {
      throw new BadRequestException('dateFrom cannot be after dateTo.');
    }

    if (dateFrom != null || dateTo != null) {
      where.invoiceDate = {
        ...(dateFrom == null ? {} : { gte: dateFrom }),
        ...(dateTo == null ? {} : { lte: dateTo }),
      };
    }

    return where;
  }

  private readPositiveInteger(
    raw: string | undefined,
    field: string,
  ): number | null {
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

  private readPageSize(raw: string | undefined): number {
    const value = this.readPositiveInteger(raw, 'pageSize');

    if (value == null) {
      return DEFAULT_PAGE_SIZE;
    }

    if (!ALLOWED_PAGE_SIZES.has(value)) {
      throw new BadRequestException('pageSize must be one of 25, 50, or 100.');
    }

    return value;
  }

  private readJalaliDate(
    raw: string | undefined,
    field: string,
  ): string | null {
    const normalized = raw?.trim();

    if (normalized == null || normalized.length === 0) {
      return null;
    }

    if (!JALALI_DATE_PATTERN.test(normalized)) {
      throw new BadRequestException(`${field} must use YYYY/MM/DD.`);
    }

    return normalized;
  }

  private decimalString(value: { toString(): string } | null): string | null {
    return value == null ? null : value.toString();
  }

  private paymentSummary(invoice: {
    factorPayablePrice: Prisma.Decimal | null;
    chequeAllocations: Array<{ amount: Prisma.Decimal }>;
    cashPaymentAllocations: Array<{ amount: Prisma.Decimal }>;
    discountAllocations: Array<{ amount: Prisma.Decimal }>;
    offsetAllocations?: Array<{ amount: Prisma.Decimal }>;
  }) {
    const payable = new Prisma.Decimal(invoice.factorPayablePrice ?? 0);
    const paid = [
      ...invoice.chequeAllocations,
      ...invoice.cashPaymentAllocations,
    ].reduce(
      (sum, allocation) => sum.plus(new Prisma.Decimal(allocation.amount)),
      new Prisma.Decimal(0),
    );
    const discount = invoice.discountAllocations.reduce(
      (sum, allocation) => sum.plus(new Prisma.Decimal(allocation.amount)),
      new Prisma.Decimal(0),
    );
    const offset = (invoice.offsetAllocations ?? []).reduce((sum, a) => sum.plus(a.amount), new Prisma.Decimal(0));
    const settled = paid.plus(discount).plus(offset);
    const rawRemaining = payable.minus(settled);
    const remaining = rawRemaining.gt(0) ? rawRemaining : new Prisma.Decimal(0);
    const paymentStatus = settled.lte(0)
      ? 'UNPAID'
      : remaining.lte(0)
        ? 'PAID'
        : 'PARTIAL';

    return {
      paidAmount: paid.toString(),
      discountAmount: discount.toString(),
      offsetAmount: offset.toString(),
      settledAmount: settled.toString(),
      remainingAmount: remaining.toString(),
      paymentStatus,
      isPaid: paymentStatus === 'PAID',
    };
  }

  private readInvoiceIds(raw: string): string[] {
    return this.uniqueInvoiceIds(raw.split(','));
  }

  private uniqueInvoiceIds(values: string[]): string[] {
    const normalized = values.map((value) => value.trim()).filter(Boolean);

    if (normalized.length === 0) {
      throw new BadRequestException('At least one invoice id is required.');
    }

    if (normalized.some((id) => !UUID_PATTERN.test(id))) {
      throw new BadRequestException('One or more invoice ids are invalid.');
    }

    const unique = [...new Set(normalized)];
    if (unique.length !== normalized.length) {
      throw new BadRequestException('Duplicate invoice ids are not allowed.');
    }

    return unique;
  }

  private settlementInvoiceSelect() {
    return {
      id: true,
      invoiceNumber: true,
      invoiceDate: true,
      settlementDate: true,
      paymentDays: true,
      factorDocType: true,
      factorPayablePrice: true,
      isDeletedInArsen: true,
      company: { select: { id: true, name: true } },
      chequeAllocations: {
        where: { cheque: { deletedAt: null, AND: [{ OR: [{ clearingStatus: null }, { clearingStatus: { notIn: ['BOUNCED', 'VOIDED'] } }] }], OR: [{ status: null }, { status: { notIn: ['CANCELLED', 'Cancelled', 'BOUNCED', 'VOIDED'] } }] } },
        select: { amount: true },
      },
      cashPaymentAllocations: {
        where: { cashPayment: { deletedAt: null } },
        select: { amount: true },
      },
      discountAllocations: { select: { amount: true } },
      offsetAllocations: { select: { amount: true } },
    } satisfies Prisma.ArsenInvoiceSelect;
  }

  private validateSettlementInvoices<
    T extends {
      id: string;
      factorDocType: number;
      factorPayablePrice: Prisma.Decimal | null;
      isDeletedInArsen: boolean;
      company: { id: string; name: string };
      chequeAllocations: Array<{ amount: Prisma.Decimal }>;
      cashPaymentAllocations: Array<{ amount: Prisma.Decimal }>;
      discountAllocations: Array<{ amount: Prisma.Decimal }>;
    offsetAllocations?: Array<{ amount: Prisma.Decimal }>;
    },
  >(invoiceIds: string[], rows: T[]): T[] {
    if (rows.length !== invoiceIds.length) {
      throw new NotFoundException('One or more invoices were not found.');
    }

    const byId = new Map(rows.map((row) => [row.id, row]));
    const invoices = invoiceIds.map((id) => byId.get(id)!);
    const companyId = invoices[0].company.id;

    if (invoices.some((invoice) => invoice.company.id !== companyId)) {
      throw new BadRequestException(
        'All selected invoices must belong to one company.',
      );
    }

    if (
      invoices.some(
        (invoice) => invoice.factorDocType !== 1 || invoice.isDeletedInArsen,
      )
    ) {
      throw new BadRequestException(
        'Only active purchase invoices can be settled.',
      );
    }

    if (
      invoices.some((invoice) =>
        new Prisma.Decimal(this.paymentSummary(invoice).remainingAmount).lte(0),
      )
    ) {
      throw new ConflictException(
        'One or more selected invoices are already fully settled.',
      );
    }

    return invoices;
  }

  private async validateSettlementBankAccounts(
    tx: Prisma.TransactionClient,
    dto: CreateInvoiceSettlementDto,
  ) {
    const requested = [
      dto.cheque?.bankAccountId,
      ...(dto.cheques ?? []).map(cheque => cheque.bankAccountId),
      dto.cash?.bankAccountId,
    ].filter((value): value is string => value != null);
    const unique = [...new Set(requested)];
    const count = await tx.bankAccount.count({
      where: { id: { in: unique }, deletedAt: null },
    });

    if (count !== unique.length) {
      throw new BadRequestException('One or more bank accounts are invalid.');
    }
  }

  private allocateAmount<T extends { id: string }>(
    total: Prisma.Decimal,
    invoices: T[],
    remainingByInvoice: Map<string, Prisma.Decimal>,
  ) {
    let unallocated = total;
    const result: Array<{ invoiceId: string; amount: Prisma.Decimal }> = [];

    for (const invoice of invoices) {
      if (unallocated.lte(0)) {
        break;
      }

      const remaining = remainingByInvoice.get(invoice.id);
      if (remaining == null || remaining.lte(0)) {
        continue;
      }

      const amount = remaining.lt(unallocated) ? remaining : unallocated;
      result.push({ invoiceId: invoice.id, amount });
      remainingByInvoice.set(invoice.id, remaining.minus(amount));
      unallocated = unallocated.minus(amount);
    }

    if (unallocated.gt(0)) {
      throw new ConflictException(
        'Invoice balances changed while the settlement was being created.',
      );
    }

    return result;
  }
}
