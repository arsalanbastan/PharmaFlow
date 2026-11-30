import { invoiceDueDate, sourceDateToIso } from './invoice-due-date';

describe('invoice due dates', () => {
  it('converts source Jalali dates and Persian digits', () => {
    expect(sourceDateToIso('1405/01/01')).toBe('2026-03-21');
    expect(sourceDateToIso('۱۴۰۵/۰۱/۰۱')).toBe('2026-03-21');
  });
  it('handles the Jalali leap boundary', () => {
    expect(sourceDateToIso('1403/12/30')).toBe('2025-03-20');
    expect(sourceDateToIso('1404/12/30')).toBeNull();
  });
  it('prefers explicit due date and uses term only when absent', () => {
    expect(invoiceDueDate({ invoiceDate: '1405/01/01', settlementDate: '1405/01/05', paymentDays: 10 })).toBe('2026-03-25');
    expect(invoiceDueDate({ invoiceDate: '1405/01/01', paymentDays: 10 })).toBe('2026-03-31');
    expect(invoiceDueDate({ invoiceDate: '1405/01/01', paymentDays: 0 })).toBe('2026-03-21');
  });
  it('never invents missing or malformed due dates', () => {
    expect(invoiceDueDate({ invoiceDate: '1405/01/01' })).toBeNull();
    expect(invoiceDueDate({ settlementDate: '1405/13/01', invoiceDate: '1405/01/01', paymentDays: 10 })).toBeNull();
  });
});
