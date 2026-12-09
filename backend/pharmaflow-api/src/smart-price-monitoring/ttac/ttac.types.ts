export interface TtacRecord {
  GenericCode: string;
  DrugGenericName?: string;
  PersianBrandName?: string;
  BrandName?: string;
  Irc?: string;
  GTIN?: string;
  ConsumerPrice?: string | number | null;
  PackageCount?: number | string | null;
  PackageConsumerPrice?: string | number | null;
  ExpirationDate?: string | null;
  ProducerCompanyName?: string;
  BrandOwnerCompanyName?: string;
  LicenseOwnerCompanyName?: string;
  ProducerCountryName?: string;
  IsTemporaryIRC?: boolean;
  UnitOfUsePackaging?: unknown;
  [key: string]: unknown;
}

export interface TtacPage {
  IsSuccess: boolean;
  RecordsTotal: number;
  RecordsFiltered?: number;
  Data: {
    $values: TtacRecord[];
  };
}

export type TtacSearchMode =
  | 'name'
  | 'generic'
  | 'gtin'
  | 'irc';

export interface TtacSearchResult {
  mode: TtacSearchMode;
  query: string;
  records: TtacRecord[];
  reportedTotal: number;
  fetchedCount: number;
  duplicateCount: number;
  pagesFetched: number;
  complete: boolean;
  warnings: string[];
}

export interface TtacClientOptions {
  minIntervalMs?: number;
  timeoutMs?: number;
  maxPages?: number;
  maxResponseBytes?: number;
  fallbackEnabled?: boolean;
  approvedFallbackIps?: readonly string[];
}

export type TtacTransport = (
  path: string,
) => Promise<unknown>;