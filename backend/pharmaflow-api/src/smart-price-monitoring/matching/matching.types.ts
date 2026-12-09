import { TtacRecord } from '../ttac/ttac.types';

export type MatchingStatus =
  | 'MATCHED'
  | 'REVIEW_REQUIRED'
  | 'CONFLICT'
  | 'NO_MATCH'
  | 'INCOMPLETE';

export type GenericCodeAction =
  | 'CONFIRM_EXISTING'
  | 'FILL_MISSING'
  | 'CORRECT_EXISTING'
  | 'NONE';

export interface CatalogIdentity {
  arsenDrugId: string;
  genericCode?: string | null;
  genericName?: string | null;
  brandName?: string | null;
  persianBrandName?: string | null;
  strength?: string | null;
  dosageForm?: string | null;
  volume?: string | null;
  releaseType?: string | null;
  barcodes?: readonly string[];
  ircs?: readonly string[];
}

export interface MatchCandidate {
  record: TtacRecord;
  genericCode: string | null;
  evidence: string[];
  conflicts: string[];
  unknowns: string[];
  identifierMatched: boolean;
  nameMatched: boolean;
  score: number;
}

export interface MatchingResult {
  arsenDrugId: string;
  status: MatchingStatus;
  action: GenericCodeAction;
  existingGenericCode: string | null;
  proposedGenericCode: string | null;
  candidates: MatchCandidate[];
  reasons: string[];
  requiresApproval: true;
}

export interface ReferenceIdentity {
  genericName: string;
  brandName: string;
  persianBrandName: string;
  strength: string;
  dosageForm: string;
  volume: string;
  releaseType: string;
}