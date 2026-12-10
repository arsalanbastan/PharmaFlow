import {normalizeTtacProduct as normalize} from './ttac-product.normalizer';
import {unitPriceRial,rankVerifiedPrices} from './ttac-price.resolver';
type Local={ArsenDrugID:string; BrandName?:string; GenericName?:string; NationalCode?:string; ShapeName?:string; Unit?:string; GTIN?:string; PacketQuantity?:string; PacketQuantity1?:string; SalesPriceRial?:string; IsDrugs?:string};
type Query={mode:string;query:string;complete:boolean;records:unknown[]};
export type PilotItem={item:Local;queries:Query[];skippedGtins:string[];error?:unknown};
const name=(x:unknown)=>typeof x==='string'?x.normalize('NFKC').replace(/[®™]/g,'').replace(/[يى]/g,'ی').replace(/ك/g,'ک').toUpperCase().trim().replace(/[\s-]+/g,' '):'';
// Explicit comparison aliases for the pilot only; not a general salt-equivalence rule.
const genericAliases:Record<string,string>={'SERTRALINE (AS HYDROCHLORIDE)':'SERTRALINE','CLOPIDOGREL (AS BISULFATE)':'CLOPIDOGREL','SILDENAFIL (AS CITRATE)':'SILDENAFIL'};
const generic=(x:unknown)=>genericAliases[name(x)]??name(x);
const code=(x:unknown)=>typeof x==='string'&&/^\d{1,5}$/.test(x.trim())&&Number(x)>0?x.trim().padStart(5,'0'):null;
const validGtin=(s:string)=>/^\d{14}$/.test(s)&&!/^0+$/.test(s)&&[...s].reduce((a,d,i)=>a+Number(d)*(i%2===0?3:1),0)%10===0;
// Only explicitly simple oral tablets/capsules qualify for this provisional policy.
// This is NOT a verified mapping of Arsen sale units. No write or approval is returned.
export function decideProduct(i:PilotItem,asOf:string){
 const l=i.item; const gtins=[...new Set((l.GTIN??'').split(/[|,;\s]+/).filter(validGtin))];
 const reasons=new Set<string>(); const red=new Set<string>();
 const coverage=gtins.length>0&&!i.error&&i.skippedGtins.length===0&&gtins.every(g=>i.queries.some(q=>q.mode.toLowerCase()==='gtin'&&q.query===g&&q.complete===true));
 if(!coverage)reasons.add('GTIN_COVERAGE_INCOMPLETE');
 const records=i.queries.flatMap(q=>q.records.map(r=>normalize(r,asOf))).filter(p=>p.gtin&&gtins.includes(p.gtin));
 if(!records.length)reasons.add('NO_EXACT_REFERENCE');
 if(l.IsDrugs!=='True')reasons.add('NON_DRUG_POLICY_REQUIRED');
 const form=name(l.ShapeName); if(!['TABLET','CAPSULE'].includes(form))reasons.add('FORM_POLICY_REQUIRED');
 const localMeasure=name(l.Unit).match(/^(\d+(?:\.\d+)?)\s*(MG|MCG|UG|G)$/);
 if(!localMeasure)reasons.add('LOCAL_STRENGTH_UNRESOLVED');
 const keyMeasure=(a:string,u:string)=>{const n=Number(a);return Number.isFinite(n)&&n>0?`${n}:${u.toUpperCase().replace(/^UG$/,'MCG')}`:'';};
 const localKey=localMeasure?keyMeasure(localMeasure[1],localMeasure[2]):'';
 const candidates:{variantKey:string;salesUnitKey:string;unitRial:string;irc:string;gtin:string}[]=[];
 const variants=new Set<string>();const ircPrices=new Map<string,string>();
 for(const p of records){
  // Brand mismatch is not silently repaired by deleting manufacturer tokens.
  if(!name(p.brand)||!name(l.BrandName))reasons.add('BRAND_UNKNOWN');
  else if(name(p.brand)!==name(l.BrandName))red.add('BRAND_DIFFERENT');
  if(!code(l.NationalCode)||code(l.NationalCode)!==p.genericCode)reasons.add('GENERIC_CODE_REVIEW');
  if(!name(p.genericName)||generic(p.genericName)!==generic(l.GenericName))reasons.add('GENERIC_NAME_REVIEW');
  if(name(p.form)!==form||p.route!=='ORAL'||p.releases.length)reasons.add('FORM_ROUTE_RELEASE_REVIEW');
  if(p.strengthTokens.length!==1||p.trailingTokens.length||p.warnings.includes('UNPARSED_MEASURE_TEXT')||!localKey||keyMeasure(p.strengthTokens[0].amount,p.strengthTokens[0].unit)!==localKey)reasons.add('STRENGTH_REVIEW');
  if(!p.producer||!p.brandOwner||!p.country)reasons.add('MANUFACTURER_CONTEXT_UNKNOWN');
  const variant=JSON.stringify([name(p.brand),name(p.genericName),p.genericCode,name(p.form),p.route,p.details,p.releases,name(p.producer),name(p.brandOwner),name(p.country)]);
  variants.add(variant);
  if(p.validity!=='not_expired'||p.temporaryIrc!==false||!p.irc||!p.gtin)continue;
  const count=p.packageCount;
  if(!count||l.PacketQuantity!=='1'||Number(l.PacketQuantity1)!==count){reasons.add('PACKAGE_RULE_REVIEW');continue;}
  const unit=p.packagePriceRial?unitPriceRial(p.packagePriceRial,count):null;
  if(!unit){reasons.add('CURRENT_REFERENCE_PRICE_INVALID');continue;}
  const fingerprint=JSON.stringify([variant,p.gtin,count,unit]);
  if(ircPrices.has(p.irc)&&ircPrices.get(p.irc)!==fingerprint)red.add('IRC_RECORD_CONFLICT');
  ircPrices.set(p.irc,fingerprint);
  candidates.push({variantKey:variant,salesUnitKey:form,unitRial:unit,irc:p.irc,gtin:p.gtin});
 }
 if(variants.size>1)red.add('MULTIPLE_VARIANT_CONTEXTS');
 if(!candidates.length)reasons.add('NO_CURRENT_PRICE_CANDIDATE');
 const current=l.SalesPriceRial??'';if(!unitPriceRial(current,1))reasons.add('LOCAL_PRICE_INVALID');
 const clean=!red.size&&!reasons.size&&variants.size===1;
 const best=clean?rankVerifiedPrices(candidates,[...variants][0],form,current):null;
 return {arsenDrugId:l.ArsenDrugID,status:red.size?'RED':clean?'GREEN_PREVIEW':'YELLOW',coverage,exactRows:records.length,reasons:[...red,...reasons],candidatePriceRial:best?.unitRial??null,priceCandidates:clean?candidates:[],salesUnitPolicyVerified:false,identityConfirmed:false,priceEligible:false,correctionApproved:false,write:false};
}