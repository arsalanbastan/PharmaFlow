import { normalizeTtacProduct } from './ttac-product.normalizer';
type Product = ReturnType<typeof normalizeTtacProduct>;
export type LocalIdentity = { ArsenDrugID:string; BrandName?:string; GenericName?:string; NationalCode?:string; ShapeName?:string; Unit?:string; GTIN?:string };
const norm=(s:unknown)=>typeof s==='string'?s.normalize('NFKC').replace(/[®™]/g,'').replace(/[يى]/g,'ی').replace(/ك/g,'ک').trim().replace(/\s+/g,' ').toUpperCase():'';
const code=(s:unknown)=>typeof s==='string'&&/^\d{1,5}$/.test(s.trim())&&Number(s)>0?s.trim().padStart(5,'0'):'';
const shapes:Record<string,string>={TABLET:'TABLET',CAPSULE:'CAPSULE',SYRUP:'SYRUP',ELIXIR:'ELIXIR',SUSPENSION:'SUSPENSION',CREAM:'CREAM',OINTMENT:'OINTMENT',GEL:'GEL',SPRAY:'SPRAY'};
function gtins(s:unknown){return new Set(typeof s==='string'?s.split(/[|,;\s]+/).filter(x=>/^\d{14}$/.test(x)&&!/^0+$/.test(x)&&[...x].reduce((a,d,i)=>a+Number(d)*(i%2===0?3:1),0)%10===0):[]);}
export function verifyIdentity(local:LocalIdentity,p:Product,coverageComplete:boolean){
 const evidence:string[]=[], conflicts:string[]=[], gaps:string[]=[];
 const exactGtin=!!p.gtin&&gtins(local.GTIN).has(p.gtin);
 if(exactGtin)evidence.push('GTIN_EXACT');else gaps.push('NO_EXACT_GTIN');
 const compare=(key:string,a:string,b:string)=>{if(!a||!b)gaps.push(key+'_UNKNOWN');else if(a===b)evidence.push(key+'_EXACT');else conflicts.push(key+'_DIFFERENT');};
 compare('BRAND',norm(local.BrandName),norm(p.brand));
 compare('GENERIC_NAME',norm(local.GenericName),norm(p.genericName));
 compare('GENERIC_CODE',code(local.NationalCode),p.genericCode??'');
 compare('SHAPE',shapes[norm(local.ShapeName)]??'',norm(p.form));
 const u=norm(local.Unit).match(/^(\d+(?:\.\d+)?)\s*(MG|MCG|UG|G|ML|IU|%)$/);
 const m=p.strengthTokens;
 if(u&&m.length===1&&p.trailingTokens.length===0&&!p.warnings.includes('UNPARSED_MEASURE_TEXT')){
  const unit=u[2]==='UG'?'MCG':u[2];
  compare('UNIT',Number(u[1])+unit,Number(m[0].amount)+m[0].unit.toUpperCase());
 }else gaps.push('UNIT_CONTEXT_UNRESOLVED');
 // Local route, release and package equivalence are not independently established by this input.
 gaps.push('ROUTE_RELEASE_PACKAGE_NOT_VERIFIED');
 if(!coverageComplete)gaps.push('SEARCH_INCOMPLETE');
 if(p.validity!=='not_expired')gaps.push('LICENSE_NOT_CURRENT');
 if(p.temporaryIrc!==false)gaps.push('IRC_TEMPORARY_OR_UNKNOWN');
 if(!p.irc)gaps.push('IRC_UNKNOWN');
 const status=!exactGtin?'UNVERIFIED':conflicts.length?'CONFLICT':!coverageComplete?'INCOMPLETE':evidence.includes('BRAND_EXACT')&&evidence.includes('GENERIC_NAME_EXACT')?'CORROBORATED_CANDIDATE':'REVIEW_REQUIRED';
 return {arsenDrugId:local.ArsenDrugID,irc:p.irc,gtin:p.gtin,status,evidence,conflicts,gaps,identityConfirmed:false,priceEligible:false,correctionApproved:false};
}