import { normalizeArsenGtin } from './arsen-barcode.normalizer';

import { CatalogIdentity } from '../matching/matching.types';

import {
  normalizeText,
  normalizeMeasure,
  normalizeIrc,
  safeGenericCode,
} from '../matching/matching.normalizer';

export interface ArsenCatalogRow {
  ArsenDrugID: string | number | bigint;
  NationalCode?: unknown;
  NationalType?: unknown;
  PersianName?: unknown;
  GenericName?: unknown;
  PersianBrandName?: unknown;
  BrandName?: unknown;
  BrandCode?: unknown;
  Shape?: unknown;
  ShapeName?: unknown;
  Unit?: unknown;
  PacketQuantity?: unknown;
  PacketQuantity1?: unknown;
  DefQnt?: unknown;
  UnitQnt?: unknown;
  IsDrugs?: unknown;
  IsActiveDrug?: unknown;
  SalesPriceRial?: unknown;
  BarCode?: unknown;
  AllBarcodes?: unknown;
  AtcCode?: unknown;
  DrugDesc?: unknown;
  PurchaseInvoiceCount?: unknown;
  FirstPurchaseDate?: unknown;
  LastPurchaseDate?: unknown;
}

export interface AdaptedArsenCatalog {
  identity: CatalogIdentity;
  raw: ArsenCatalogRow;
  warnings: string[];
  lookupIdentifiers: string[];
  rejectedBarcodes: string[];
  purchaseInvoiceCount: number | null;
  hasPurchaseHistory: boolean;
  reportedDrugCategory: boolean | null;
  salesPriceRial: string | null;
  packetQuantity: number | null;
  packetQuantity1: number | null;
  requiresReview: boolean;
  identityConflict: boolean;
}

function text(value: unknown): string {
  return String(value ?? '').trim();
}

function positiveInteger(value: unknown): number | null {
  const raw = normalizeText(value);

  if (!/^\d+$/.test(raw)) return null;

  const n = Number(raw);

  return Number.isSafeInteger(n) && n > 0
    ? n
    : null;
}

function parseBoolean(value: unknown): boolean | null {
  const raw = normalizeText(value);

  if (raw === 'true' || raw === '1') return true;
  if (raw === 'false' || raw === '0') return false;

  return null;
}

function parsePrice(value: unknown): string | null {
  const raw = normalizeText(value)
    .replace(/\u066b/g, '.');

  if (!/^\d+(?:\.\d+)?$/.test(raw)) {
    return null;
  }

  if (!Number.isFinite(Number(raw)) ||
      Number(raw) <= 0) {
    return null;
  }

  return raw;
}

function extractMeasure(
  input: unknown,
  mode: 'strength' | 'volume',
): string {
  const raw = normalizeText(input)
    .replace(/\u066b/g, '.');

  if (!raw) return '';

  if (mode === 'strength' && raw.includes('/')) {
    return '';
  }

  const pattern = mode === 'volume'
    ? /\d+(?:\.\d+)?\s*ml\b/g
    : /\d+(?:\.\d+)?\s*(?:mcg|ug|mg|g|\u03bcg)(?![a-z])/g;

  const found = raw.match(pattern) ?? [];

  const unique = [...new Set(
    found.map(normalizeMeasure),
  )];

  return unique.length === 1
    ? unique[0]
    : '';
}

function extractForms(value: unknown): string[] {
  const raw = normalizeText(value);

  const forms = new Set<string>();

  if (/\b(tablet|tab)\b|\u0642\u0631\u0635/.test(raw)) {
    forms.add('tablet');
  }

  if (/\b(capsule|cap)\b|\u06a9\u067e\u0633\u0648\u0644/.test(raw)) {
    forms.add('capsule');
  }

  if (/\b(injection|ampoule|ampule)\b/.test(raw) ||
      /\u0622\u0645\u067e\u0648\u0644|\u062a\u0632\u0631\u06cc\u0642\u06cc/.test(raw)) {
    forms.add('injection');
  }

  if (/\bsyrup\b|\u0634\u0631\u0628\u062a/.test(raw)) {
    forms.add('syrup');
  }

  if (/\bsuspension\b|\u0633\u0648\u0633\u067e\u0627\u0646\u0633\u06cc\u0648\u0646/.test(raw)) {
    forms.add('suspension');
  }

  if (/\b(eye drops|ophthalmic drops)\b/.test(raw) ||
      /\u0642\u0637\u0631\u0647 \u0686\u0634\u0645\u06cc/.test(raw)) {
    forms.add('eye-drops');
  }

  if (/\bcream\b|\u06a9\u0631\u0645/.test(raw)) {
    forms.add('cream');
  }

  if (/\bointment\b|\u067e\u0645\u0627\u062f/.test(raw)) {
    forms.add('ointment');
  }

  return [...forms];
}

function uniqueEvidence(
  values: string[],
  field: string,
  warnings: string[],
): string | null {
  const unique = [...new Set(values.filter(Boolean))];

  if (unique.length > 1) {
    warnings.push(field + '_SOURCE_CONFLICT');
    return null;
  }

  return unique[0] ?? null;
}

export function adaptArsenCatalog(
  row: ArsenCatalogRow,
): AdaptedArsenCatalog {
  const warnings: string[] = [];

  if (typeof row.ArsenDrugID === 'number' &&
      !Number.isSafeInteger(row.ArsenDrugID)) {
    throw new Error('UNSAFE_ARSEN_DRUG_ID');
  }

  const arsenDrugId = text(row.ArsenDrugID);

  if (!/^[1-9]\d*$/.test(arsenDrugId)) {
    throw new Error('INVALID_ARSEN_DRUG_ID');
  }

  const genericCode = safeGenericCode(row.NationalCode);

  if (!genericCode) {
    warnings.push('GENERIC_CODE_MISSING_OR_INVALID');
  }

  const sourceNames = [
    row.PersianName,
    row.GenericName,
    row.PersianBrandName,
    row.BrandName,
  ];

  const forms = [
    ...extractForms(row.ShapeName),
    ...sourceNames.flatMap(extractForms),
  ];

  const dosageForm = uniqueEvidence(
    forms, 'DOSAGE_FORM', warnings,
  );

  const measureSources = [
    row.Unit,
    row.PersianBrandName,
    row.BrandName,
  ];

  const complexMeasure = measureSources.some(value =>
    /\d\s*(?:mg|g|mcg|ug|%)?\s*\//i.test(
      normalizeText(value),
    ),
  );

  const strength = complexMeasure
    ? null
    : uniqueEvidence(
        measureSources.map(x =>
          extractMeasure(x, 'strength'),
        ),
        'STRENGTH',
        warnings,
      );

  if (complexMeasure) {
    warnings.push('COMPLEX_STRENGTH_REQUIRES_REVIEW');
  }

  // Do not confuse concentration denominator with container volume.
  const volumeSources = measureSources.filter(
    x => !normalizeText(x).includes('/'),
  );

  const volume = uniqueEvidence(
    volumeSources.map(x =>
      extractMeasure(x, 'volume'),
    ),
    'VOLUME',
    warnings,
  );

  const releaseText = normalizeText(
    sourceNames.map(text).join(' '),
  );

  const releaseTypes: string[] = [];

  if (/\b(ir|immediate release)\b/.test(releaseText)) {
    releaseTypes.push('immediate-release');
  }

  if (/\b(xr|er|sr|cr|extended release|sustained release|controlled release)\b/.test(releaseText)) {
    releaseTypes.push('modified-release');
  }

  if (/\b(delayed release|enteric coated|dr)\b/.test(releaseText)) {
    releaseTypes.push('delayed-release');
  }

  const releaseType = uniqueEvidence(
    releaseTypes, 'RELEASE_TYPE', warnings,
  );

  const rawIdentifiers = [...new Set([
    text(row.BarCode),
    ...text(row.AllBarcodes).split('|').map(x => x.trim()),
  ].filter(Boolean))];

  const gtins = new Set<string>();
  const ircs = new Set<string>();
  const rejectedBarcodes: string[] = [];

  for (const identifier of rawIdentifiers) {
    const gtin = normalizeArsenGtin(identifier);

    if (gtin) {
      gtins.add(gtin);
      continue;
    }

    const irc = normalizeIrc(identifier);

    if (irc) {
      ircs.add(irc);
      warnings.push('IRC_FORMAT_CANDIDATE');
      continue;
    }

    rejectedBarcodes.push(identifier);
  }

  if (gtins.size === 0 && ircs.size === 0) {
    warnings.push('NO_VALID_FORMAT_IDENTIFIER');
  }

  if (!strength) warnings.push('STRENGTH_UNKNOWN');
  if (!dosageForm) warnings.push('DOSAGE_FORM_UNKNOWN');

  const purchaseInvoiceCount = positiveInteger(
    row.PurchaseInvoiceCount,
  );

  if (purchaseInvoiceCount === null) {
    warnings.push('PURCHASE_HISTORY_NOT_CONFIRMED');
  }

  const salesPriceRial = parsePrice(
    row.SalesPriceRial,
  );

  if (!salesPriceRial) {
    warnings.push('INVALID_CURRENT_PRICE');
  }

  const identityConflict = warnings.some(
    x => x.endsWith('_SOURCE_CONFLICT'),
  );

  return {
    identity: {
      arsenDrugId,
      genericCode,
      genericName: text(row.GenericName) || null,
      brandName: text(row.BrandName) || null,
      persianBrandName: text(row.PersianBrandName) || null,
      strength,
      dosageForm,
      volume,
      releaseType,
      barcodes: [...gtins],
      // Unverified 16-digit values are lookup candidates,
      // not automatically trusted IRC mappings.
      ircs: [],
    },
    raw: { ...row },
    warnings: [...new Set(warnings)],
    lookupIdentifiers: [
      ...gtins,
      ...ircs,
    ],
    rejectedBarcodes,
    purchaseInvoiceCount,
    hasPurchaseHistory: purchaseInvoiceCount !== null,
    reportedDrugCategory: parseBoolean(row.IsDrugs),
    salesPriceRial,
    packetQuantity: positiveInteger(row.PacketQuantity),
    packetQuantity1: positiveInteger(row.PacketQuantity1),
    requiresReview: warnings.length > 0,
    identityConflict,
  };
}