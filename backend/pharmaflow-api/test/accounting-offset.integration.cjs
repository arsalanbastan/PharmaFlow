/* Disposable local PostgreSQL only. No production connections. */
const assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const {PrismaClient}=require('@prisma/client');
const {InvoicesService}=require('../dist/src/invoices/invoices.service');
const {AuditLogService}=require('../dist/src/audit/audit-log.service');
const {AuditContextService}=require('../dist/src/audit/audit-context.service');
const url=new URL(process.env.DATABASE_URL||'');
if(!['127.0.0.1','localhost'].includes(url.hostname)||url.pathname!=='/pharmaflow_test')throw Error('Disposable local pharmaflow_test required');
const db=new PrismaClient();
const context=new AuditContextService();
const service=new InvoicesService(db,new AuditLogService(db,context));
const run=fn=>context.run({source:'MOBILE_APP',actorVerified:true,actorUserId:randomUUID(),actorDisplayName:'CI manager',actorRole:'MANAGER'},fn);
(async()=>{
 try{
  const company=await db.company.create({data:{name:'CI offset '+randomUUID()}});
  const today=new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Tehran',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const invoice=await db.arsenInvoice.create({data:{arsenFactorId:2100000001,invoiceNumber:'CI-1',invoiceDate:today,factorDocType:1,arsenBusinessPartnerId:1,arsenBusinessPartnerName:company.name,companyId:company.id,factorPayablePrice:'1000',paymentDays:30}});
  const receipt={id:randomUUID(),kind:'RECEIVABLE',amount:'600',effectiveDate:today,reference:'CI claim',description:'Integration test'};
  await run(()=>service.createReceivableEntry(company.id,receipt));
  const offset={id:randomUUID(),invoiceIds:[invoice.id],amount:'400',effectiveDate:today,reference:'CI offset',description:'Integration test'};
  await run(()=>service.createCompanyOffset(company.id,offset));
  await run(()=>service.createCompanyOffset(company.id,offset));
  assert.equal(await db.companyOffset.count({where:{companyId:company.id}}),1);
  assert.equal((await service.findOne(invoice.id)).remainingAmount,'600');
  await assert.rejects(()=>run(()=>service.createCompanyOffset(company.id,{...offset,id:randomUUID(),reference:'excess',amount:'201'})));
  const bank=await db.bankAccount.create({data:{bankName:'CI bank'}});
  const cheque=await db.cheque.create({data:{chequeNumber:'CI-001',amount:'600',chequeDate:new Date(),dueDate:new Date(),status:'Issued',companyId:company.id,bankAccountId:bank.id}});
  await db.chequeInvoiceAllocation.create({data:{invoiceId:invoice.id,chequeId:cheque.id,amount:'600'}});
  assert.equal((await service.findOne(invoice.id)).remainingAmount,'0');
  await run(()=>service.updateChequeClearing(invoice.id,cheque.id,'BOUNCED','CI test',null));
  assert.equal((await service.findOne(invoice.id)).remainingAmount,'600');
  assert.ok((await service.closedChequeCommitments()).chequeIds.includes(cheque.id));
  const history=await service.settlementHistory(invoice.id);
  assert.equal(history.items.find(x=>x.type==='CHEQUE').active,false);
  assert.equal(history.items.find(x=>x.type==='OFFSET').amount,'400');
  assert.equal((await service.listReceivableEntries(company.id)).filter(x=>x.kind==='OFFSET').length,1);
  console.log('PASS: actual offset replay, balance cap, cheque bounce, ledger and commitment consistency');
 }finally{await db.$disconnect();}
})().catch(error=>{console.error(error);process.exitCode=1;});
