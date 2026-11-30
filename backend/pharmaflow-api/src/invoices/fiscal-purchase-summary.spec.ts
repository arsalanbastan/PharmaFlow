import { Prisma } from '@prisma/client';
import { fiscalPurchaseSummary } from './fiscal-purchase-summary';
describe('fiscal purchase reconstruction', () => {
  it('carries old invoices once and counts new cash against opening debt', () => {
    const result = fiscalPurchaseSummary([
      { id:'old',invoiceDate:'1404/12/01',factorDocType:1,factorPayablePrice:new Prisma.Decimal(100),cash:[{amount:new Prisma.Decimal(30),date:'2026-04-01'}],cheques:[],discounts:[] },
      { id:'new',invoiceDate:'1405/02/01',factorDocType:1,factorPayablePrice:new Prisma.Decimal(200),cash:[],cheques:[],discounts:[] },
    ],'2026-03-21','2027-03-21');
    expect(result).toMatchObject({openingPayable:'100',purchases:'200',cashAllocated:'30',closingPayable:'270',currentPriorYearPayable:'70',carryInvoiceIds:['old']});
  });
});

describe('fiscal offset regression', () => {
  const d = (amount: string) => new Prisma.Decimal(amount);
  it('keeps offsets separate from cash, cheques and discounts', () => {
    const result = fiscalPurchaseSummary([{
      id:'purchase', invoiceDate:'1405/02/01', factorDocType:1,
      factorPayablePrice:d('5000000000'), cash:[{amount:d('100000000'),date:'2026-05-01'}],
      cheques:[{amount:d('200000000'),date:'2026-05-02'}],
      discounts:[{amount:d('50000000'),date:'2026-05-03'}],
      offsets:[{amount:d('1200000000'),date:'2026-05-04'}],
    }],'2026-03-21','2027-03-21');
    expect(result).toMatchObject({cashAllocated:'100000000',chequesAllocated:'200000000',
      discountsAllocated:'50000000',offsetsAllocated:'1200000000',closingPayable:'3450000000'});
  });
  it('does not count a prior-year offset again in the current year', () => {
    const result = fiscalPurchaseSummary([{
      id:'old',invoiceDate:'1404/02/01',factorDocType:1,factorPayablePrice:d('1000'),
      cash:[],cheques:[],discounts:[],offsets:[{amount:d('200'),date:'2025-12-01'},{amount:d('300'),date:'2026-05-01'}],
    }],'2026-03-21','2027-03-21');
    expect(result).toMatchObject({openingPayable:'800',offsetsAllocated:'300',closingPayable:'500',currentPriorYearPayable:'500'});
  });
  it('preserves fractional rial precision', () => {
    const result = fiscalPurchaseSummary([{
      id:'fraction',invoiceDate:'1405/02/01',factorDocType:1,factorPayablePrice:d('1000.0001'),
      cash:[],cheques:[],discounts:[],offsets:[{amount:d('999.9999'),date:'2026-05-01'}],
    }],'2026-03-21','2027-03-21');
    expect(result.closingPayable).toBe('0.0002');
    expect(result.currentUnpaidCount).toBe(1);
  });
});
