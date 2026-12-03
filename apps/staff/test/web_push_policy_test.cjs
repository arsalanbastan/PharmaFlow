const test = require('node:test');
const assert = require('node:assert/strict');
const policy = require('../web/staff-push-policy.js');

const user = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const other = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const id = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const binding = {userId:user, installationId:'installation-123456', expiresAt:Date.now()+60000, mode:'AUDIBLE'};
const message = {type:'CONNECT_MESSAGE', messageId:id, userId:user, installationId:binding.installationId, mode:'AUDIBLE'};

test('accepts only a valid event bound to the active account and browser installation', () => {
  assert.equal(policy.accepts(binding,message),true);
  assert.equal(policy.accepts(binding,{...message,userId:other}),false);
  assert.equal(policy.accepts(binding,{...message,installationId:'another-browser'}),false);
  assert.equal(policy.accepts(null,message),false);
  assert.equal(policy.accepts({...binding,expiresAt:Date.now()-1},message),false);
  assert.equal(policy.accepts({...binding,mode:'OFF'},message),false);
  assert.equal(policy.accepts(binding,{...message,messageId:'../../admin'}),false);
});

test('rejects financial and unknown notifications, accepts each supported task event', () => {
  for (const type of ['ORDER_CREATED','CHEQUE_CREATED','CASH_PAYMENT_CREATED','UNKNOWN']) {
    assert.equal(policy.accepts(binding,{...message,type}),false);
  }
  for (const type of ['CONNECT_TASK_CREATED','CONNECT_TASK_REMINDER','CONNECT_TASK_OVERDUE','CONNECT_TASK_COMPLETED','CONNECT_TASK_APPROVED']) {
    const target = {...message,type,taskId:id};
    assert.equal(policy.accepts(binding,target),true);
    assert.equal(policy.notification(binding,target).options.data.target.taskId,id);
  }
});

test('uses generic notification text and does not expose message content', () => {
  const n = policy.notification(binding,{...message,body:'private content',title:'private sender',token:'secret'});
  assert.equal(n.title,'PharmaFlow Staff');
  assert.equal(n.options.body,'پیام جدید در گفتگوها');
  assert.equal(n.options.silent,false);
  assert.equal(n.options.data.target.token,undefined);
  assert.equal(n.options.data.target.body,undefined);
  assert.equal(n.options.data.target.title,undefined);
});

test('honors silent mode from both local preferences and the server', () => {
  assert.equal(policy.notification({...binding,mode:'SILENT'},message).options.silent,true);
  assert.equal(policy.notification(binding,{...message,mode:'SILENT'}).options.silent,true);
  assert.equal(policy.notification({...binding,userId:other},message),null);
});
