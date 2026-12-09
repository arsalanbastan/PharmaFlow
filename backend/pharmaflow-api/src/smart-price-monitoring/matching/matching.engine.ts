import { TtacRecord } from '../ttac/ttac.types';

import {
  CatalogIdentity,
  GenericCodeAction,
  MatchCandidate,
  MatchingResult,
} from './matching.types';

import {
  normalizeForm,
  normalizeIrc,
  normalizeMeasure,
  normalizeRelease,
  normalizeText,
  referenceIdentity,
  safeGenericCode,
  safeGtin,
} from './matching.normalizer';

function compareField(
  field: string,
  local: string,
  remote: string,
  evidence: string[],
  conflicts: string[],
  unknowns: string[],
): boolean {
  if (!local || !remote) {
    unknowns.push(field + '_UNKNOWN');
    return false;
  }

  if (local !== remote) {
    conflicts.push(field + '_MISMATCH');
    return false;
  }

  evidence.push(field + '_MATCH');
  return true;
}

export function evaluateCandidate(
  item: CatalogIdentity,
  record: TtacRecord,
): MatchCandidate {
  const evidence: string[] = [];
  const conflicts: string[] = [];
  const unknowns: string[] = [];

  const ref = referenceIdentity(record);
  const code = safeGenericCode(record.GenericCode);

  const gtin = safeGtin(record.GTIN);
  const irc = normalizeIrc(record.Irc);

  const gtinMatched = gtin !== null &&
    (item.barcodes ?? [])
      .map(safeGtin)
      .includes(gtin);

  const ircMatched = irc !== null &&
    (item.ircs ?? [])
      .map(normalizeIrc)
      .includes(irc);

  const identifierMatched = gtinMatched || ircMatched;

  if (gtinMatched) evidence.push('GTIN_MATCH');
  if (ircMatched) evidence.push('IRC_MATCH');

  if (!code) conflicts.push('INVALID_GENERIC_CODE');

  const genericMatched = compareField(
    'GENERIC_NAME',
    normalizeText(item.genericName),
    ref.genericName,
    evidence,
    conflicts,
    unknowns,
  );

  const englishBrand = normalizeText(item.brandName);
  const persianBrand = normalizeText(item.persianBrandName);

  const brandMatched =
    (!!englishBrand && englishBrand === ref.brandName) ||
    (!!persianBrand && persianBrand === ref.persianBrandName);

  if (brandMatched) {
    evidence.push('BRAND_MATCH');
  }

  const brandComparable =
    (!!englishBrand && !!ref.brandName) ||
    (!!persianBrand && !!ref.persianBrandName);

  if (!brandMatched && brandComparable) {
    unknowns.push('BRAND_NOT_CONFIRMED');
  }

  const strengthMatched = compareField(
    'STRENGTH',
    normalizeMeasure(item.strength),
    ref.strength,
    evidence,
    conflicts,
    unknowns,
  );

  const formMatched = compareField(
    'DOSAGE_FORM',
    normalizeForm(item.dosageForm),
    ref.dosageForm,
    evidence,
    conflicts,
    unknowns,
  );

  if (item.volume || ref.volume) {
    compareField(
      'VOLUME',
      normalizeMeasure(item.volume),
      ref.volume,
      evidence,
      conflicts,
      unknowns,
    );
  }

  if (item.releaseType || ref.releaseType) {
    compareField(
      'RELEASE_TYPE',
      normalizeRelease(item.releaseType),
      ref.releaseType,
      evidence,
      conflicts,
      unknowns,
    );
  }

  const nameMatched = genericMatched || brandMatched;

  const score =
    (identifierMatched ? 60 : 0) +
    (genericMatched ? 15 : 0) +
    (brandMatched ? 10 : 0) +
    (strengthMatched ? 10 : 0) +
    (formMatched ? 5 : 0);

  return {
    record,
    genericCode: code,
    evidence,
    conflicts,
    unknowns,
    identifierMatched,
    nameMatched,
    score,
  };
}

export function matchCatalogItem(
  item: CatalogIdentity,
  records: readonly TtacRecord[],
  sourceComplete: boolean,
): MatchingResult {
  const existingGenericCode = safeGenericCode(
    item.genericCode,
  );

  const candidates = records
    .map(record => evaluateCandidate(item, record))
    .sort((a, b) => b.score - a.score);

  const result: MatchingResult = {
    arsenDrugId: item.arsenDrugId,
    status: 'NO_MATCH',
    action: 'NONE',
    existingGenericCode,
    proposedGenericCode: null,
    candidates,
    reasons: [],
    requiresApproval: true,
  };

  if (!sourceComplete) {
    result.status = 'INCOMPLETE';
    result.reasons.push('REFERENCE_SEARCH_INCOMPLETE');
    return result;
  }

  const identifierCandidates = candidates.filter(
    c => c.identifierMatched,
  );

  const identifierCodes = new Set(
    identifierCandidates.map(c => c.genericCode),
  );

  if (identifierCodes.size > 1) {
    result.status = 'CONFLICT';
    result.reasons.push('IDENTIFIER_GENERIC_CODE_CONFLICT');
    return result;
  }

  if (
    identifierCandidates.some(
      c => c.conflicts.length > 0,
    )
  ) {
    result.status = 'CONFLICT';
    result.reasons.push('IDENTIFIER_METADATA_CONFLICT');
    return result;
  }

  const pool = identifierCandidates.length > 0
    ? identifierCandidates
    : candidates;

  const compatible = pool.filter(
    c =>
      c.genericCode !== null &&
      c.conflicts.length === 0 &&
      (c.identifierMatched || c.nameMatched),
  );

  if (compatible.length === 0) {
    result.reasons.push('NO_COMPATIBLE_CANDIDATE');
    return result;
  }

  const codes = [
    ...new Set(compatible.map(c => c.genericCode!)),
  ];

  if (codes.length !== 1) {
    result.status = 'REVIEW_REQUIRED';
    result.reasons.push('MULTIPLE_POSSIBLE_GENERIC_CODES');
    return result;
  }

  const best = compatible[0];

  const fullySupported =
    best.identifierMatched &&
    best.nameMatched &&
    best.evidence.includes('STRENGTH_MATCH') &&
    best.evidence.includes('DOSAGE_FORM_MATCH') &&
    !best.unknowns.some(
      x => [
        'VOLUME_UNKNOWN',
        'RELEASE_TYPE_UNKNOWN',
        'BRAND_NOT_CONFIRMED',
      ].includes(x),
    );

  result.status = fullySupported
    ? 'MATCHED'
    : 'REVIEW_REQUIRED';

  result.proposedGenericCode = codes[0];

  const action: GenericCodeAction =
    existingGenericCode === null
      ? 'FILL_MISSING'
      : existingGenericCode === codes[0]
        ? 'CONFIRM_EXISTING'
        : 'CORRECT_EXISTING';

  result.action = action;

  result.reasons.push(
    fullySupported
      ? 'IDENTIFIER_AND_METADATA_SUPPORTED'
      : 'MANUAL_APPROVAL_REQUIRED',
  );

  return result;
}