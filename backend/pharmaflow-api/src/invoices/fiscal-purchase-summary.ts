import { Prisma } from '@prisma/client';
import { sourceDateToIso } from './invoice-due-date';

type Payment = { amount: Prisma.Decimal; date: string };
export type FiscalInvoice = { id: string; invoiceDate: string | null; factorDocType: number;
  factorPayablePrice: Prisma.Decimal | null; cash: Payment[]; cheques: Payment[]; discounts: Payment[]; offsets?: Payment[] };

export function fiscalPurchaseSummary(rows: readonly FiscalInvoice[], start: string, end: string) {
  const zero = () => new Prisma.Decimal(0);
  let opening = zero(), purchases = zero(), cash = zero(), cheques = zero(), discounts = zero(), offsets = zero();
  let currentOld = zero(), otherDocumentAmount = zero(), unclassified = 0, unpaid = 0;
  let latestPayment: string | null = null;
  const carryInvoiceIds: string[] = [];
  for (const row of rows) {
    const date = sourceDateToIso(row.invoiceDate);
    if (!date || row.factorPayablePrice == null) { unclassified++; continue; }
    const amount = new Prisma.Decimal(row.factorPayablePrice);
    if (row.factorDocType !== 1 || amount.lt(0)) {
      if (date >= start && date < end) otherDocumentAmount = otherDocumentAmount.plus(amount);
      continue;
    }
    const entries = [...row.cash, ...row.cheques, ...row.discounts, ...(row.offsets ?? [])];
    const before = entries.filter(p => p.date < start).reduce((s,p)=>s.plus(p.amount),zero());
    const all = entries.reduce((s,p)=>s.plus(p.amount),zero());
    if (date < start) {
      opening = opening.plus(amount.minus(before));
      const remaining = amount.minus(all);
      if (remaining.gt(0)) { currentOld = currentOld.plus(remaining); carryInvoiceIds.push(row.id); }
    } else if (date < end) purchases = purchases.plus(amount);
    if (date >= end) continue;
    if (amount.minus(all).gt(0)) unpaid++;
    const inYear = (items: Payment[]) => items.filter(p => p.date >= start && p.date < end).reduce((s,p)=>s.plus(p.amount),zero());
    cash = cash.plus(inYear(row.cash)); cheques = cheques.plus(inYear(row.cheques)); discounts = discounts.plus(inYear(row.discounts)); offsets = offsets.plus(inYear(row.offsets ?? []));
    for (const p of [...row.cash,...row.cheques]) {
      if (p.date < end && (latestPayment == null || p.date > latestPayment)) latestPayment = p.date;
    }
  }
  return {
    openingPayable: opening.toString(), purchases: purchases.toString(),
    cashAllocated: cash.toString(), chequesAllocated: cheques.toString(), discountsAllocated: discounts.toString(), offsetsAllocated: offsets.toString(),
    closingPayable: opening.plus(purchases).minus(cash).minus(cheques).minus(discounts).minus(offsets).toString(),
    currentPriorYearPayable: currentOld.toString(), currentUnpaidCount: unpaid,
    latestPaymentDate: latestPayment, carryInvoiceIds, otherDocumentAmount: otherDocumentAmount.toString(),
    unclassifiedInvoiceCount: unclassified,
    receivable: null, basis: 'CURRENT_ACTIVE_ALLOCATIONS_RECONSTRUCTION',
  };
}
