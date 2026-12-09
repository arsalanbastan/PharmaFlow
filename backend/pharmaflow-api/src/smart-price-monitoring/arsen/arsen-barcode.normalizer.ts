import {
  normalizeDigits,
} from '../ttac/ttac.client';

import {
  safeGtin,
} from '../matching/matching.normalizer';

export function normalizeArsenGtin(
  value: unknown,
): string | null {
  const raw = normalizeDigits(
    String(value ?? ''),
  ).trim();

  if (!/^\d+$/.test(raw)) {
    return null;
  }

  if (/^0+$/.test(raw)) {
    return null;
  }

  // Preserve already valid standard GTIN values.
  const direct = safeGtin(raw);

  if (direct) {
    return direct;
  }

  // Arsen stores some barcodes with extra leading zeros.
  // Never truncate significant digits.
  const unpadded = raw.replace(/^0+/, '');

  if (unpadded === raw) {
    return null;
  }

  if (![8, 12, 13, 14].includes(unpadded.length)) {
    return null;
  }

  // The standard validator still checks the checksum.
  return safeGtin(unpadded);
}