import { matchCatalogItem } from './matching.engine';

import {
  CatalogIdentity,
} from './matching.types';

import {
  normalizeMeasure,
  normalizeText,
  safeGenericCode,
} from './matching.normalizer';

import {
  TtacRecord,
} from '../ttac/ttac.types';

const local: CatalogIdentity = {
  arsenDrugId: '1001',
  genericCode: '00000',
  genericName: 'SERTRALINE (AS HYDROCHLORIDE)',
  brandName: 'ASENTRA',
  strength: '100 mg',
  dosageForm: 'tablet',
  releaseType: 'IR',
  barcodes: ['6260574300515'],
};

const reference: TtacRecord = {
  GenericCode: '1897',
  DrugGenericName: 'SERTRALINE (AS HYDROCHLORIDE)',
  BrandName: 'ASENTRA   TABLET ORAL 100 mg',
  GTIN: '06260574300515',
  Irc: '0196372372406256',
};

describe('Catalog normalization', () => {
  it('pads a valid generic code', () => {
    expect(safeGenericCode('1897')).toBe('01897');
  });

  it('recognizes a missing generic code', () => {
    expect(safeGenericCode('00000')).toBeNull();
  });

  it('normalizes Persian and Arabic characters', () => {
    expect(normalizeText('\u0643\u064a\u0627\u0646'))
      .toBe('\u06a9\u06cc\u0627\u0646');
  });

  it('normalizes trademark and whitespace', () => {
    expect(normalizeText(' ASENTRA\u00ae  '))
      .toBe('asentra');
  });

  it('normalizes micrograms and grams', () => {
    expect(normalizeMeasure('800 mcg')).toBe('0.8mg');
    expect(normalizeMeasure('0.2 g')).toBe('200mg');
  });
});

describe('Smart catalog matching', () => {
  it('proposes a missing code from supported GTIN match', () => {
    const result = matchCatalogItem(
      local, [reference], true,
    );

    expect(result.status).toBe('MATCHED');
    expect(result.action).toBe('FILL_MISSING');
    expect(result.proposedGenericCode).toBe('01897');
    expect(result.requiresApproval).toBe(true);
  });

  it('confirms an existing correct code', () => {
    const result = matchCatalogItem(
      { ...local, genericCode: '01897' },
      [reference], true,
    );

    expect(result.action).toBe('CONFIRM_EXISTING');
  });

  it('proposes correction of a wrong generic code', () => {
    const result = matchCatalogItem(
      { ...local, genericCode: '01896' },
      [reference], true,
    );

    expect(result.action).toBe('CORRECT_EXISTING');
    expect(result.proposedGenericCode).toBe('01897');
  });

  it('rejects a conflicting strength on the same GTIN', () => {
    const result = matchCatalogItem(
      { ...local, strength: '50 mg' },
      [reference], true,
    );

    expect(result.status).toBe('CONFLICT');
    expect(result.proposedGenericCode).toBeNull();
  });

  it('rejects conflicting dosage forms', () => {
    const result = matchCatalogItem(
      { ...local, dosageForm: 'capsule' },
      [reference], true,
    );

    expect(result.status).toBe('CONFLICT');
  });

  it('rejects multiple generic codes on the same GTIN', () => {
    const result = matchCatalogItem(
      local,
      [
        reference,
        { ...reference, GenericCode: '1896' },
      ],
      true,
    );

    expect(result.status).toBe('CONFLICT');
  });

  it('keeps different IRCs with the same generic code', () => {
    const result = matchCatalogItem(
      local,
      [
        reference,
        { ...reference, Irc: '9840562444050857' },
      ],
      true,
    );

    expect(result.status).toBe('MATCHED');
    expect(result.candidates).toHaveLength(2);
  });

  it('requires review when matching by name alone', () => {
    const result = matchCatalogItem(
      { ...local, barcodes: [] },
      [reference], true,
    );

    expect(result.status).toBe('REVIEW_REQUIRED');
    expect(result.proposedGenericCode).toBe('01897');
  });

  it('does not propose codes from incomplete searches', () => {
    const result = matchCatalogItem(
      local, [reference], false,
    );

    expect(result.status).toBe('INCOMPLETE');
    expect(result.action).toBe('NONE');
    expect(result.proposedGenericCode).toBeNull();
  });

  it('distinguishes a completed empty search', () => {
    const result = matchCatalogItem(local, [], true);

    expect(result.status).toBe('NO_MATCH');
  });

  it('does not match unrelated products', () => {
    const result = matchCatalogItem(
      {
        arsenDrugId: '2001',
        genericCode: '00000',
        brandName: 'ANGIOCATH TAPE',
      },
      [reference], true,
    );

    expect(result.status).toBe('NO_MATCH');
    expect(result.proposedGenericCode).toBeNull();
  });

  it('distinguishes single ingredients from combinations', () => {
    const result = matchCatalogItem(
      {
        arsenDrugId: '3001',
        genericName: 'LINAGLIPTIN',
        strength: '5 mg',
        dosageForm: 'tablet',
      },
      [{
        GenericCode: '52240',
        DrugGenericName: 'EMPAGLIFLOZIN / LINAGLIPTIN',
        BrandName: 'COMBINATION   TABLET ORAL 25 mg/5 mg',
      }],
      true,
    );

    expect(result.status).toBe('NO_MATCH');
  });

  it('rejects incompatible volumes', () => {
    const result = matchCatalogItem(
      {
        arsenDrugId: '4001',
        brandName: 'XILOIAL',
        volume: '0.5 ml',
        dosageForm: 'eye drops',
      },
      [{
        GenericCode: '51906',
        BrandName:
          'XILOIAL   SOLUTION, DROPS OPHTHALMIC 0.2 %/0.2 % 10 mL',
      }],
      true,
    );

    expect(result.status).toBe('NO_MATCH');
  });

  it('rejects incompatible release types', () => {
    const result = matchCatalogItem(
      { ...local, releaseType: 'XR' },
      [reference], true,
    );

    expect(result.status).toBe('CONFLICT');
  });

  it('requires review if strength is unknown', () => {
    const result = matchCatalogItem(
      { ...local, strength: null },
      [reference], true,
    );

    expect(result.status).toBe('REVIEW_REQUIRED');
  });

  it('matches exact IRC without GTIN', () => {
    const result = matchCatalogItem(
      {
        ...local,
        barcodes: [],
        ircs: ['0196372372406256'],
      },
      [reference], true,
    );

    expect(result.status).toBe('MATCHED');
    expect(result.candidates[0].evidence)
      .toContain('IRC_MATCH');
  });
});