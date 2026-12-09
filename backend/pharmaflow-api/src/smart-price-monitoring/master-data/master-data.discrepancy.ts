import { normalizeMasterShape, normalizeMasterUnit, explicitRelease } from './master-data.normalizer';

export interface MasterSnapshot {
  genericCode?: string | null;
  genericName?: string | null;
  brandName?: string | null;
  persianBrandName?: string | null;
  shapeId?: string | null;
  unit?: string | null;
  release?: string | null;
  packageCount?: string | null;
}
export interface ReferenceSnapshot {
  source: 'TTAC' | 'BEHDASHT' | 'MANUFACTURER';
  referenceId: string;
  complete: boolean;
  identity: 'confirmed' | 'candidate' | 'conflict';
  evidence: readonly string[];
  // Only populate fields supported by the source; never infer from a local field.
  fields: MasterSnapshot;
}
export interface Discrepancy {
  field: keyof MasterSnapshot;
  current: string | null;
  proposed: string | null;
  status: 'MISSING' | 'DIFFERENT' | 'FORMAT_ONLY' | 'REFERENCE_CONFLICT' | 'UNCONFIRMED';
  evidence: { source: string; referenceId: string; value: string; identityEvidence: readonly string[] }[];
  requiresApproval: true;
  bulkEligible: false;
}
const fields: (keyof MasterSnapshot)[] = ['genericCode','genericName','brandName','persianBrandName','shapeId','unit','release','packageCount'];
function clean(v: unknown): string | null { return String(v ?? '').trim() || null; }
function digits(s: string): string { return s.replace(/[\u06f0-\u06f9]/g,c=>String(c.charCodeAt(0)-0x06f0)).replace(/[\u0660-\u0669]/g,c=>String(c.charCodeAt(0)-0x0660)); }
function canonical(field: keyof MasterSnapshot, value: string | null): string | null {
  if (!value) return null;
  const s = digits(value);
  if (field === 'genericCode') return /^\d{1,5}$/.test(s) && !/^0+$/.test(s) ? s.padStart(5,'0') : null;
  if (field === 'shapeId') { const x=normalizeMasterShape(s); return x.usable ? x.id : null; }
  if (field === 'packageCount') return /^[1-9]\d*$/.test(s) ? s : null;
  if (field === 'unit') {
    const x=normalizeMasterUnit(s);
    if (x.kind==='unknown'||x.kind==='missing') return null;
    // Compare notation only, not clinical equivalence or inferred package size.
    return JSON.stringify([x.kind,x.measures.map(m=>[Number(m.amount),m.unit]),x.concentration?.denominator ? [Number(x.concentration.denominator.amount),x.concentration.denominator.unit]:null]);
  }
  if (field==='release') { const x=explicitRelease(s); return x.length===1 ? x[0] : s.toLowerCase(); }
  return s.normalize('NFKC').toLowerCase().replace(/[\u064a\u0649]/g,'\u06cc').replace(/\u0643/g,'\u06a9').replace(/[\u00ae\u2122]/g,'').replace(/\s+/g,' ').trim() || null;
}
export function compareMasterData(local: MasterSnapshot, references: readonly ReferenceSnapshot[]): Discrepancy[] {
  const output: Discrepancy[]=[];
  for(const field of fields){
    const current=clean(local[field]);
    const oldKey=canonical(field,current);
    const available=references.flatMap(r=>{
      const value=clean(r.fields[field]); const key=canonical(field,value);
      return value&&key ? [{r,value,key}] : [];
    });
    if(!available.length) continue;
    const evidence=available.map(({r,value})=>({source:r.source,referenceId:r.referenceId,value,identityEvidence:r.evidence}));
    const keys=new Set(available.map(x=>x.key));
    const trusted=available.filter(x=>x.r.complete&&x.r.identity==='confirmed'&&x.r.evidence.length>0&&x.r.source!=='BEHDASHT');
    let status: Discrepancy['status']; let proposed:string|null=null;
    if(keys.size>1) status='REFERENCE_CONFLICT';
    else if(available.some(x=>x.r.identity==='conflict')||!trusted.length) status='UNCONFIRMED';
    else {
      const best=trusted[0];
      if(current===best.value) continue;
      // An unparseable nonempty local field is not equivalent to a missing field.
      status=oldKey===best.key?'FORMAT_ONLY':(!current||(field==='genericCode'&&/^0+$/.test(digits(current))))?'MISSING':'DIFFERENT';
      proposed=best.value;
      if(field==='unit' && current && oldKey!==best.key) {
        // A difference in strength, ratio or package context is review-only.
        proposed=null;
      }
    }
    output.push({field,current,proposed,status,evidence,requiresApproval:true,bulkEligible:false});
  }
  return output;
}