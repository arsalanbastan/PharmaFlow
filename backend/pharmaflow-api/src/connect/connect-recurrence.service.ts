import { BadRequestException, ConflictException, ForbiddenException, NotFoundException, Injectable, Logger, OnModuleInit, OnModuleDestroy } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { randomUUID, createHash } from 'node:crypto';
import { PrismaService } from '../database/prisma/prisma.service';
import { enqueueTaskEvent } from './connect-task-notifications';
import type { AuthPrincipal } from '../auth/auth.types';
import { CreateConnectRecurrenceDto } from './connect-task.dto';
import { matchesOccurrence, nextOccurrence, occurrenceCreateAt } from './connect-recurrence-calendar';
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
 private manager(actor:AuthPrincipal){if(actor.role!=='MANAGER')throw new ForbiddenException();}
 async list(actor:AuthPrincipal,before?:string){
   this.manager(actor);
   if(before && !await this.db.connectTaskRecurrence.findUnique({where:{id:before},select:{id:true}}))throw new NotFoundException();
   const records=await this.db.connectTaskRecurrence.findMany({orderBy:[{createdAt:'desc'},{id:'desc'}],take:100,...(before?{cursor:{id:before},skip:1}:{})});
   return records.map(({requestHash,...r})=>r);
 }
 async create(actor:AuthPrincipal,dto:CreateConnectRecurrenceDto){
   this.manager(actor);
   const due=new Date(dto.dueAt),end=dto.endAt?new Date(dto.endAt):null;
   const zone=/(Z|[+-]\d{2}:\d{2})$/i;
   const template:Template={title:dto.title.trim(),description:dto.description.trim(),priority:dto.priority,completionMode:dto.completionMode,requiresApproval:dto.requiresApproval,requiresEvidence:dto.requiresEvidence===true,reminderMinutes:dto.reminderMinutes??null,userIds:[...new Set(dto.userIds)].sort()};
   const rule={frequency:dto.frequency,weekdays:[...dto.weekdays].sort((a,b)=>a-b),monthDay:dto.monthDay??null};
   if(!template.title||!template.userIds.length||template.userIds.length!==dto.userIds.length||!Number.isFinite(due.getTime())||!zone.test(dto.dueAt)||(end&&(!Number.isFinite(end.getTime())||!zone.test(dto.endAt!)||end<due))||(dto.maxOccurrences!=null&&end))throw new BadRequestException('Invalid recurrence fields');
   if((rule.frequency==='WEEKLY'&&(!rule.weekdays.length||rule.monthDay!==null))||(rule.frequency==='MONTHLY'&&(rule.monthDay===null||rule.weekdays.length>0))||(rule.frequency==='DAILY'&&(rule.weekdays.length>0||rule.monthDay!==null))||!matchesOccurrence(due,rule))throw new BadRequestException('First deadline must match recurrence rule');
   const requestHash=createHash('sha256').update(JSON.stringify([actor.userId,template,rule,due.toISOString(),end?.toISOString()??null,dto.maxOccurrences??null])).digest('hex');
   return this.db.$transaction(async tx=>{
     // Serialize retries by unique schedule ID; conflicting IDs never overwrite.
     const existing=await tx.connectTaskRecurrence.findUnique({where:{id:dto.id}});
     if(existing){if(existing.creatorId!==actor.userId||existing.requestHash!==requestHash)throw new ConflictException('Recurrence identifier conflict');const {requestHash:_,...r}=existing;return r;}
     if(due.getTime()<=Date.now())throw new BadRequestException('First deadline must be in the future');
     const users=await tx.appUser.count({where:{id:{in:template.userIds},isActive:true,role:{in:['MANAGER','STAFF']}}});
     if(users!==template.userIds.length)throw new BadRequestException('Invalid assignee');
     const record=await tx.connectTaskRecurrence.create({data:{id:dto.id,creatorId:actor.userId,template,...rule,firstDueAt:due,nextDueAt:due,nextCreateAt:new Date(),endAt:end,maxOccurrences:dto.maxOccurrences??null,requestHash}});
     const {requestHash:_,...r}=record;return r;
   }).catch(async e=>{
     if(e instanceof Prisma.PrismaClientKnownRequestError&&e.code==='P2002'){
       const existing=await this.db.connectTaskRecurrence.findUnique({where:{id:dto.id}});
       if(existing?.creatorId===actor.userId&&existing.requestHash===requestHash){const {requestHash:_,...r}=existing;return r;}
       throw new ConflictException('Recurrence identifier conflict');
     }throw e;
   });
 }
 async stop(actor:AuthPrincipal,id:string){
   this.manager(actor);
   return this.db.$transaction(async tx=>{
     await tx.$queryRaw`SELECT "id" FROM "connect_task_recurrences" WHERE "id"=${id}::uuid FOR UPDATE`;
     const r=await tx.connectTaskRecurrence.findUnique({where:{id}});
     if(!r)throw new NotFoundException();
     const updated=r.stoppedAt?r:await tx.connectTaskRecurrence.update({where:{id},data:{stoppedAt:new Date(),nextDueAt:null,nextCreateAt:null}});
     const {requestHash:_,...safe}=updated;return safe;
   });
 }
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
