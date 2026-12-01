const assert = require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const {PrismaClient}=require('@prisma/client');
const {ConnectTaskService}=require('../dist/src/connect/connect-task.service');
const db=new PrismaClient();
const svc=new ConnectTaskService(db);
async function run(){
 const actors=[];
 for(const role of ['MANAGER','STAFF','STAFF','STAFF']){
  const id=randomUUID();
  await db.appUser.create({data:{id,username:'task-test-'+id,displayName:role,passwordHash:'test-only',role}});
  actors.push({userId:id,role});
 }
 const [manager,a,b,c]=actors;
 const dto={id:randomUUID(),title:'بررسی موجودی',description:'تست وظیفه',dueAt:new Date(Date.now()+3600000).toISOString(),priority:'IMPORTANT',completionMode:'ALL',requiresApproval:true,reminderMinutes:15,userIds:[a.userId,b.userId]};
 await assert.rejects(()=>svc.create(a,dto),e=>e.getStatus()===403);
 assert.equal((await svc.create(manager,dto)).status,'PENDING');
 assert.equal((await svc.create(manager,{...dto,userIds:[b.userId,a.userId]})).id,dto.id);
 await assert.rejects(()=>svc.create(manager,{...dto,title:'changed'}),e=>e.getStatus()===409);
 assert.equal((await svc.list(c)).length,0);
 assert.equal((await svc.list(a)).find(t=>t.id===dto.id).assignments.length,1);
 await assert.rejects(()=>svc.complete(c,dto.id),e=>e.getStatus()===404);
 await assert.rejects(()=>svc.approve(manager,dto.id),e=>e.getStatus()===409);
 assert.equal((await svc.complete(a,dto.id,'done')).status,'PENDING');
 assert.equal((await svc.complete(a,dto.id,'replay')).completedCount,1);
 assert.equal((await svc.complete(b,dto.id)).status,'AWAITING_APPROVAL');
 await assert.rejects(()=>svc.approve(a,dto.id),e=>e.getStatus()===403);
 assert.equal((await svc.approve(manager,dto.id)).status,'COMPLETED');
 assert.equal((await svc.approve(manager,dto.id)).status,'COMPLETED');
 await assert.rejects(()=>svc.cancel(manager,dto.id),e=>e.getStatus()===409);
 const any={...dto,id:randomUUID(),completionMode:'ANY',requiresApproval:false};
 await svc.create(manager,any);
 const results=await Promise.allSettled([svc.complete(a,any.id),svc.complete(b,any.id)]);
 assert.equal(results.filter(r=>r.status==='fulfilled').length,1);
 assert.equal((await svc.list(manager)).find(t=>t.id===any.id).completedCount,1);
 const canceled={...dto,id:randomUUID()};
 await svc.create(manager,canceled);
 assert.equal((await svc.cancel(manager,canceled.id)).status,'CANCELED');
 await assert.rejects(()=>svc.complete(a,canceled.id),e=>e.getStatus()===409);
 const late={...dto,id:randomUUID()};
 await svc.create(manager,late);
 await db.connectTask.update({where:{id:late.id},data:{dueAt:new Date(Date.now()-1000)}});
 assert.equal((await svc.list(a)).find(t=>t.id===late.id).status,'OVERDUE');
 assert.equal((await svc.complete(a,late.id)).status,'OVERDUE');
 assert.equal((await svc.complete(b,late.id)).status,'AWAITING_APPROVAL');
 await assert.rejects(()=>svc.create(manager,{...dto,id:randomUUID(),userIds:[randomUUID()]}),e=>e.getStatus()===400);
 console.log('CONNECT_TASKS_INTEGRATION=PASS');
}
run().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>db.$disconnect());
