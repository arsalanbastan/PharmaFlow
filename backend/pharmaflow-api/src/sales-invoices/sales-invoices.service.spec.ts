import { Prisma } from '@prisma/client';

import { SalesInvoicesService } from './sales-invoices.service';

describe('SalesInvoicesService', () => {
  it('uses catalog snapshots and calculates invoice totals on the server', async () => {
    const catalogId = '11111111-1111-4111-8111-111111111111';
    const profile = {
      id: 'default',
      sellerName: 'داروخانه دکتر خسروانی',
      manualServiceTariff: new Prisma.Decimal(81000),
      freeServiceTariff: new Prisma.Decimal(727000),
      legalName: null,
      nationalId: null,
      economicCode: null,
      phone: '07700000000',
      address: 'کنگان',
      logoData: null,
    };
    const created = {
      id: '22222222-2222-4222-8222-222222222222',
      sequence: 12n,
      invoiceNumber: null,
      issueDate: new Date('2026-09-17T00:00:00.000Z'),
      buyerName: 'خریدار تست',
      buyerNationalId: null,
      buyerPhone: null,
      buyerAddress: null,
      sellerName: profile.sellerName,
      sellerLegalName: null,
      sellerNationalId: null,
      sellerEconomicCode: null,
      sellerPhone: profile.phone,
      sellerAddress: profile.address,
      sellerLogoData: null,
      subtotal: new Prisma.Decimal(190),
      discount: new Prisma.Decimal(20),
      payableAmount: new Prisma.Decimal(170),
      notes: null,
      status: 'ISSUED',
      createdAt: new Date(),
      updatedAt: new Date(),
      items: [
        {
          id: 'item-1',
          catalogItemId: catalogId,
          arsenDrugId: 10n,
          itemName: 'داروی تست',
          barcode: null,
          unit: 'عدد',
          quantity: new Prisma.Decimal(2),
          unitPrice: new Prisma.Decimal(100),
          lineDiscount: new Prisma.Decimal(10),
          lineTotal: new Prisma.Decimal(190),
        },
      ],
    };
    const updated = { ...created, invoiceNumber: 'PF-00000012' };
    const tx = {
      salesInvoice: {
        create: jest.fn().mockResolvedValue(created),
        update: jest.fn().mockResolvedValue(updated),
      },
    };
    const prisma = {
      salesInvoiceProfile: { upsert: jest.fn().mockResolvedValue(profile) },
      arsenCatalogItem: {
        findMany: jest.fn().mockResolvedValue([
          {
            id: catalogId,
            arsenDrugId: 10n,
            category: 'DRUG',
            persianName: 'داروی تست',
            genericName: null,
            persianBrandName: null,
            unit: 'عدد',
          },
        ]),
      },
      $transaction: jest.fn((callback: (database: typeof tx) => unknown) =>
        callback(tx),
      ),
    };
    const auditLog = { record: jest.fn().mockResolvedValue(undefined) };
    const service = new SalesInvoicesService(
      prisma as never,
      auditLog as never,
    );

    const result = await service.create({
      issueDate: '2026-09-17T00:00:00.000Z',
      buyerName: 'خریدار تست',
      discount: 20,
      items: [
        {
          catalogItemId: catalogId,
          quantity: 2,
          unitPrice: 100,
          lineDiscount: 10,
        },
      ],
    });

    expect(tx.salesInvoice.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          subtotal: new Prisma.Decimal(190),
          discount: new Prisma.Decimal(20),
          payableAmount: new Prisma.Decimal(170),
        }),
      }),
    );
    expect(result).toEqual(
      expect.objectContaining({
        invoiceNumber: 'PF-00000012',
        payableAmount: '170',
      }),
    );

    await service.create({
      issueDate: '2026-09-17T00:00:00.000Z',
      items: [{ catalogItemId: catalogId, quantity: 1, unitPrice: 100 }],
    });
    expect(tx.salesInvoice.create).toHaveBeenLastCalledWith(
      expect.objectContaining({ data: expect.objectContaining({ buyerName: '' }) }),
    );

    await service.create({
      issueDate: '2026-09-17T00:00:00.000Z',
      invoiceType: 'GOODS',
      items: [{ catalogItemId: catalogId, quantity: 1, unitPrice: 100 }],
    });
    expect(tx.salesInvoice.create).toHaveBeenLastCalledWith(
      expect.objectContaining({ data: expect.objectContaining({
        serviceTariff: new Prisma.Decimal(0),
        payableAmount: new Prisma.Decimal(100),
      }) }),
    );

    await service.create({
      issueDate: '2026-09-17T00:00:00.000Z',
      invoiceType: 'OTC',
      items: [{ catalogItemId: catalogId, quantity: 1, unitPrice: 100 }],
    });
    expect(tx.salesInvoice.create).toHaveBeenLastCalledWith(
      expect.objectContaining({ data: expect.objectContaining({
        serviceTariff: new Prisma.Decimal(81000),
        payableAmount: new Prisma.Decimal(81100),
      }) }),
    );

    await service.create({
      issueDate: '2026-09-17T00:00:00.000Z',
      invoiceType: 'FREE',
      items: [{ catalogItemId: catalogId, quantity: 1, unitPrice: 100 }],
    });
    expect(tx.salesInvoice.create).toHaveBeenLastCalledWith(
      expect.objectContaining({ data: expect.objectContaining({
        serviceTariff: new Prisma.Decimal(727000),
        payableAmount: new Prisma.Decimal(727100),
      }) }),
    );
  });
});

describe('company sales accounting', () => {
  const companyId = '11111111-1111-4111-8111-111111111111';
  const requestId = '22222222-2222-4222-8222-222222222222';
  const catalogItemId = '33333333-3333-4333-8333-333333333333';
  function setup() {
    let committed: any = null;
    const entries: any[] = [];
    const tx = {
      company: {findFirst: jest.fn().mockResolvedValue({id:companyId,name:'Company'})},
      salesInvoice: {
        create: jest.fn(async ({data}:any)=>({...data,sequence:1n,items:[]})),
        update: jest.fn(async ({data}:any)=>({...tx.salesInvoice.create.mock.calls[0][0].data,...data,sequence:1n,items:[]})),
      },
      companyReceivableEntry: {create: jest.fn(async ({data}:any)=>{entries.push(data);return data;})},
    };
    const prisma = {
      salesInvoice:{findUnique:jest.fn(async()=>committed)},
      salesInvoiceProfile:{upsert:jest.fn().mockResolvedValue({sellerName:'Pharmacy',manualServiceTariff:0,freeServiceTariff:0})},
      arsenCatalogItem:{findMany:jest.fn().mockResolvedValue([{id:catalogItemId,arsenDrugId:1n,category:'GOODS',persianName:'Item'}])},
      $transaction:jest.fn(async (callback:any)=>{
        const before = entries.length;
        try {
          const result = await callback(tx);
          committed = await tx.salesInvoice.update.mock.results[0].value;
          return result;
        } catch(error) { entries.length=before; throw error; }
      }),
    };
    const audit={record:jest.fn().mockResolvedValue(undefined)};
    const service=new SalesInvoicesService(prisma as never,audit as never);
    const dto={buyerCompanyId:companyId,accountingRequestId:requestId,issueDate:new Date().toISOString(),
      invoiceType:'GOODS' as const,settlementMode:'CREDIT' as const,
      items:[{catalogItemId,quantity:2,unitPrice:100}],discount:10};
    return {service,tx,prisma,entries,dto};
  }
  it('creates exact credit receivable and replays without another invoice',async()=>{
    const {service,tx,entries,dto}=setup();
    await service.createCompanySale(dto);
    expect(entries).toHaveLength(1);
    expect(entries[0]).toMatchObject({companyId,kind:'RECEIVABLE',amount:new Prisma.Decimal(190),reference:'PF-00000001'});
    await service.createCompanySale(dto);
    expect(tx.salesInvoice.create).toHaveBeenCalledTimes(1);
    expect(entries).toHaveLength(1);
    await expect(service.createCompanySale({...dto,discount:20})).rejects.toThrow();
  });
  it('does not create a receivable for cash sales',async()=>{
    const {service,tx,dto}=setup();
    await service.createCompanySale({...dto,settlementMode:'CASH'});
    expect(tx.companyReceivableEntry.create).not.toHaveBeenCalled();
  });
  it('propagates receivable creation failure instead of reporting success',async()=>{
    const {service,tx,entries,dto}=setup();
    tx.companyReceivableEntry.create.mockRejectedValueOnce(new Error('ledger unavailable'));
    await expect(service.createCompanySale(dto)).rejects.toThrow('ledger unavailable');
    expect(entries).toHaveLength(0);
  });
  it('rejects company sale fields on ordinary sale route service',async()=>{
    const {service,dto,tx}=setup();
    await expect(service.create(dto)).rejects.toThrow();
    expect(tx.salesInvoice.create).not.toHaveBeenCalled();
  });
});
