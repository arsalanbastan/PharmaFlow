// Convert source civil dates without relying on the server's local timezone.
const DAY = 86400000;
const persian = new Intl.DateTimeFormat('en-US-u-ca-persian-nu-latn', {
  timeZone: 'UTC', year: 'numeric', month: 'numeric', day: 'numeric',
});

export function sourceDateToIso(value: string | null | undefined): string | null {
  if (!value) return null;
  const normalized = value.trim().replace(/[۰-۹]/g, c => String(c.charCodeAt(0) - 1776))
    .replace(/[٠-٩]/g, c => String(c.charCodeAt(0) - 1632));
  const match = /^(\d{4})[/-](\d{1,2})[/-](\d{1,2})$/.exec(normalized);
  if (!match) return null;
  const [, ys, ms, ds] = match;
  const y = Number(ys), m = Number(ms), d = Number(ds);
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  if (y >= 1900 && y <= 2200 && normalized.includes('-')) {
    const date = new Date(Date.UTC(y, m - 1, d));
    return date.getUTCMonth() === m - 1 && date.getUTCDate() === d ? date.toISOString().slice(0, 10) : null;
  }
  if (y < 1300 || y > 1500) return null;
  // Search the exact Gregorian day whose ICU Persian calendar parts match.
  const start = Date.UTC(y + 621, 2, 18);
  for (let i = 0; i < 370; i++) {
    const date = new Date(start + i * DAY);
    const parts = persian.formatToParts(date);
    const get = (type: string) => Number(parts.find(p => p.type === type)?.value);
    if (get('year') === y && get('month') === m && get('day') === d) return date.toISOString().slice(0, 10);
  }
  return null;
}

export function invoiceDueDate(invoice: {
  invoiceDate?: string | null;
  settlementDate?: string | null;
  paymentDays?: number | null;
}): string | null {
  // Explicit source settlement date takes precedence; do not silently replace invalid dates.
  if (invoice.settlementDate?.trim()) return sourceDateToIso(invoice.settlementDate);
  const issued = sourceDateToIso(invoice.invoiceDate);
  const term = invoice.paymentDays;
  if (!issued || term == null || !Number.isSafeInteger(term) || term < 0 || term > 36500) return null;
  return new Date(Date.parse(issued + 'T00:00:00Z') + term * DAY).toISOString().slice(0, 10);
}
