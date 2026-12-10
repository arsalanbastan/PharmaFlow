import { normalizeTtacProduct } from './ttac-product.normalizer';
import { verifyIdentity } from './ttac-identity.verifier';
type Product=ReturnType<typeof normalizeTtacProduct>;
type Identity=ReturnType<typeof verifyIdentity>;
// Exact decimal arithmetic. No implicit rounding and no inferred sales unit.
export function unitPriceRial(price:string,count:number):string|null {
 if(!/^\d{1,18}(?:\.\d{1,4})?$/.test(price)||!Number.isSafeInteger(count)||count<1)return null;
 const [a,b='']=price.split('.'); const n=BigInt(a+b.padEnd(4,'0')); const d=BigInt(count);
 if(n<=0n||n%d!==0n)return null;
 const q=n/d; const whole=q/10000n; const frac=(q%10000n).toString().padStart(4,'0').replace(/0+$/,'');
 if(whole>922337203685477n||q>9223372036854775807n)return null;
 return whole.toString()+(frac?'.'+frac:'');
}
export function inspectPrice(p:Product,identity:Identity,coverageComplete:boolean){
 const blocks:string[]=[];
 if(!coverageComplete)blocks.push('COVERAGE_INCOMPLETE');
 if(!identity.evidence.includes('GTIN_EXACT')||identity.gtin!==p.gtin||identity.irc!==p.irc)blocks.push('IDENTIFIER_NOT_VERIFIED');
 if(identity.conflicts.length)blocks.push('IDENTITY_CONFLICT');
 if(!identity.identityConfirmed)blocks.push('IDENTITY_NOT_CONFIRMED');
 if(!identity.priceEligible)blocks.push('IDENTITY_NOT_PRICE_ELIGIBLE');
 if(p.validity!=='not_expired')blocks.push('LICENSE_NOT_CURRENT');
 if(p.temporaryIrc!==false||!p.irc)blocks.push('IRC_NOT_VERIFIED');
 if(!p.packagePriceRial)blocks.push('PRICE_INVALID');
 if(!p.packageCount)blocks.push('PACKAGE_COUNT_UNKNOWN');
 const perPackageUnit=p.packagePriceRial&&p.packageCount?unitPriceRial(p.packagePriceRial,p.packageCount):null;
 if(perPackageUnit===null)blocks.push('DIVISION_UNRESOLVED');
 // No sales-unit evidence in the pilot. Never authorize a price here.
 blocks.push('SALES_UNIT_NOT_VERIFIED');
 return {irc:p.irc,gtin:p.gtin,packagePriceRial:p.packagePriceRial,packageCount:p.packageCount,arithmeticPerPackageUnitRial:perPackageUnit,blocks,eligible:false,proposedPriceRial:null,priceWrite:false};
}
// A pure ranking helper, used only AFTER external verification in a later module.
// The group must be the same independently verified variant and sales unit.
export function rankVerifiedPrices(rows:readonly {variantKey:string; salesUnitKey:string; unitRial:string}[],variantKey:string,salesUnitKey:string,currentRial:string){
 const parse=(s:string)=>{if(!/^\d{1,18}(?:\.\d{1,4})?$/.test(s))return null;const [a,b='']=s.split('.');const n=BigInt(a+b.padEnd(4,'0'));return n>0n&&n<=9223372036854775807n?n:null;};
 const current=parse(currentRial); if(current===null||!variantKey||!salesUnitKey||!rows.length)return null;
 let best:typeof rows[number]|null=null;let max=0n;
 for(const r of rows){if(r.variantKey!==variantKey||r.salesUnitKey!==salesUnitKey)return null;const n=parse(r.unitRial);if(n===null)return null;if(n>max){max=n;best=r;}}
 return max>current?best:null;
}