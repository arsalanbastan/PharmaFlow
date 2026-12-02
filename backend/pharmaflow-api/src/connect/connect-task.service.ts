import { BadRequestException, ConflictException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { createHash } from 'node:crypto';
import { PrismaService } from '../database/prisma/prisma.service';
import type { AuthPrincipal } from '../auth/auth.types';
import { enqueueTaskEvent } from './connect-task-notifications';
import { ConnectStorageService } from './connect-storage.service';
import { CreateConnectTaskDto, EditConnectTaskDto, TaskEvidenceDto } from './connect-task.dto';

type Task = Prisma.ConnectTaskGetPayload<{include:{assignments:true}}>;

@Injectable()
export class ConnectTaskService {
  constructor(private readonly db: PrismaService, private readonly storage: ConnectStorageService) {}
  private manager(actor:AuthPrincipal) {
    if(actor.role!=='MANAGER') throw new ForbiddenException();
  }
  private async tx<T>(fn:(tx:Prisma.TransactionClient)=>Promise<T>):Promise<T> {
    for(let i=0;;i++) {
      try { return await this.db.$transaction(fn,{isolationLevel:Prisma.TransactionIsolationLevel.Serializable}); }
      catch(e) {
        if(i<3 && e instanceof Prisma.PrismaClientKnownRequestError && ['P2034','P2002'].includes(e.code)) continue;
        throw e;
      }
    }
  }
  private finished(t:Task) {
    return t.completionMode==='ANY' ? t.assignments.some(a=>a.completedAt!==null) :
      t.assignments.length>0 && t.assignments.every(a=>a.completedAt!==null);
  }
  private status(t:Task) {
    if(t.canceledAt) return 'CANCELED';
    if(this.finished(t)) return t.requiresApproval && !t.approvedAt ? 'AWAITING_APPROVAL':'COMPLETED';
    return t.dueAt.getTime()<Date.now()?'OVERDUE':'PENDING';
  }
  private view(t:Task,actor:AuthPrincipal) {
    const {requestHash:_,assignments,...data}=t;
    const mine=assignments.find(a=>a.userId===actor.userId);
    return {...data,status:this.status(t),assigneeCount:assignments.length,
      completedCount:assignments.filter(a=>a.completedAt!==null).length,
      assignments:(actor.role==='MANAGER'?assignments:assignments.filter(a=>a.userId===actor.userId)).map(({evidenceStorageKey,...a})=>({...a,hasEvidence:!!evidenceStorageKey})),
      canEdit:actor.role==='MANAGER' && !t.canceledAt && !assignments.some(a=>a.completedAt),
      canComplete:!t.canceledAt && !this.finished(t) && !!mine && !mine.completedAt};
  }
  async detail(actor:AuthPrincipal,id:string) {
    const where:Prisma.ConnectTaskWhereInput=actor.role==='MANAGER'?{}:{assignments:{some:{userId:actor.userId}}};
    const task=await this.db.connectTask.findFirst({where:{...where,id},include:{assignments:true}});
    if(!task) throw new NotFoundException();
    return this.view(task,actor);
  }
  async list(actor:AuthPrincipal,before?:string) {
    const where:Prisma.ConnectTaskWhereInput=actor.role==='MANAGER'?{}:{assignments:{some:{userId:actor.userId}}};
    if(before) {
      const cursor=await this.db.connectTask.findFirst({where:{...where,id:before},select:{id:true}});
      if(!cursor) throw new NotFoundException();
    }
    const rows=await this.db.connectTask.findMany({where,include:{assignments:true},
      orderBy:[{createdAt:'desc'},{id:'desc'}],take:100,...(before?{cursor:{id:before},skip:1}:{})});
    return rows.map(t=>this.view(t,actor));
  }
  async create(actor:AuthPrincipal,dto:CreateConnectTaskDto) {
    this.manager(actor);
    const title=dto.title.trim(),description=dto.description.trim(),dueAt=new Date(dto.dueAt);
    if(!title || !Number.isFinite(dueAt.getTime()) || !/(Z|[+-]\d{2}:\d{2})$/i.test(dto.dueAt)) throw new BadRequestException('Invalid task deadline or title');
    const userIds=[...new Set(dto.userIds)].sort();
    if(!userIds.length || userIds.length>200 || userIds.length!==dto.userIds.length) throw new BadRequestException('Invalid assignees');
    const requestHash=createHash('sha256').update(JSON.stringify([actor.userId,title,description,dueAt.toISOString(),dto.priority,dto.completionMode,dto.requiresApproval,dto.reminderMinutes??null,userIds,dto.requiresEvidence===true])).digest('hex');
    return this.tx(async tx=>{
      const existing=await tx.connectTask.findUnique({where:{id:dto.id},include:{assignments:true}});
      if(existing) {
        if(existing.creatorId!==actor.userId || existing.requestHash!==requestHash) throw new ConflictException('Task identifier conflict');
        return this.view(existing,actor);
      }
      if(dueAt.getTime()<=Date.now()) throw new BadRequestException('Deadline must be in the future');
      const users=await tx.appUser.findMany({where:{id:{in:userIds},isActive:true,role:{in:['MANAGER','STAFF']}},select:{id:true,displayName:true}});
      if(users.length!==userIds.length) throw new BadRequestException('Invalid or inactive assignee');
      const created=await tx.connectTask.create({data:{
        id:dto.id,creatorId:actor.userId,title,description,dueAt,priority:dto.priority,completionMode:dto.completionMode,
        requiresApproval:dto.requiresApproval,reminderMinutes:dto.reminderMinutes??null,requiresEvidence:dto.requiresEvidence===true,requestHash,
        assignments:{create:users.map(u=>({userId:u.id,displayName:u.displayName}))}
      },include:{assignments:true}});
      await enqueueTaskEvent(tx,created.id,'CONNECT_TASK_CREATED');
      return this.view(created,actor);
    });
  }
  private async locked(tx:Prisma.TransactionClient,id:string):Promise<Task> {
    await tx.$queryRaw`SELECT "id" FROM "connect_tasks" WHERE "id" = ${id}::uuid FOR UPDATE`;
    const t=await tx.connectTask.findUnique({where:{id},include:{assignments:true}});
    if(!t) throw new NotFoundException();
    return t;
  }
  async edit(actor:AuthPrincipal,id:string,dto:EditConnectTaskDto) {
    this.manager(actor);
    const title=dto.title.trim(),dueAt=new Date(dto.dueAt),userIds=[...new Set(dto.userIds)];
    if(!title || !Number.isFinite(dueAt.getTime()) || !/(Z|[+-]\d{2}:\d{2})$/i.test(dto.dueAt) || dueAt.getTime()<=Date.now() || !userIds.length || userIds.length>200 || userIds.length!==dto.userIds.length) throw new BadRequestException('Invalid task fields');
    return this.tx(async tx=>{
      const t=await this.locked(tx,id);
      if(t.canceledAt || t.assignments.some(a=>a.completedAt)) throw new ConflictException('Task cannot be edited after completion begins');
      if(t.revision!==dto.revision) throw new ConflictException('Task changed; reload first');
      const users=await tx.appUser.findMany({where:{id:{in:userIds},isActive:true,role:{in:['MANAGER','STAFF']}},select:{id:true,displayName:true}});
      if(users.length!==userIds.length) throw new BadRequestException('Invalid assignee');
      // Keep old delivery history: edits after a notification has been claimed
      // cannot safely reset its delivery state. Restrict changes to unsent schedule.
      const dispatched=await tx.pushOutbox.findFirst({where:{aggregateType:'CONNECT_TASK',aggregateId:id,eventType:{in:['CONNECT_TASK_REMINDER','CONNECT_TASK_OVERDUE']},status:{in:['PROCESSING','SENT']}}});
      if(dispatched) throw new ConflictException('Reminder already dispatched; cancel and recreate');
      await tx.connectTaskAssignment.deleteMany({where:{taskId:id}});
      const updated=await tx.connectTask.update({where:{id},data:{title,description:dto.description.trim(),dueAt,priority:dto.priority,completionMode:dto.completionMode,requiresApproval:dto.requiresApproval,requiresEvidence:dto.requiresEvidence===true,reminderMinutes:dto.reminderMinutes??null,revision:{increment:1},assignments:{create:users.map(u=>({userId:u.id,displayName:u.displayName}))}},include:{assignments:true}});
      return this.view(updated,actor);
    });
  }
  private validateCompletion(t:Task,actor:AuthPrincipal,revision?:number,evidence?:TaskEvidenceDto) {
    const mine=t.assignments.find(a=>a.userId===actor.userId);
    if(!mine) throw new NotFoundException();
    if(t.canceledAt) throw new ConflictException('Task canceled');
    if(mine.completedAt) return mine;
    if(this.finished(t)) throw new ConflictException('Task already completed');
    if((revision??0)!==t.revision) throw new ConflictException('Task changed; reload first');
    if(t.requiresEvidence && !evidence) throw new BadRequestException('Evidence required');
    return mine;
  }
  async complete(actor:AuthPrincipal,id:string,note?:string,revision?:number,evidence?:TaskEvidenceDto) {
    let file:{evidenceFileName:string,evidenceFileSize:number,evidenceStorageKey:string}|undefined;
    if(evidence) {
      const t=await this.db.connectTask.findUnique({where:{id},include:{assignments:true}});
      if(!t) throw new NotFoundException();
      const mine=this.validateCompletion(t,actor,revision,evidence);
      if(mine.completedAt)return this.view(t,actor);
      const bytes=Buffer.from(evidence.data,'base64');
      const name=evidence.fileName.replace(/[\\/\x00-\x1f\x7f]/g,'_').trim();
      if(!name || !bytes.length || bytes.length>5242880 || bytes.toString('base64')!==evidence.data) throw new BadRequestException('Invalid evidence file');
      const hash=createHash('sha256').update(bytes).digest('hex');
      const key='connect/tasks/'+id+'/'+actor.userId+'/'+hash;
      await this.storage.put(key,bytes);
      file={evidenceFileName:name,evidenceFileSize:bytes.length,evidenceStorageKey:key};
    }
    return this.tx(async tx=>{
      const t=await this.locked(tx,id);
      const mine=this.validateCompletion(t,actor,revision,evidence);
      if(mine.completedAt) return this.view(t,actor);
      await tx.connectTaskAssignment.update({where:{taskId_userId:{taskId:id,userId:actor.userId}},data:{completedAt:new Date(),completionNote:note?.trim()||null,...file}});
      const updated=await tx.connectTask.findUniqueOrThrow({where:{id},include:{assignments:true}});
      if(this.finished(updated)) await enqueueTaskEvent(tx,id,'CONNECT_TASK_COMPLETED');
      return this.view(updated,actor);
    });
  }
  async downloadEvidence(actor:AuthPrincipal,id:string,userId:string) {
    if(actor.role!=='MANAGER' && actor.userId!==userId) throw new NotFoundException();
    const a=await this.db.connectTaskAssignment.findUnique({where:{taskId_userId:{taskId:id,userId}}});
    if(!a?.completedAt || !a.evidenceStorageKey || !a.evidenceFileSize || !a.evidenceFileName) throw new NotFoundException();
    const bytes=await this.storage.get(a.evidenceStorageKey,a.evidenceFileSize);
    return {fileName:a.evidenceFileName,data:bytes.toString('base64')};
  }
  async approve(actor:AuthPrincipal,id:string) {
    this.manager(actor);
    return this.tx(async tx=>{
      const t=await this.locked(tx,id);
      if(t.canceledAt || !t.requiresApproval || !this.finished(t)) throw new ConflictException('Task not awaiting approval');
      if(t.approvedAt) return this.view(t,actor);
      const updated=await tx.connectTask.update({where:{id},data:{approvedAt:new Date(),approvedById:actor.userId},include:{assignments:true}});
      await enqueueTaskEvent(tx,id,'CONNECT_TASK_APPROVED');
      return this.view(updated,actor);
    });
  }
  async cancel(actor:AuthPrincipal,id:string) {
    this.manager(actor);
    return this.tx(async tx=>{
      const t=await this.locked(tx,id);
      if(t.canceledAt) return this.view(t,actor);
      if(this.status(t)==='COMPLETED') throw new ConflictException('Completed task cannot be canceled');
      return this.view(await tx.connectTask.update({where:{id},data:{canceledAt:new Date()},include:{assignments:true}}),actor);
    });
  }
}
