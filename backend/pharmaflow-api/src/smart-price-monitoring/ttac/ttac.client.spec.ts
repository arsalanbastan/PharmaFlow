import {
  TtacClient,
  normalizeGenericCode,
  normalizeGtin,
} from './ttac.client';

import { TtacRecord } from './ttac.types';

const row = (
  irc: string,
  gtin = '06260517300190',
  code = '1788',
): TtacRecord => ({
  GenericCode: code,
  Irc: irc,
  GTIN: gtin,
  BrandName: 'PLAVIX TABLET ORAL 75 mg',
  ConsumerPrice: '17080000',
  PackageCount: 28,
});

const page = (total: number, rows: TtacRecord[]) => ({
  IsSuccess: true,
  RecordsTotal: total,
  RecordsFiltered: rows.length,
  Data: { $values: rows },
});

describe('TTAC normalization', () => {
  it('normalizes Arsen generic codes', () => {
    expect(normalizeGenericCode('01897')).toBe('1897');
    expect(normalizeGenericCode('51883')).toBe('51883');
  });

  it('rejects zero generic code', () => {
    expect(() => normalizeGenericCode('00000')).toThrow();
  });

  it('pads valid GTIN to fourteen digits', () => {
    expect(normalizeGtin('6260517300190'))
      .toBe('06260517300190');
  });

  it('rejects invalid GTIN check digits', () => {
    expect(() => normalizeGtin('6260517300191')).toThrow();
  });

  it('rejects internal short barcode', () => {
    expect(() => normalizeGtin('12345')).toThrow();
  });
});

describe('TTAC client', () => {
  it('uses the dedicated generic search endpoint', async () => {
    const transport = jest.fn().mockResolvedValue(
      page(1, [row('1111111111111111', undefined, '1897')]),
    );

    const client = new TtacClient(
      { minIntervalMs: 0 },
      transport,
    );

    const result = await client.searchGeneric('01897');

    expect(transport).toHaveBeenCalledWith(
      '/api/Search/Generic?genericCode=1897&pageNumber=1',
    );

    expect(result.complete).toBe(true);
    expect(result.records).toHaveLength(1);
  });

  it('uses fourteen-digit GTIN and exact identifier matching', async () => {
    const transport = jest.fn().mockResolvedValue(
      page(2, [
        row('1111111111111111'),
        row('2222222222222222', '08032668870437'),
      ]),
    );

    const client = new TtacClient(
      { minIntervalMs: 0 },
      transport,
    );

    const result = await client.searchGtin('6260517300190');

    expect(transport).toHaveBeenCalledWith(
      '/api/Search/Name?name=06260517300190&pageNumber=1',
    );

    expect(result.records).toHaveLength(1);
    expect(result.records[0].Irc).toBe('1111111111111111');
  });

  it('keeps multiple IRC records for the same GTIN', async () => {
    const client = new TtacClient(
      { minIntervalMs: 0 },
      async () => page(2, [
        row('1111111111111111'),
        row('2222222222222222'),
      ]),
    );

    const result = await client.searchGtin('06260517300190');

    expect(result.records).toHaveLength(2);
    expect(result.complete).toBe(true);
  });

  it('performs exact IRC lookup', async () => {
    const transport = jest.fn().mockResolvedValue(
      page(2, [
        row('1111111111111111'),
        row('2222222222222222'),
      ]),
    );

    const client = new TtacClient(
      { minIntervalMs: 0 },
      transport,
    );

    const result = await client.searchIrc('1111111111111111');

    expect(result.records).toHaveLength(1);

    expect(transport).toHaveBeenCalledWith(
      '/api/Search/Name?name=1111111111111111&pageNumber=1',
    );
  });

  it('fetches multiple pages', async () => {
    const transport = jest.fn()
      .mockResolvedValueOnce(page(2, [row('1111111111111111')]))
      .mockResolvedValueOnce(page(2, [row('2222222222222222')]));

    const client = new TtacClient(
      { minIntervalMs: 0 },
      transport,
    );

    const result = await client.searchName('PLAVIX');

    expect(result.pagesFetched).toBe(2);
    expect(result.records).toHaveLength(2);
    expect(result.complete).toBe(true);
  });

  it('deduplicates repeated records and flags incomplete confidence', async () => {
    const duplicate = row('1111111111111111');

    const transport = jest.fn()
      .mockResolvedValueOnce(page(2, [duplicate]))
      .mockResolvedValueOnce(page(2, [duplicate]));

    const client = new TtacClient(
      { minIntervalMs: 0 },
      transport,
    );

    const result = await client.searchName('PLAVIX');

    expect(result.records).toHaveLength(1);
    expect(result.duplicateCount).toBe(1);
    expect(result.complete).toBe(false);
    expect(result.warnings).toContain('DUPLICATE_RECORDS');
  });

  it('preserves conflicting prices for later review', async () => {
    const first = row('1111111111111111');
    const second = { ...first, ConsumerPrice: '20000000' };

    const client = new TtacClient(
      { minIntervalMs: 0 },
      async () => page(2, [first, second]),
    );

    const result = await client.searchName('PLAVIX');

    expect(result.records).toHaveLength(2);
  });

  it('flags changing totals between pages', async () => {
    const transport = jest.fn()
      .mockResolvedValueOnce(page(2, [row('1111111111111111')]))
      .mockResolvedValueOnce(page(3, [row('2222222222222222')]));

    const client = new TtacClient(
      { minIntervalMs: 0 },
      transport,
    );

    const result = await client.searchName('PLAVIX');

    expect(result.complete).toBe(false);
    expect(result.warnings).toContain('REPORTED_TOTAL_CHANGED');
  });

  it('flags an incomplete page-limited search', async () => {
    const client = new TtacClient(
      { minIntervalMs: 0, maxPages: 1 },
      async () => page(100, [row('1111111111111111')]),
    );

    const result = await client.searchName('PLAVIX');

    expect(result.complete).toBe(false);
    expect(result.warnings).toContain('INCOMPLETE_PAGINATION');
  });

  it('distinguishes a successful empty response', async () => {
    const client = new TtacClient(
      { minIntervalMs: 0 },
      async () => page(0, []),
    );

    const result = await client.searchName('UNKNOWN');

    expect(result.complete).toBe(true);
    expect(result.records).toHaveLength(0);
  });

  it('does not convert network failure into no results', async () => {
    const client = new TtacClient(
      { minIntervalMs: 0 },
      async () => {
        throw new Error('ENOTFOUND');
      },
    );

    await expect(client.searchName('PLAVIX'))
      .rejects.toThrow('ENOTFOUND');
  });

  it('rejects malformed API responses', async () => {
    const client = new TtacClient(
      { minIntervalMs: 0 },
      async () => ({ IsSuccess: false }),
    );

    await expect(client.searchName('PLAVIX'))
      .rejects.toThrow('INVALID_TTAC_RESPONSE');
  });
});