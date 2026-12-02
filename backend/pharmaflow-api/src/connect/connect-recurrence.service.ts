import { Injectable, Logger, OnModuleInit, OnModuleDestroy } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { randomUUID, createHash } from 'node:crypto';
import { PrismaService } from '../database/prisma/prisma.service';
import { enqueueTaskEvent } from './connect-task-notifications';
import { nextOccurrence, occurrenceCreateAt } from './connect-recurrence-calendar';
type Template={
 title:string;description:string;priority:string;completionMode:string;
 requiresApproval:boolean;requiresEvidence:boolean;reminderMinutes:number|null;userIds:string[];
};
@Injectable()
export class ConnectRecurrenceService implements OnModuleInit,OnModuleDestroy {
 private readonly logger=new Logger(ConnectRecurrenceService.name);
 private timer:ReturnType<typeof setInterval>|undefined;
 private running=false;
 constructor(private readonly db:PrismaService){}
 onModuleInit(){
   if(process.env.CONNECT_RECURRENCE_ENABLED!=='true')return;
   this.timer=setInterval(()=>void this.runOnce(),30000);
   void this.runOnce();
 }
 onModuleDestroy(){if(this.timer)clearInterval(this.timer);}
 async runOnce(now=new Date()){
   if(this.running)return;
   this.running=true;
   try{
     const schedules=await this.db.connectTaskRecurrence.findMany({where:{stoppedAt:null,nextCreateAt:{lte:now}},orderBy:[{nextCreateAt:'asc'},{id:'asc'}],take:50,select:{id:true}});
     for(const schedule of schedules){
       try{await this.generate(schedule.id,now);}
       catch(e){this.logger.warn('Recurrence '+schedule.id+' generation failed: '+(e instanceof Error?e.name:'unknown'));}
     }
   }catch(e){this.logger.warn('Recurrence scan failed: '+(e instanceof Error?e.name:'unknown'));}
   finally{this.running=false;}
 }
 async generate(id:string,now=new Date()){
   return this.db.$transaction(async tx=>{
     // Row lock serializes independent workers and manager stop requests.
     await tx.$queryRaw`SELECT "id" FROM "connect_task_recurrences" WHERE "id"=${id}::uuid FOR UPDATE`;
     const schedule=await tx.connectTaskRecurrence.findUnique({where:{id}});
     if(!schedule||schedule.stoppedAt||!schedule.nextCreateAt||schedule.nextCreateAt>now||!schedule.nextDueAt)return null;
     const due=schedule.nextDueAt;
     if((schedule.endAt&&due>schedule.endAt)||(schedule.maxOccurrences!==null&&schedule.generatedCount>=schedule.maxOccurrences)){
       await tx.connectTaskRecurrence.update({where:{id},data:{nextDueAt:null,nextCreateAt:null}});
       return null;
     }
     const template=schedule.template as unknown as Template;
     // Do not silently drop inactive assignees or transfer responsibility.
     // Keep the occurrence pending and expose the issue for manager review.
     const users=await tx.appUser.findMany({where:{id:{in:template.userIds},isActive:true,role:{in:['MANAGER','STAFF']}},select:{id:true,displayName:true}});
     const creator=await tx.appUser.findFirst({where:{id:schedule.creatorId,isActive:true,role:'MANAGER'},select:{id:true}});
     if(!creator||!users.length||users.length!==template.userIds.length){
       await tx.connectTaskRecurrence.update({where:{id},data:{stoppedAt:now}});
       this.logger.warn('Recurrence '+id+' stopped because a responsible account is inactive');
       return null;
     }
     const taskId=randomUUID();
     const requestHash=createHash('sha256').update(id+'|'+due.toISOString()).digest('hex');
     const task=await tx.connectTask.create({data:{
       id:taskId,creatorId:schedule.creatorId,title:template.title,description:template.description,
       priority:template.priority,completionMode:template.completionMode,requiresApproval:template.requiresApproval,
       requiresEvidence:template.requiresEvidence,reminderMinutes:template.reminderMinutes,
       dueAt:due,recurrenceId:id,occurrenceAt:due,requestHash,
       assignments:{create:users.map(u=>({userId:u.id,displayName:u.displayName}))}
     }});
     await enqueueTaskEvent(tx,task.id,'CONNECT_TASK_CREATED');
     const count=schedule.generatedCount+1;
     const next=nextOccurrence(due,schedule);
     const ended=(schedule.maxOccurrences!==null&&count>=schedule.maxOccurrences)||(schedule.endAt!==null&&next>schedule.endAt);
     await tx.connectTaskRecurrence.update({where:{id},data:{generatedCount:count,nextDueAt:ended?null:next,nextCreateAt:ended?null:occurrenceCreateAt(next,due,template.reminderMinutes)}});
     return task;
   },{isolationLevel:Prisma.TransactionIsolationLevel.ReadCommitted});
 }
}
