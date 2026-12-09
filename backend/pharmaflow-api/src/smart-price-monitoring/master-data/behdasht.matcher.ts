import { MasterSnapshot, ReferenceSnapshot, compareMasterData } from './master-data.discrepancy';
import { normalizeMasterUnit, normalizeMasterShape, explicitRelease } from './master-data.normalizer';
import { shapeDictionary } from './shape-dictionary';
export interface BehdashtRow { ReferenceID: string; BrandCode?: string; NationalCode?: string; GenericName?: string; BrandName?: string; Unit?: string; ShapeName?: string }
export interface LocalRow { ArsenDrugID: string; BrandCode?: string; NationalCode?: string; GenericName?: string; BrandName?: string; PersianBrandName?: string; Unit?: string; ShapeID?: string }
function clean(v: unknown): string { return String(v??'').normalize('NFKC').replace(/[®™]/g,'').replace(/[\u064a\u0649]/g,'\u06cc').replace(/\u0643/g,'\u06a9').toLowerCase().trim().replace(/\s+/g,' '); }
function code(v: unknown): string { const s=String(v??'').trim(); return /^\d{1,5}$/.test(s)&&!/^0+$/.test(s)?s.padStart(5,'0'):''; }
function unitKey(v: unknown): string { const x=normalizeMasterUnit(v); return ['unknown','missing'].includes(x.kind)?'':JSON.stringify([x.kind,x.measures.map(m=>[Number(m.amount),m.unit]),x.concentration?.denominator??null]); }
function shapeId(v: unknown): string | null { const s=clean(v); if(!s)return null; const ids=shapeDictionary.filter(x=>clean(x.Name)===s && normalizeMasterShape(x.ID).usable).map(x=>x.ID); return ids.length===1?ids[0]:null; }
export class BehdashtIndex {
  private readonly byCode=new Map<string,BehdashtRow[]>();
  private readonly byBrand=new Map<string,BehdashtRow[]>();
  constructor(rows: readonly BehdashtRow[]) { for(const row of rows){const r={...row}; for(const [map,key] of [[this.byCode,code(r.BrandCode)],[this.byBrand,clean(r.BrandName)]] as const){if(!key)continue; const list=map.get(key)??[];list.push(r);map.set(key,list);} } }
  match(local: LocalRow) {
    const bc=code(local.BrandCode), bn=clean(local.BrandName), gn=clean(local.GenericName), uk=unitKey(local.Unit);
    const pool=new Set<BehdashtRow>([...(this.byCode.get(bc)??[]),...(this.byBrand.get(bn)??[])]);
    const candidates=[...pool].map(r=>{
      const evidence:string[]=[], conflicts:string[]=[], unknowns:string[]=[];
      if(bc&&bc===code(r.BrandCode))evidence.push('BRAND_CODE_MATCH');
      for(const [label,a,b] of [['BRAND',bn,clean(r.BrandName)],['GENERIC',gn,clean(r.GenericName)],['UNIT',uk,unitKey(r.Unit)]] as const){if(!a||!b)unknowns.push(label+'_UNKNOWN');else if(a===b)evidence.push(label+'_MATCH');else conflicts.push(label+'_DIFFERENT');}
      const lr=explicitRelease(local.BrandName), rr=explicitRelease(r.BrandName);
      if(lr.join('|')!==rr.join('|')) conflicts.push('RELEASE_UNRESOLVED');
      const sid=shapeId(r.ShapeName); if(sid&&local.ShapeID&&sid!==local.ShapeID)conflicts.push('SHAPE_DIFFERENT');
      const localCode=code(local.NationalCode), refCode=code(r.NationalCode);
      const genericCodeDiffers=!!localCode&&!!refCode&&localCode!==refCode;
      const fields:MasterSnapshot={genericCode:refCode||null,genericName:r.GenericName,brandName:r.BrandName,unit:r.Unit,shapeId:sid};
      const snapshot:ReferenceSnapshot={source:'BEHDASHT',referenceId:r.ReferenceID,complete:true,identity:'candidate',evidence,fields};
      return {row:r,evidence,conflicts,unknowns,genericCodeDiffers,snapshot};
    });
    const strong=candidates.filter(c=>['BRAND_CODE_MATCH','BRAND_MATCH','GENERIC_MATCH','UNIT_MATCH'].every(e=>c.evidence.includes(e))&&!c.conflicts.length);
    const status=!candidates.length?'NO_CANDIDATE':strong.length===1&&candidates.length===1?'CORROBORATED_CANDIDATE':candidates.length>1?'AMBIGUOUS':'REVIEW_REQUIRED';
    const snapshot:MasterSnapshot={genericCode:local.NationalCode,genericName:local.GenericName,brandName:local.BrandName,persianBrandName:local.PersianBrandName,unit:local.Unit,shapeId:local.ShapeID};
    return {arsenDrugId:local.ArsenDrugID,status,candidates,discrepancies:compareMasterData(snapshot,strong.length===1&&candidates.length===1?[strong[0].snapshot]:[]),requiresApproval:true as const,bulkEligible:false as const};
  }
}