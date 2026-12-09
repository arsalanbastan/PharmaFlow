import {
  normalizeDigits,
  normalizeGenericCode,
  normalizeGtin,
} from '../ttac/ttac.client';

import { TtacRecord } from '../ttac/ttac.types';
import { ReferenceIdentity } from './matching.types';

export function normalizeText(value: unknown): string {
  return normalizeDigits(String(value ?? ''))
    .normalize('NFKC')
    .toLowerCase()
    .replace(/[\u064a\u0649]/g, '\u06cc')
    .replace(/\u0643/g, '\u06a9')
    .replace(/[\u064b-\u065f\u0670\u0640]/g, '')
    .replace(/[\u200c\u200d]/g, ' ')
    .replace(/[\u00ae\u2122]/g, '')
    .replace(/\s+/g, ' ')
    .trim();
}

export function safeGenericCode(value: unknown): string | null {
  try {
    return normalizeGenericCode(
      String(value ?? ''),
    ).padStart(5, '0');
  } catch {
    return null;
  }
}

export function safeGtin(value: unknown): string | null {
  try {
    return normalizeGtin(String(value ?? ''));
  } catch {
    return null;
  }
}

export function normalizeIrc(value: unknown): string | null {
  const result = normalizeDigits(
    String(value ?? ''),
  ).trim();

  return /^\d{16}$/.test(result) &&
    !/^0+$/.test(result)
    ? result
    : null;
}

export function normalizeForm(value: unknown): string {
  const text = normalizeText(value);

  const aliases: Record<string, string> = {
    tablet: 'tablet',
    tab: 'tablet',
    '\u0642\u0631\u0635': 'tablet',
    capsule: 'capsule',
    cap: 'capsule',
    '\u06a9\u067e\u0633\u0648\u0644': 'capsule',
    injection: 'injection',
    ampoule: 'injection',
    syrup: 'syrup',
    suspension: 'suspension',
    'eye drops': 'eye-drops',
    'ophthalmic drops': 'eye-drops',
    'solution, drops ophthalmic': 'eye-drops',
    cream: 'cream',
    ointment: 'ointment',
    gel: 'gel',
  };

  return aliases[text] ?? text;
}

export function normalizeRelease(value: unknown): string {
  const text = normalizeText(value);

  if (/^(xr|er|sr|cr|extended release|sustained release)$/.test(text)) {
    return 'modified-release';
  }

  if (/^(ir|immediate release)$/.test(text)) {
    return 'immediate-release';
  }

  return text;
}

export function normalizeMeasure(value: unknown): string {
  const text = normalizeText(value)
    .replace(/\u066b/g, '.')
    .replace(/\s+/g, '');

  const match = text.match(
    /^(\d+(?:\.\d+)?)(mg|mcg|ug|\u03bcg|g|ml|%)$/,
  );

  if (!match) return text;

  const amount = Number(match[1]);
  const unit = match[2];

  if (unit === 'g') {
    return String(amount * 1000) + 'mg';
  }

  if (['ug', 'mcg', '\u03bcg'].includes(unit)) {
    return String(amount / 1000) + 'mg';
  }

  return String(amount) + unit;
}

export function referenceIdentity(
  record: TtacRecord,
): ReferenceIdentity {
  const rawEnglish = String(record.BrandName ?? '');
  const rawPersian = String(record.PersianBrandName ?? '');

  const englishParts = rawEnglish.trim().split(/\s{2,}/);
  const persianParts = rawPersian.trim().split(/\s{2,}/);

  const brandName = englishParts.length > 1
    ? normalizeText(englishParts[0])
    : '';

  const persianBrandName = persianParts.length > 1
    ? normalizeText(persianParts[0])
    : '';

  const details = normalizeText(
    englishParts.slice(1).join(' '),
  );

  let dosageForm = '';

  if (/ophthalmic/.test(details) &&
      /drops/.test(details)) {
    dosageForm = 'eye-drops';
  } else if (/^tablet\b/.test(details)) {
    dosageForm = 'tablet';
  } else if (/^capsule\b/.test(details)) {
    dosageForm = 'capsule';
  } else if (/^injection\b/.test(details)) {
    dosageForm = 'injection';
  } else if (/^syrup\b/.test(details)) {
    dosageForm = 'syrup';
  } else if (/^suspension\b/.test(details)) {
    dosageForm = 'suspension';
  } else if (/^cream\b/.test(details)) {
    dosageForm = 'cream';
  } else if (/^ointment\b/.test(details)) {
    dosageForm = 'ointment';
  }

  const strengthMatch = details.match(
    /\b\d+(?:\.\d+)?\s*(?:mcg|ug|mg|g|%)(?=\s|\/|$)/g,
  ) ?? [];

  const strength = strengthMatch.length === 1 &&
    !details.includes('/')
    ? normalizeMeasure(strengthMatch[0])
    : '';

  const volumeMatch = details.match(
    /(\d+(?:\.\d+)?)\s*ml$/,
  );

  const volume = volumeMatch
    ? normalizeMeasure(volumeMatch[0])
    : '';

  let releaseType = '';

  if (/extended release|sustained release|controlled release/.test(details)) {
    releaseType = 'modified-release';
  } else if (/delayed release|enteric coated/.test(details)) {
    releaseType = 'delayed-release';
  } else if (
    /^(tablet|capsule)\s+oral\b/.test(details)
  ) {
    releaseType = 'immediate-release';
  }

  return {
    genericName: normalizeText(record.DrugGenericName),
    brandName,
    persianBrandName,
    strength,
    dosageForm,
    volume,
    releaseType,
  };
}