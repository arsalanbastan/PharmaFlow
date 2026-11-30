// Integer units of 0.0001 rial. Largest remainder preserves the exact total.
export type AllocationBalance = { id: string; balance: bigint };
export function proportionalAllocation(rows: readonly AllocationBalance[], total: bigint): Map<string, bigint> {
  const capacity = rows.reduce((sum, row) => sum + row.balance, 0n);
  if (total < 0n || total > capacity || rows.some(row => row.balance < 0n) ||
      new Set(rows.map(row => row.id)).size !== rows.length) throw new RangeError('Invalid allocation');
  if (capacity === 0n) return new Map(rows.map(row => [row.id, 0n]));
  const shares = rows.map(row => ({ id: row.id, amount: total * row.balance / capacity,
    remainder: total * row.balance % capacity }));
  let left = total - shares.reduce((sum, row) => sum + row.amount, 0n);
  shares.sort((a,b) => a.remainder > b.remainder ? -1 : a.remainder < b.remainder ? 1 : a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
  for (const share of shares) { if (left === 0n) break; share.amount++; left--; }
  return new Map(shares.map(row => [row.id, row.amount]));
}
export function manualAllocation(rows: readonly AllocationBalance[], total: bigint, requested: readonly {id: string; amount: bigint}[]): Map<string,bigint> {
  const balances = new Map(rows.map(row => [row.id,row.balance]));
  const result = new Map<string,bigint>();
  for (const row of requested) {
    const balance = balances.get(row.id);
    if (balance == null || result.has(row.id) || row.amount < 0n || row.amount > balance) throw new RangeError('Invalid manual allocation');
    result.set(row.id,row.amount);
  }
  if ([...result.values()].reduce((sum, amount) => sum + amount,0n) !== total) throw new RangeError('Allocation total mismatch');
  return result;
}
