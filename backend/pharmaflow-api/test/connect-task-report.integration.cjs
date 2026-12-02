const assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const {PrismaClient}=require('@prisma/client');
const {ConnectTaskReportService}=require('../dist/src/connect/connect-task-report.service');
const db=new PrismaClient();
async function run(){
 const ids=[];
 for(const role of ['MANAGER','STAFF','STAFF']){
  const id=randomUUID();ids.push(id);
  await db.appUser.create({data:{id,username:'report-test-'+id,displayName:role,passwordHash:'test-only',role}});
 }
 const [manager,a,b]=ids;
 const report=new ConnectTaskReportService(db);
 const actor={role:'MANAGER',userId:manager};
 const before=new Date('2025-03-20T20:29:59.999Z');
 const due=new Date('2025-03-20T20:30:00.000Z');
 const end=new Date('2025-03-21T20:30:00.000Z');
 async function task({date=due,mode='ALL',completed=null,peer=false,canceled=false,approval=false}={}){
  return db.connectTask.create({data:{
   id:randomUUID(),creatorId:manager,title:'report test',description:'',dueAt:date,priority:'NORMAL',completionMode:mode,
   requiresApproval:approval,requestHash:'a'.repeat(64),canceledAt:canceled?date:null,
   assignments:{create:[{userId:a,displayName:'A',completedAt:completed},...(peer?[{userId:b,displayName:'B',completedAt:due}]:[])]}
  }});
 }
 await task({completed:due,approval:true});
 await task({completed:new Date(due.getTime()+1)});
 await task();
 await task({mode:'ANY',peer:true});
 await task({canceled:true});
 await task({date:before});
 await task({date:end});
 const result=await report.report(actor,'2025-03-21','2025-03-21',a);
 assert.equal(result.users.length,1);
 assert.deepEqual(result.totals,{assigned:5,onTime:1,late:1,pending:0,overdue:1,sharedCompleted:1,canceled:1,awaitingApproval:1});
 await assert.rejects(()=>report.report({role:'STAFF',userId:a},'2025-03-21','2025-03-21'),e=>e.getStatus()===403);
 await assert.rejects(()=>report.report(actor,'2025-02-30','2025-03-21'),e=>e.getStatus()===400);
 await assert.rejects(()=>report.report(actor,'2024-01-01','2025-03-21'),e=>e.getStatus()===400);
 console.log('CONNECT_TASK_REPORT_INTEGRATION=PASS');
}
run().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>db.$disconnect());
