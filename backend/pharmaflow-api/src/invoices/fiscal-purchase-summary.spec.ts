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
