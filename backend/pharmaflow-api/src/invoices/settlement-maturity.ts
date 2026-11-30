// Exact weighted maturity calculations; amounts are decimal strings in the same currency.
const DAY_MS = 86400000;
export type MaturityEntry = { amount: string; date: string };

function units(value: string): bigint {
  const match = /^(\d+)(?:\.(\d{1,4}))?$/.exec(value);
  if (!match) throw new RangeError('Invalid non-negative monetary amount');
  return BigInt(match[1]) * 10000n + BigInt((match[2] ?? '').padEnd(4, '0'));
}

function day(value: string): bigint {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) throw new RangeError('Expected ISO calendar date');
  const ms = Date.parse(value + 'T00:00:00.000Z');
  if (!Number.isFinite(ms) || new Date(ms).toISOString().slice(0, 10) !== value) {
    throw new RangeError('Invalid calendar date');
  }
  return BigInt(ms / DAY_MS);
}

function iso(value: bigint): string {
  const date = new Date(Number(value) * DAY_MS);
  if (!Number.isFinite(date.getTime())) throw new RangeError('Date outside supported range');
  const result = date.toISOString().slice(0, 10);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(result)) throw new RangeError('Date outside supported range');
  return result;
}

// Round to nearest calendar day; exact half-days round toward the later day.
function roundDay(n: bigint, d: bigint): bigint {
  const q = n / d;
  const r = n % d;
  return r >= 0n ? q + (2n * r >= d ? 1n : 0n) : q - (-2n * r > d ? 1n : 0n);
}

function totals(entries: readonly MaturityEntry[]) {
  let amount = 0n;
  let moment = 0n;
  for (const entry of entries) {
    const a = units(entry.amount);
    const date = day(entry.date);
    amount += a;
    moment += a * date;
  }
  return { amount, moment };
}

export function weightedMaturity(entries: readonly MaturityEntry[]): string | null {
  const { amount, moment } = totals(entries);
  return amount === 0n ? null : iso(roundDay(moment, amount));
}

// Obligations must already reflect the selected allocation and any agreed discounts.
// Cash payments are deducted at their actual calendar payment dates.
export function remainingChequeMaturity(
  obligations: readonly MaturityEntry[],
  cashPayments: readonly MaturityEntry[],
  graceDays = 0,
): { maturity: string; finalDueDate: string } | null {
  if (!Number.isSafeInteger(graceDays) || graceDays < 0) throw new RangeError('Invalid grace days');
  const debt = totals(obligations);
  const cash = totals(cashPayments);
  if (cash.amount > debt.amount) throw new RangeError('Cash exceeds allocated debt');
  const remaining = debt.amount - cash.amount;
  if (remaining === 0n) return null;
  const result = roundDay(debt.moment - cash.moment, remaining);
  return { maturity: iso(result), finalDueDate: iso(result + BigInt(graceDays)) };
}
