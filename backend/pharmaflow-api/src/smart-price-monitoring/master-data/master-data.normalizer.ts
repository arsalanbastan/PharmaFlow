import { shapeDictionary } from './shape-dictionary';

export type Measure = { amount: string; unit: string };
export type UnitKind = 'missing' | 'single' | 'concentration' | 'package-context' | 'dose-count-context' | 'multiple' | 'unknown';
export interface NormalizedUnit {
  raw: string;
  kind: UnitKind;
  measures: Measure[];
  concentration: { numerator: Measure; denominator: Measure | null } | null;
  packageMeasure: Measure | null;
  doseCount: Measure | null;
  warnings: string[];
}
function text(value: unknown): string {
  return String(value ?? '').normalize('NFKC').trim()
    .replace(/[\u06f0-\u06f9]/g, c => String(c.charCodeAt(0)-0x06f0))
    .replace(/[\u0660-\u0669]/g, c => String(c.charCodeAt(0)-0x0660))
    .replace(/\u066b/g,'.').replace(/\u066a/g,'%').toUpperCase();
}
function measure(value: string): Measure | null {
  const m = value.trim().match(/^(\d+(?:\.\d+)?)\s*(MCG|UG|ΜG|MG|GR|G|ML|L|IU|UNIT[S]?|DOSE[S]?|PUFF[S]?|%)$/u);
  if (!m || !Number.isFinite(Number(m[1])) || Number(m[1]) <= 0) return null;
  const aliases: Record<string,string> = {UG:'mcg','ΜG':'mcg',GR:'g',UNITS:'unit',DOSES:'dose',PUFFS:'puff'};
  return {amount:m[1],unit:aliases[m[2]] ?? m[2].toLowerCase()};
}
export function normalizeMasterUnit(value: unknown): NormalizedUnit {
  const raw = String(value ?? '');
  const s = text(value);
  const r: NormalizedUnit = {raw,kind:'unknown',measures:[],concentration:null,packageMeasure:null,doseCount:null,warnings:[]};
  if (!s) {r.kind='missing';r.warnings.push('UNIT_MISSING');return r;}
  const parts = s.split('/').map(x=>x.trim());
  // Support explicit percent followed by package size without slash.
  if (parts.length===1) {
    const percentPack=s.match(/^(\d+(?:\.\d+)?\s*%)\s+(\d+(?:\.\d+)?\s*(?:ML|GR|G))$/);
    if(percentPack) parts.splice(0,1,percentPack[1],percentPack[2]);
  }
  const parsed=parts.map(measure);
  r.measures=parsed.filter((x):x is Measure=>x!==null);
  if(parts.length===2 && parsed[0] && /^(ML|DOSE|PUFF)$/.test(parts[1])) {
    const den=measure('1'+parts[1])!;
    if(['mg','mcg','g','iu','unit'].includes(parsed[0].unit)) {
      r.kind='concentration';r.concentration={numerator:parsed[0],denominator:den};return r;
    }
  }
  if(parsed.some(x=>!x)) {r.warnings.push('UNIT_UNPARSED_OR_PARTIAL');return r;}
  if(parts.length===1) {
    r.kind='single';
    if(r.measures[0].unit==='%') r.concentration={numerator:r.measures[0],denominator:null};
    // A single mass can be drug strength or package weight.
    r.warnings.push('SINGLE_MEASURE_CONTEXT_REQUIRED');return r;
  }
  const [a,b]=r.measures;
  if(parts.length===2 && a.unit==='%' && ['ml','g'].includes(b.unit)) {
    r.kind='package-context';r.concentration={numerator:a,denominator:null};r.packageMeasure=b;
    r.warnings.push('PACKAGE_CONTEXT_REQUIRES_CONFIRMATION');return r;
  }
  if(parts.length===2 && ['mg','mcg','g','iu','unit'].includes(a.unit) && ['dose','puff'].includes(b.unit) && /^\d+$/.test(b.amount)) {
    r.kind='dose-count-context';r.doseCount=b;r.warnings.push('PER_DOSE_BASIS_UNCONFIRMED');return r;
  }
  if(parts.length===2 && ['mg','mcg','g','iu','unit'].includes(a.unit) && b.unit==='ml') {
    r.kind='concentration';r.concentration={numerator:a,denominator:b};
    r.warnings.push('CONCENTRATION_OR_TOTAL_CONTENT_REQUIRES_CONFIRMATION');return r;
  }
  r.kind='multiple';r.warnings.push('COMPONENT_OR_PACKAGE_RELATION_UNCONFIRMED');return r;
}
export function normalizeMasterShape(value: unknown) {
  const raw=String(value??'');const id=text(value);
  const entry=shapeDictionary.find(x=>x.ID===id);
  return {raw, id:entry?.ID??null, name:entry?.Name||null, synonym:entry?.ShapeSyn||null,
    usable:!!entry?.Name && entry.ID!=='106',
    warnings:!entry?['SHAPE_NOT_IN_DICTIONARY']:!entry.Name||entry.ID==='106'?['SHAPE_UNSPECIFIC']:[] as string[]};
}
export function explicitRelease(value: unknown): string[] {
  const s=text(value);const found=new Set<string>();
  for(const [pattern,kind] of [[/\bXR\b|\bER\b|EXTENDED RELEASE/,'extended-release'],[/\bSR\b|SUSTAINED RELEASE/,'sustained-release'],[/\bCR\b|CONTROLLED RELEASE/,'controlled-release'],[/\bEC\b|ENTERIC COATED/,'enteric-coated'],[/\bDR\b|DELAYED RELEASE/,'delayed-release'],[/\bIR\b|IMMEDIATE RELEASE/,'immediate-release']] as const) if(pattern.test(s)) found.add(kind);
  return [...found];
}
export function normalizeMasterData(row:{Shape?:unknown;ShapeID?:unknown;Unit?:unknown;BrandName?:unknown;PersianBrandName?:unknown}) {
  const shape=normalizeMasterShape(row.ShapeID??row.Shape);
  const unit=normalizeMasterUnit(row.Unit);
  const release=explicitRelease([row.BrandName,row.PersianBrandName].map(x=>String(x??'')).join(' '));
  return {shape,unit,release, warnings:[...shape.warnings,...unit.warnings,...(release.length>1?['MULTIPLE_RELEASE_DESCRIPTORS']:[])], verified:false as const};
}