const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { PrismaClient } = require('@prisma/client');
const { ConnectService } = require('../dist/src/connect/connect.service');
const db = new PrismaClient();
const objects = new Map();
const storage = {
  async put(key, bytes) { objects.set(key, Buffer.from(bytes)); },
  async get(key, size) { const bytes = objects.get(key); assert.equal(bytes.length,size); return bytes; },
};
const svc = new ConnectService(db, storage);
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
  const before = await svc.waitForChange(b);
  const managerBefore = await svc.waitForChange(manager);
  await svc.send(a,direct.id,dto);
  await svc.send(a,direct.id,dto);
  assert.notEqual((await svc.waitForChange(b)).token,before.token);
  assert.equal((await svc.waitForChange(manager)).token,managerBefore.token);
  const aborted = new AbortController();
  aborted.abort();
  assert.equal((await svc.waitForChange(manager,managerBefore.token,aborted.signal)).token,managerBefore.token);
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
  for (let i=0;i<52;i++) await svc.send(b,group.id,{id:randomUUID(),body:'page '+i});
  const first = await svc.messages(b,group.id);
  const older = await svc.messages(b,group.id,first.at(-1).id);
  assert.equal(first.length,50);
  assert.equal(older.length,3);
  assert.equal(new Set([...first,...older].map(m=>m.id)).size,53);
  await assert.rejects(()=>svc.messages(b,group.id,dto.id),e=>e.getStatus()===404);
  const file = { id:randomUUID(), body:'', fileName:'test.pdf', mimeType:'application/pdf', data:Buffer.from('test attachment').toString('base64') };
  await svc.sendFile(a,direct.id,file);
  await svc.sendFile(a,direct.id,file);
  assert.equal(objects.size,1);
  assert.equal((await svc.messages(b,direct.id)).filter(m=>m.id===file.id).length,1);
  assert.equal((await svc.downloadFile(b,direct.id,file.id)).data,file.data);
  await assert.rejects(()=>svc.downloadFile(manager,direct.id,file.id),e=>e.getStatus()===404);
  await assert.rejects(()=>svc.downloadFile(b,group.id,file.id),e=>e.getStatus()===404);
  await assert.rejects(()=>svc.sendFile(a,direct.id,{...file,data:Buffer.from('changed').toString('base64')}),e=>e.getStatus()===409);
  await assert.rejects(()=>svc.sendFile(a,direct.id,{...file,id:randomUUID(),data:'invalid!'}),e=>e.getStatus()===400);
  await svc.archiveGroup(manager,group.id);
  await assert.rejects(()=>svc.messages(b,group.id),e=>e.getStatus()===404);
  console.log('CONNECT_INTEGRATION=PASS');
}
run().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>db.$disconnect());
