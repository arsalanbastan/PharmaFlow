import {
  adaptArsenCatalog,
  ArsenCatalogRow,
} from './arsen-catalog.adapter';

const base: ArsenCatalogRow = {
  ArsenDrugID: '133',
  NationalCode: '01897',
  GenericName: 'SERTRALINE',
  BrandName: 'ASENTRA TABLET 100 MG',
  Unit: '100MG',
  AllBarcodes: '6260574300515|06260574300515',
  SalesPriceRial: '505000',
  PacketQuantity: '1',
  PacketQuantity1: '28',
  PurchaseInvoiceCount: '22',
  IsDrugs: 'True',
};

describe('Arsen catalog adapter', () => {
  it('preserves the exact Arsen identifier', () => {
    const r = adaptArsenCatalog(base);
    expect(r.identity.arsenDrugId).toBe('133');
  });

  it('preserves large IDs supplied as strings', () => {
    const r = adaptArsenCatalog({
      ...base,
      ArsenDrugID: '9007199254740993',
    });

    expect(r.identity.arsenDrugId)
      .toBe('9007199254740993');
  });

  it('rejects unsafe numeric IDs', () => {
    expect(() => adaptArsenCatalog({
      ...base,
      ArsenDrugID: Number.MAX_SAFE_INTEGER + 1,
    })).toThrow('UNSAFE_ARSEN_DRUG_ID');
  });

  it('normalizes a valid generic code', () => {
    expect(adaptArsenCatalog(base).identity.genericCode)
      .toBe('01897');
  });

  it('handles zero generic codes without inventing a code', () => {
    const r = adaptArsenCatalog({
      ...base,
      NationalCode: '00000',
    });

    expect(r.identity.genericCode).toBeNull();
  });

  it('normalizes and deduplicates barcodes', () => {
    expect(adaptArsenCatalog(base).identity.barcodes)
      .toEqual(['06260574300515']);
  });

  it('keeps a raw internal barcode without trusting it as GTIN', () => {
    const r = adaptArsenCatalog({
      ...base,
      BarCode: '12345',
      AllBarcodes: '',
    });

    expect(r.identity.barcodes).toEqual([]);
    expect(r.rejectedBarcodes).toContain('12345');
  });

  it('treats a sixteen digit value only as a lookup candidate', () => {
    const r = adaptArsenCatalog({
      ...base,
      AllBarcodes: '0196372372406256',
    });

    expect(r.identity.ircs).toEqual([]);
    expect(r.lookupIdentifiers)
      .toContain('0196372372406256');
  });

  it('extracts strength and dosage form', () => {
    const r = adaptArsenCatalog(base);

    expect(r.identity.strength).toBe('100mg');
    expect(r.identity.dosageForm).toBe('tablet');
  });

  it('normalizes equivalent strengths', () => {
    const r = adaptArsenCatalog({
      ...base,
      Unit: '0.1 g',
    });

    expect(r.identity.strength).toBe('100mg');
  });

  it('flags conflicting source strengths', () => {
    const r = adaptArsenCatalog({
      ...base,
      Unit: '50mg',
    });

    expect(r.identity.strength).toBeNull();
    expect(r.identityConflict).toBe(true);
    expect(r.warnings).toContain('STRENGTH_SOURCE_CONFLICT');
  });

  it('does not infer a unit from a bare number', () => {
    const r = adaptArsenCatalog({
      ...base,
      Unit: '5',
      BrandName: 'LINAGLIPTIN TABLET',
    });

    expect(r.identity.strength).toBeNull();
  });

  it('preserves complex strengths for manual analysis', () => {
    const r = adaptArsenCatalog({
      ...base,
      Unit: '10mg/5mg/1000mg',
      BrandName: 'COMBINATION TABLET XR',
    });

    expect(r.identity.strength).toBeNull();
    expect(r.warnings)
      .toContain('COMPLEX_STRENGTH_REQUIRES_REVIEW');
  });

  it('does not infer immediate release when unspecified', () => {
    const r = adaptArsenCatalog(base);
    expect(r.identity.releaseType).toBeNull();
  });

  it('recognizes explicit extended release', () => {
    const r = adaptArsenCatalog({
      ...base,
      BrandName: 'TEST TABLET XR 100MG',
    });

    expect(r.identity.releaseType)
      .toBe('modified-release');
  });

  it('extracts explicit container volume', () => {
    const r = adaptArsenCatalog({
      ...base,
      BrandName: 'XILOIAL EYE DROPS',
      Unit: '0.5ML',
    });

    expect(r.identity.volume).toBe('0.5ml');
    expect(r.identity.dosageForm).toBe('eye-drops');
  });

  it('does not treat concentration denominator as volume', () => {
    const r = adaptArsenCatalog({
      ...base,
      BrandName: 'TEST INJECTION',
      Unit: '5MG/1ML',
    });

    expect(r.identity.volume).toBeNull();
  });

  it('does not assume meaning of numeric Shape', () => {
    const r = adaptArsenCatalog({
      ArsenDrugID: '1',
      Shape: 12,
    });

    expect(r.identity.dosageForm).toBeNull();
  });

  it('preserves both package quantities separately', () => {
    const r = adaptArsenCatalog(base);

    expect(r.packetQuantity).toBe(1);
    expect(r.packetQuantity1).toBe(28);
  });

  it('preserves current price in rial', () => {
    expect(adaptArsenCatalog(base).salesPriceRial)
      .toBe('505000');
  });

  it('rejects zero or negative prices', () => {
    expect(adaptArsenCatalog({
      ...base,
      SalesPriceRial: '-1',
    }).salesPriceRial).toBeNull();
  });

  it('confirms purchase history independently of category', () => {
    const r = adaptArsenCatalog({
      ...base,
      IsDrugs: 'False',
    });

    expect(r.hasPurchaseHistory).toBe(true);
    expect(r.reportedDrugCategory).toBe(false);
  });

  it('does not invent missing purchase history', () => {
    const r = adaptArsenCatalog({
      ...base,
      PurchaseInvoiceCount: '',
    });

    expect(r.hasPurchaseHistory).toBe(false);
  });

  it('does not modify the original source record', () => {
    const before = JSON.stringify(base);

    adaptArsenCatalog(base);

    expect(JSON.stringify(base)).toBe(before);
  });
});

describe('Real Arsen padded barcode integration', () => {
  it('normalizes both real Asentra barcodes', () => {
    const r = adaptArsenCatalog({
      ArsenDrugID: '133',
      NationalCode: '01897',
      AllBarcodes:
        '000006260574301680|006260574300515',
    });

    expect(r.identity.barcodes).toEqual([
      '06260574301680',
      '06260574300515',
    ]);

    expect(r.rejectedBarcodes).toHaveLength(0);

    expect(r.warnings)
      .not.toContain('NO_VALID_FORMAT_IDENTIFIER');
  });

  it('deduplicates different padding formats', () => {
    const r = adaptArsenCatalog({
      ArsenDrugID: '133',
      AllBarcodes:
        '6260574300515|06260574300515|006260574300515',
    });

    expect(r.identity.barcodes)
      .toEqual(['06260574300515']);
  });
});
