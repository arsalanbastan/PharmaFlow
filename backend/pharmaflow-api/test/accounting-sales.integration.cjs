/* Disposable local PostgreSQL only. No production connections. */
const assert = require('node:assert/strict');
const {randomUUID} = require('node:crypto');
const {PrismaClient} = require('@prisma/client');
const {SalesInvoicesService} = require('../dist/src/sales-invoices/sales-invoices.service');
const {AuditLogService} = require('../dist/src/audit/audit-log.service');
const {AuditContextService} = require('../dist/src/audit/audit-context.service');
const url = new URL(process.env.DATABASE_URL || '');
if (!['127.0.0.1','localhost'].includes(url.hostname) || url.pathname !== '/pharmaflow_test') throw Error('Disposable local pharmaflow_test required');
const db = new PrismaClient();
const context = new AuditContextService();
const audit = new AuditLogService(db,context);
const service = new SalesInvoicesService(db,audit);
(async()=>{
 try {
  const company = await db.company.create({data:{name:'CI company '+randomUUID()}});
  const catalog = await db.arsenCatalogItem.create({data:{arsenDrugId:BigInt(Date.now()),category:'GOODS',persianName:'CI item',isActive:true,sourceFingerprint:'0'.repeat(64)}});
  const dto = {buyerCompanyId:company.id,accountingRequestId:randomUUID(),issueDate:new Date().toISOString(),invoiceType:'GOODS',settlementMode:'CREDIT',items:[{catalogItemId:catalog.id,quantity:2,unitPrice:100}],discount:10};
  const run = fn=>context.run({source:'MOBILE_APP',actorVerified:true,actorUserId:randomUUID(),actorDisplayName:'CI manager',actorRole:'MANAGER'},fn);
  const responses = await Promise.all(Array.from({length:4},()=>run(()=>service.createCompanySale(dto))));
  assert.equal(new Set(responses.map(r=>r.id)).size,1);
  assert.equal(await db.salesInvoice.count({where:{id:dto.accountingRequestId}}),1);
  const entry = await db.companyReceivableEntry.findUniqueOrThrow({where:{id:dto.accountingRequestId}});
  assert.equal(entry.amount.toString(),'190');
  assert.equal(entry.companyId,company.id);
  await assert.rejects(()=>run(()=>service.createCompanySale({...dto,discount:20})));
  const cashId=randomUUID();
  await run(()=>service.createCompanySale({...dto,accountingRequestId:cashId,settlementMode:'CASH'}));
  assert.equal(await db.companyReceivableEntry.count({where:{id:cashId}}),0);
  const failedId=randomUUID();
  const failing=new SalesInvoicesService(db,{record:async()=>{throw Error('forced audit failure')}});
  await assert.rejects(()=>failing.createCompanySale({...dto,accountingRequestId:failedId}));
  assert.equal(await db.salesInvoice.count({where:{id:failedId}}),0);
  assert.equal(await db.companyReceivableEntry.count({where:{id:failedId}}),0);
  assert.equal(await db.companyReceivableEntry.count({where:{companyId:company.id}}),1);
  console.log('PASS: real PostgreSQL concurrent replay, cash/credit separation, exact receivable, rollback.');
 } finally {await db.$disconnect();}
})().catch(error=>{console.error(error);process.exitCode=1;});
