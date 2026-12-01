const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { PrismaClient } = require('@prisma/client');
const { ConnectService } = require('../dist/src/connect/connect.service');
const db = new PrismaClient();
const svc = new ConnectService(db);
async function run() {
  const actors = [];
  for (const role of ['MANAGER','STAFF','STAFF']) {
    const id = randomUUID();
    await db.appUser.create({data:{id,username:'connect-test-'+id,displayName:role,passwordHash:'test-only',role}});
    actors.push({userId:id,role});
  }
  const [manager,a,b] = actors;
  await assert.rejects(async()=>svc.initializeGroups(a), e=>e.getStatus()===403);
  const groups = await svc.initializeGroups(manager);
  assert.equal(groups.length,3);
  assert.deepEqual(await svc.initializeGroups(manager),groups);
  const direct = await svc.direct(a,b.userId);
  assert.deepEqual(await svc.direct(b,a.userId),direct);
  const dto = {id:randomUUID(),body:'پیام آزمایشی'};
  await svc.send(a,direct.id,dto);
  await svc.send(a,direct.id,dto);
  assert.equal((await svc.messages(b,direct.id)).length,1);
  assert.equal((await svc.list(manager)).some(c=>c.id===direct.id),false);
  await assert.rejects(()=>svc.messages(manager,direct.id), e=>e.getStatus()===404);
  await assert.rejects(()=>svc.send(manager,direct.id,{id:randomUUID(),body:'denied'}), e=>e.getStatus()===404);
  await assert.rejects(()=>svc.send(a,direct.id,{...dto,body:'changed'}),e=>e.getStatus()===409);
  await assert.rejects(async()=>svc.createGroup(a,{title:'denied',members:[]}),e=>e.getStatus()===403);
  const group = await svc.createGroup(manager,{title:'test',members:[{userId:a.userId,canSend:false}]});
  await assert.rejects(()=>svc.send(a,group.id,{id:randomUUID(),body:'denied'}),e=>e.getStatus()===403);
  await svc.updateGroup(manager,group.id,{title:'test2',members:[{userId:b.userId,canSend:true}]});
  await assert.rejects(()=>svc.messages(a,group.id),e=>e.getStatus()===404);
  await svc.send(b,group.id,{id:randomUUID(),body:'allowed'});
  await svc.archiveGroup(manager,group.id);
  await assert.rejects(()=>svc.messages(b,group.id),e=>e.getStatus()===404);
  console.log('CONNECT_INTEGRATION=PASS');
}
run().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>db.$disconnect());
