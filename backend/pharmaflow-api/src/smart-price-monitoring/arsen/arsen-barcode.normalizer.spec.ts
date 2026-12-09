import {
  normalizeArsenGtin,
} from './arsen-barcode.normalizer';

describe('Arsen-specific barcode normalization', () => {
  it('preserves a standard fourteen digit GTIN', () => {
    expect(normalizeArsenGtin('06260574300515'))
      .toBe('06260574300515');
  });

  it('normalizes an ordinary thirteen digit GTIN', () => {
    expect(normalizeArsenGtin('6260574300515'))
      .toBe('06260574300515');
  });

  it('normalizes fifteen digit padded Arsen barcode', () => {
    expect(normalizeArsenGtin('006260574300515'))
      .toBe('06260574300515');
  });

  it('normalizes eighteen digit padded Arsen barcode', () => {
    expect(normalizeArsenGtin('000006260574301680'))
      .toBe('06260574301680');
  });

  it('normalizes the real Xiloial barcode', () => {
    expect(normalizeArsenGtin('000008032668870697'))
      .toBe('08032668870697');
  });

  it('rejects an invalid checksum after removing padding', () => {
    expect(normalizeArsenGtin('000006260574301681'))
      .toBeNull();
  });

  it('does not truncate significant digits', () => {
    expect(normalizeArsenGtin('123456789012345678'))
      .toBeNull();
  });

  it('rejects all-zero identifiers', () => {
    expect(normalizeArsenGtin('000000000000000000'))
      .toBeNull();
  });

  it('rejects internal short barcodes', () => {
    expect(normalizeArsenGtin('0000012345'))
      .toBeNull();
  });

  it('rejects mixed letters and digits', () => {
    expect(normalizeArsenGtin('ABC06260574300515'))
      .toBeNull();
  });

  it('rejects empty values', () => {
    expect(normalizeArsenGtin(null)).toBeNull();
  });
});