import { manualAllocation, proportionalAllocation } from './settlement-allocation';

describe('settlement allocations', () => {
  const rows = [{id:'a',balance:100n},{id:'b',balance:200n},{id:'c',balance:300n}];
  it('preserves every unit when splitting proportionally', () => {
    const result = proportionalAllocation(rows, 401n);
    expect([...result.values()].reduce((a,b)=>a+b,0n)).toBe(401n);
    expect(result.get('a')).toBe(67n);
    expect(result.get('b')).toBe(134n);
    expect(result.get('c')).toBe(200n);
  });
  it('never exceeds any balance at full settlement', () => {
    const result = proportionalAllocation(rows,600n);
    for (const row of rows) expect(result.get(row.id)).toBe(row.balance);
  });
  it('rejects duplicate, excessive and incomplete manual allocations', () => {
    expect(()=>manualAllocation(rows,100n,[{id:'a',amount:50n},{id:'a',amount:50n}])).toThrow();
    expect(()=>manualAllocation(rows,101n,[{id:'a',amount:101n}])).toThrow();
    expect(()=>manualAllocation(rows,100n,[{id:'a',amount:99n}])).toThrow();
  });
});
