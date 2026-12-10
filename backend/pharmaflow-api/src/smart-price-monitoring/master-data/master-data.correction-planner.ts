import { normalizeTtacProduct } from '../ttac/ttac-product.normalizer';
import { verifyIdentity, LocalIdentity } from '../ttac/ttac-identity.verifier';
type Product=ReturnType<typeof normalizeTtacProduct>;
type Local=LocalIdentity & {PersianBrandName?:string};
const clean=(v:unknown)=>typeof v==='string'?v.trim():'';
const norm=(v:unknown)=>clean(v).normalize('NFKC').replace(/[®™]/g,'').replace(/[يى]/g,'ی').replace(/ك/g,'ک').replace(/\s+/g,' ').toUpperCase();
const code=(v:unknown)=>/^\d{1,5}$/.test(clean(v))&&Number(v)>0?clean(v).padStart(5,'0'):'';
const fields=['genericCode','genericName','brandName','persianBrandName','shape','unit'] as const;
type Field=typeof fields[number];
export function planCorrections(local:Local,products:readonly Product[],coverage:boolean){
 const exact=products.map(p=>({p,id:verifyIdentity(local,p,coverage)})).filter(x=>x.id.evidence.includes('GTIN_EXACT'));
 const current:Record<Field,string>={genericCode:clean(local.NationalCode),genericName:clean(local.GenericName),brandName:clean(local.BrandName),persianBrandName:clean(local.PersianBrandName),shape:clean(local.ShapeName),unit:clean(local.Unit)};
 const observations=fields.flatMap(field=>{
  const rows=exact.flatMap(({p,id})=>{
   const value=field==='genericCode'?p.genericCode:field==='genericName'?p.genericName:field==='brandName'?p.brand:field==='persianBrandName'?p.persianBrandName:field==='shape'?p.form:p.details;
   if(!value)return [];
   return [{value,irc:p.irc,gtin:p.gtin,validity:p.validity,temporaryIrc:p.temporaryIrc,conflicts:id.conflicts,gaps:id.gaps}];
  });
  const unique=[...new Map(rows.map(r=>[JSON.stringify(r),r])).values()];
  if(!unique.length)return [];
  const key=field==='genericCode'?code:norm;
  const values=[...new Set(unique.map(r=>key(r.value)).filter(Boolean))];
  const old=key(current[field]);
  if(values.length===1&&old===values[0])return [];
  const status=values.length>1?'REFERENCE_CONFLICT':!old?'MISSING_OR_INVALID':field==='unit'||field==='shape'?'CONTEXT_REVIEW':'DIFFERENT';
  return [{field,current:current[field]||null,status,referenceValues:[...new Set(unique.map(r=>r.value))],evidence:unique,proposedValue:null,requiresApproval:true,bulkEligible:false}];
 });
 const blockers=[...new Set(exact.flatMap(x=>[...x.id.conflicts,...x.id.gaps]))];
 return {arsenDrugId:local.ArsenDrugID,coverage,exactRows:exact.length,observations,blockers,status:!exact.length?'NO_EXACT_REFERENCE':!coverage?'INCOMPLETE_REVIEW':blockers.includes('BRAND_DIFFERENT')||blockers.includes('GENERIC_NAME_DIFFERENT')?'IDENTITY_REVIEW':'FIELD_REVIEW',identityConfirmed:false,approvedCorrections:0,writeAllowed:false};
}