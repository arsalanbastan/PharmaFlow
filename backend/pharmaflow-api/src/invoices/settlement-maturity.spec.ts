import { remainingChequeMaturity, weightedMaturity } from './settlement-maturity';

describe('settlement maturity', () => {
  const debt = [{ amount: '600000000', date: '2027-02-24' }];
  it('weights due dates by outstanding amounts, not invoice count', () => {
    expect(weightedMaturity([
      { amount: '100000000', date: '2027-02-20' },
      { amount: '200000000', date: '2027-02-24' },
      { amount: '300000000', date: '2027-02-28' },
    ])).toBe('2027-02-25');
  });
  it('preserves the original weighted moment when cash is paid early', () => {
    expect(remainingChequeMaturity(debt, [{ amount: '200000000', date: '2027-02-04' }], 10))
      .toEqual({ maturity: '2027-03-06', finalDueDate: '2027-03-16' });
  });
  it('moves remaining maturity earlier when cash is paid late', () => {
    expect(remainingChequeMaturity(debt, [{ amount: '200000000', date: '2027-03-06' }]))
      .toEqual({ maturity: '2027-02-19', finalDueDate: '2027-02-19' });
  });
  it('handles month, year and Gregorian leap-day boundaries', () => {
    expect(weightedMaturity([{ amount: '1', date: '2028-02-28' }, { amount: '1', date: '2028-03-01' }])).toBe('2028-02-29');
    expect(remainingChequeMaturity([{ amount: '1', date: '2026-12-31' }], [], 1)?.finalDueDate).toBe('2027-01-01');
  });
  it('does not lose precision on large decimal amounts', () => {
    expect(weightedMaturity([{ amount: '9999999999999999.0001', date: '2027-02-24' }, { amount: '9999999999999999.0000', date: '2027-02-25' }])).toBe('2027-02-24');
  });
  it('returns no cheque date for full cash settlement and rejects overpayment', () => {
    expect(remainingChequeMaturity(debt, debt)).toBeNull();
    expect(() => remainingChequeMaturity(debt, [{ amount: '600000001', date: '2027-02-24' }])).toThrow();
    expect(weightedMaturity([])).toBeNull();
  });
  it('rejects invalid dates, negative amounts and invalid grace periods', () => {
    expect(() => weightedMaturity([{ amount: '1', date: '2027-02-29' }])).toThrow();
    expect(() => weightedMaturity([{ amount: '-1', date: '2027-02-24' }])).toThrow();
    expect(() => remainingChequeMaturity(debt, [], -1)).toThrow();
  });
  it('calculates the weighted date of multiple cheques', () => {
    expect(weightedMaturity([
      { amount: '200', date: '2027-02-24' },
      { amount: '200', date: '2027-03-06' },
      { amount: '200', date: '2027-03-16' },
    ])).toBe('2027-03-06');
  });
});
