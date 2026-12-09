import * as https from 'node:https';
import { promises as dns } from 'node:dns';
import {
  TtacClientOptions,
  TtacPage,
  TtacRecord,
  TtacSearchMode,
  TtacSearchResult,
  TtacTransport,
} from './ttac.types';

const HOST = 'nfi.ttac.ir';
const PARENT_HOST = 'ttac.ir';

export function normalizeDigits(value: string): string {
  return value
    .replace(/[\u06f0-\u06f9]/g, c =>
      String(c.charCodeAt(0) - 0x06f0),
    )
    .replace(/[\u0660-\u0669]/g, c =>
      String(c.charCodeAt(0) - 0x0660),
    );
}

export function normalizeGenericCode(value: string): string {
  const code = normalizeDigits(value).trim();

  if (!/^\d{1,5}$/.test(code) || /^0+$/.test(code)) {
    throw new Error('INVALID_GENERIC_CODE');
  }

  return code.replace(/^0+/, '');
}

export function normalizeGtin(value: string): string {
  const code = normalizeDigits(value).trim();

  if (!/^\d+$/.test(code) ||
      ![8, 12, 13, 14].includes(code.length) ||
      /^0+$/.test(code)) {
    throw new Error('INVALID_GTIN');
  }

  let sum = 0;

  for (let i = code.length - 2, j = 0; i >= 0; i--, j++) {
    sum += Number(code[i]) * (j % 2 === 0 ? 3 : 1);
  }

  if ((10 - sum % 10) % 10 !== Number(code.at(-1))) {
    throw new Error('INVALID_GTIN_CHECK_DIGIT');
  }

  return code.padStart(14, '0');
}

function normalizeIrc(value: string): string {
  const code = normalizeDigits(value).trim();

  if (!/^\d{16}$/.test(code) || /^0+$/.test(code)) {
    throw new Error('INVALID_IRC');
  }

  return code;
}

function parsePage(input: unknown): TtacPage {
  if (!input || typeof input !== 'object') {
    throw new Error('INVALID_TTAC_RESPONSE');
  }

  const page = input as TtacPage;

  if (
    page.IsSuccess !== true ||
    !Number.isSafeInteger(page.RecordsTotal) ||
    page.RecordsTotal < 0 ||
    !Array.isArray(page.Data?.$values)
  ) {
    throw new Error('INVALID_TTAC_RESPONSE');
  }

  for (const row of page.Data.$values) {
    if (
      !row ||
      typeof row !== 'object' ||
      typeof row.GenericCode !== 'string'
    ) {
      throw new Error('INVALID_TTAC_RECORD');
    }
  }

  return page;
}

function stableKey(record: TtacRecord): string {
  return JSON.stringify(
    Object.keys(record)
      .sort()
      .map(key => [key, record[key]]),
  );
}

export class TtacClient {
  private readonly options: Required<TtacClientOptions>;
  private readonly transport: TtacTransport;

  private queue: Promise<void> = Promise.resolve();
  private lastRequestAt = 0;

  constructor(
    options: TtacClientOptions = {},
    transport?: TtacTransport,
  ) {
    this.options = {
      minIntervalMs: 1000,
      timeoutMs: 20000,
      maxPages: 50,
      maxResponseBytes: 4 * 1024 * 1024,
      fallbackEnabled: true,
      approvedFallbackIps: ['10.19.62.202'],
      ...options,
    };

    if (
      !Number.isSafeInteger(this.options.maxPages) ||
      this.options.maxPages < 1 ||
      !Number.isSafeInteger(this.options.minIntervalMs) ||
      this.options.minIntervalMs < 0 ||
      !Number.isSafeInteger(this.options.timeoutMs) ||
      this.options.timeoutMs < 1 ||
      !Number.isSafeInteger(this.options.maxResponseBytes) ||
      this.options.maxResponseBytes < 1
    ) {
      throw new Error('INVALID_TTAC_OPTIONS');
    }

    this.transport =
      transport ?? (path => this.requestWithFallback(path));
  }

  searchName(value: string): Promise<TtacSearchResult> {
    return this.search('name', value);
  }

  searchGeneric(value: string): Promise<TtacSearchResult> {
    return this.search('generic', normalizeGenericCode(value));
  }

  searchGtin(value: string): Promise<TtacSearchResult> {
    return this.search('gtin', normalizeGtin(value));
  }

  searchIrc(value: string): Promise<TtacSearchResult> {
    return this.search('irc', normalizeIrc(value));
  }

  private async throttledRequest(path: string): Promise<unknown> {
    const previous = this.queue;

    let release!: () => void;

    this.queue = new Promise<void>(resolve => {
      release = resolve;
    });

    await previous;

    try {
      const delay = Math.max(
        0,
        this.options.minIntervalMs -
          (Date.now() - this.lastRequestAt),
      );

      if (delay > 0) {
        await new Promise<void>(
          resolve => setTimeout(resolve, delay),
        );
      }

      this.lastRequestAt = Date.now();

      return await this.transport(path);

    } finally {
      release();
    }
  }

  private async search(
    mode: TtacSearchMode,
    rawQuery: string,
  ): Promise<TtacSearchResult> {
    const query = rawQuery.trim();

    if (!query || query.length > 200) {
      throw new Error('INVALID_SEARCH_QUERY');
    }

    const records = new Map<string, TtacRecord>();
    const warnings = new Set<string>();

    let reportedTotal = 0;
    let fetchedCount = 0;
    let duplicateCount = 0;
    let pagesFetched = 0;
    let complete = false;

    for (
      let pageNumber = 1;
      pageNumber <= this.options.maxPages;
      pageNumber++
    ) {
      const endpoint = mode === 'generic' ? 'Generic' : 'Name';
      const parameter = mode === 'generic' ? 'genericCode' : 'name';

      const params = new URLSearchParams({
        [parameter]: query,
        pageNumber: String(pageNumber),
      });

      const path = `/api/Search/${endpoint}?${params}`;

      const page = parsePage(
        await this.throttledRequest(path),
      );

      pagesFetched++;

      if (pageNumber === 1) {
        reportedTotal = page.RecordsTotal;
      } else if (page.RecordsTotal !== reportedTotal) {
        warnings.add('REPORTED_TOTAL_CHANGED');
      }

      const rows = page.Data.$values;

      fetchedCount += rows.length;

      for (const row of rows) {
        const key = stableKey(row);

        if (records.has(key)) {
          duplicateCount++;
          warnings.add('DUPLICATE_RECORDS');
        } else {
          records.set(key, row);
        }
      }

      if (fetchedCount >= reportedTotal) {
        complete =
          fetchedCount === reportedTotal &&
          warnings.size === 0;
        break;
      }

      if (rows.length === 0) {
        warnings.add('UNEXPECTED_EMPTY_PAGE');
        break;
      }
    }

    if (fetchedCount < reportedTotal) {
      warnings.add('INCOMPLETE_PAGINATION');
    }

    if (fetchedCount > reportedTotal) {
      warnings.add('RECORD_COUNT_MISMATCH');
    }

    const matched = [...records.values()].filter(row => {
      if (mode === 'generic') {
        try {
          return normalizeGenericCode(row.GenericCode) === query;
        } catch {
          return false;
        }
      }

      if (mode === 'gtin') {
        try {
          return normalizeGtin(String(row.GTIN ?? '')) === query;
        } catch {
          return false;
        }
      }

      if (mode === 'irc') {
        return String(row.Irc ?? '').trim() === query;
      }

      return true;
    });

    if (matched.length !== records.size) {
      warnings.add('NON_EXACT_IDENTIFIER_RESULTS');

      if (mode === 'generic') {
        complete = false;
      }
    }

    return {
      mode,
      query,
      records: matched,
      reportedTotal,
      fetchedCount,
      duplicateCount,
      pagesFetched,
      complete,
      warnings: [...warnings],
    };
  }

  private async requestWithFallback(path: string): Promise<unknown> {
    try {
      return await this.requestJson(path);
    } catch (error) {
      const code = (error as NodeJS.ErrnoException).code;

      if (
        !this.options.fallbackEnabled ||
        !['ENOTFOUND', 'EAI_AGAIN'].includes(code ?? '')
      ) {
        throw error;
      }

      const addresses = await dns.resolve4(PARENT_HOST);

      const fallback = addresses.find(ip =>
        this.options.approvedFallbackIps.includes(ip),
      );

      if (!fallback) {
        throw new Error('FALLBACK_IP_REQUIRES_VERIFICATION');
      }

      return await this.requestJson(path, fallback);
    }
  }

  private requestJson(
    path: string,
    fallbackIp?: string,
  ): Promise<unknown> {
    return new Promise((resolve, reject) => {
      const req = https.request(
        {
          hostname: fallbackIp ?? HOST,
          port: 443,
          path,
          method: 'GET',
          servername: HOST,
          rejectUnauthorized: true,
          agent: false,
          headers: {
            Host: HOST,
            Accept: 'application/json',
          },
        },
        res => {
          const status = res.statusCode ?? 0;

          if (status !== 200) {
            res.destroy();
            reject(new Error(`HTTP_${status}`));
            return;
          }

          if (
            !String(res.headers['content-type'] ?? '')
              .toLowerCase()
              .includes('application/json')
          ) {
            res.destroy();
            reject(new Error('INVALID_CONTENT_TYPE'));
            return;
          }

          const chunks: Buffer[] = [];
          let size = 0;

          res.on('data', (chunk: Buffer) => {
            size += chunk.length;

            if (size > this.options.maxResponseBytes) {
              const error = new Error('RESPONSE_TOO_LARGE');
              reject(error);
              req.destroy(error);
              return;
            }

            chunks.push(chunk);
          });

          res.on('error', reject);

          res.on('aborted', () => {
            reject(new Error('RESPONSE_ABORTED'));
          });

          res.on('end', () => {
            try {
              resolve(
                JSON.parse(
                  Buffer.concat(chunks).toString('utf8'),
                ),
              );
            } catch {
              reject(new Error('INVALID_JSON'));
            }
          });
        },
      );

      const timer = setTimeout(() => {
        req.destroy(new Error('TTAC_REQUEST_TIMEOUT'));
      }, this.options.timeoutMs);

      req.on('close', () => clearTimeout(timer));
      req.on('error', reject);
      req.end();
    });
  }
}