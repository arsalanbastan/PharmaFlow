export type Measure = { amount: string; unit: string; raw: string };
export function normalizeTtacProduct(input: unknown, asOf: string) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) throw new Error('Invalid record');
  if (!/^\d{4}-\d{2}-\d{2}$/.test(asOf) || !validDate(asOf)) throw new Error('Invalid asOf date');
  const r = input as Record<string, unknown>;
  const text = (k: string) => typeof r[k] === 'string' ? (r[k] as string).trim() : '';
  const warnings: string[] = [];
  const rawBrand = text('BrandName');
  const split = rawBrand.split(/\s{2,}/, 2);
  const brand = split[0] || null;
  const description = split.length === 2 ? split[1] : '';
  if (!description) warnings.push('DESCRIPTION_UNRESOLVED');
  const routeMatch = /\b(OPHTHALMIC|INTRAMUSCULAR|INTRAVENOUS|SUBCUTANEOUS|PARENTERAL|RESPIRATORY|TOPICAL|NASAL|OTIC|ORAL|RECTAL|VAGINAL|SUBLINGUAL|BUCCAL|TRANSDERMAL)\b/i.exec(description);
  const form = routeMatch ? description.slice(0, routeMatch.index).trim().replace(/,$/, '') || null : null;
  const route = routeMatch?.[0].toUpperCase() ?? null;
  const details = routeMatch ? description.slice(routeMatch.index + routeMatch[0].length).trim() : '';
  if (!form || !route) warnings.push('FORM_OR_ROUTE_UNRESOLVED');
  const re = /(\d+(?:\.\d+)?)\s*(\[iU\]|\{dose\}|\{puff\}|mcg|ug|µg|μg|mg|kg|g|ml|iu|%|dose|puff)(?![a-z])/gi;
  const measures: Measure[] = [];
  const matches = [...details.matchAll(re)];
  for (const m of matches) {
    const unit = m[2].toLowerCase().replace(/[{}\[\]]/g, '');
    measures.push({amount:m[1], unit:['ug','µg','μg','mcg'].includes(unit)?'mcg':unit,raw:m[0]});
  }
  // Preserve slash chains and trailing measures as evidence, not inferred dose or package size.
  const chainEnd = matches.findIndex((m,i) => i>0 && !/^\s*\/\s*$/.test(details.slice((matches[i-1].index??0)+matches[i-1][0].length,m.index)));
  const strengthTokens = measures.slice(0,chainEnd<0?measures.length:chainEnd);
  const trailingTokens = chainEnd<0?[]:measures.slice(chainEnd);
  const residue = details.replace(re,'').replace(/[\s/]/g,'');
  if (residue) warnings.push('UNPARSED_MEASURE_TEXT');
  if (!measures.length) warnings.push('NO_MEASURES');
  if (trailingTokens.some(m=>!['ml','g','kg','dose','puff'].includes(m.unit))) warnings.push('TRAILING_UNIT_AMBIGUOUS');
  const releases = [...new Set((form??'').toUpperCase().match(/\b(?:EXTENDED RELEASE|DELAYED RELEASE|SUSTAINED RELEASE|CONTROLLED RELEASE|MODIFIED RELEASE|IMMEDIATE RELEASE|ENTERIC COATED)\b/g)??[])];
  const gtinRaw = text('GTIN');
  const gtin = /^\d{14}$/.test(gtinRaw) && !/^0+$/.test(gtinRaw) && [...gtinRaw].reduce((s,d,i)=>s+Number(d)*(i%2===0?3:1),0)%10===0 ? gtinRaw : null;
  const ircRaw = text('Irc'); const irc = /^\d{16}$/.test(ircRaw)&&!/^0+$/.test(ircRaw)?ircRaw:null;
  const code = text('GenericCode'); const genericCode = /^\d{1,5}$/.test(code)&&!/^0+$/.test(code)?code.padStart(5,'0'):null;
  const p = text('ConsumerPrice'); const packagePriceRial = /^\d+(?:\.\d+)?$/.test(p)&&Number.isFinite(Number(p))&&Number(p)>0?p:null;
  const count = r.PackageCount; const packageCount = typeof count==='number'&&Number.isSafeInteger(count)&&count>0?count:null;
  const expiry = text('ExpirationDate'); const day = expiry.slice(0,10);
  const validity = /^\d{4}-\d{2}-\d{2}(?:T.*)?$/.test(expiry)&&validDate(day)?(day<asOf?'expired':day===asOf?'expires_today':'not_expired'):'unknown';
  if (!gtin) warnings.push('GTIN_UNVERIFIED'); if (!irc) warnings.push('IRC_UNVERIFIED'); if (!genericCode) warnings.push('GENERIC_CODE_UNVERIFIED');
  if (!packagePriceRial) warnings.push('PRICE_MISSING_OR_INVALID'); if (!packageCount) warnings.push('PACKAGE_COUNT_UNKNOWN');
  if (validity!=='not_expired') warnings.push('LICENSE_DATE_'+validity.toUpperCase());
  if (r.IsTemporaryIRC!==false) warnings.push('IRC_TEMPORARY_OR_UNKNOWN');
  return {brand,rawBrand,description,form,route,details,measures,strengthTokens,trailingTokens,releases,gtin,irc,genericCode,genericName:text('DrugGenericName')||null,persianBrandName:text('PersianBrandName')||null,producer:text('ProducerCompanyName')||null,brandOwner:text('BrandOwnerCompanyName')||null,licenseOwner:text('LicenseOwnerCompanyName')||null,country:text('ProducerCountryName')||null,packagePriceRial,packageCount,unitOfUsePackaging:text('UnitOfUsePackaging')||null,validity,asOf,temporaryIrc:r.IsTemporaryIRC===true?true:r.IsTemporaryIRC===false?false:null,warnings,identityConfirmed:false,priceApproved:false,raw:{...r}};
}
function validDate(s:string):boolean { const d=new Date(s+'T00:00:00Z'); return Number.isFinite(d.getTime())&&d.toISOString().slice(0,10)===s; }