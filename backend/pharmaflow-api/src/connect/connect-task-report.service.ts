import { BadRequestException, ForbiddenException, Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import type { AuthPrincipal } from '../auth/auth.types';
import { PrismaService } from '../database/prisma/prisma.service';

type Counts={assigned:number;onTime:number;late:number;pending:number;overdue:number;sharedCompleted:number;canceled:number;awaitingApproval:number};
type ReportRow=Counts&{userId:string;displayName:string;isActive:boolean};
const empty=():Counts=>({assigned:0,onTime:0,late:0,pending:0,overdue:0,sharedCompleted:0,canceled:0,awaitingApproval:0});
@Injectable()
export class ConnectTaskReportService{
 constructor(private readonly db:PrismaService){}
 async report(actor:AuthPrincipal,from:string,to:string,userId?:string){
   if(actor.role!=='MANAGER')throw new ForbiddenException();
   // Date-only inputs are Gregorian civil dates in Iran, inclusive.
   const parse=(v:string)=>{
     if(!/^\d{4}-\d{2}-\d{2}$/.test(v??''))throw new BadRequestException('Invalid report date');
     const d=new Date(v+'T00:00:00.000Z');
     if(!Number.isFinite(d.getTime())||d.toISOString().slice(0,10)!==v)throw new BadRequestException('Invalid report date');
     return new Date(d.getTime()-12600000);
   };
   const start=parse(from),end=new Date(parse(to).getTime()+86400000);
   if(end<=start||end.getTime()-start.getTime()>366*86400000)throw new BadRequestException('Report range must be 1 to 366 days');
   const now=new Date();
   const rows=await this.db.$queryRaw<ReportRow[]>`
     WITH selected AS (
       SELECT a."userId",a."completedAt",t."dueAt",t."canceledAt",t."requiresApproval",t."approvedAt",
       EXISTS(SELECT 1 FROM "connect_task_assignments" peer WHERE peer."taskId"=t.id AND peer."completedAt" IS NOT NULL AND t."completionMode"='ANY') AS "sharedDone"
       FROM "connect_task_assignments" a
       JOIN "connect_tasks" t ON t.id=a."taskId"
       WHERE t."dueAt">=${start} AND t."dueAt"<${end}
       AND (${userId??null}::uuid IS NULL OR a."userId"=${userId??null}::uuid)
     ), classified AS (
       SELECT *, CASE WHEN "canceledAt" IS NOT NULL THEN 'canceled'
         WHEN "completedAt" IS NOT NULL AND "completedAt"<="dueAt" THEN 'onTime'
         WHEN "completedAt" IS NOT NULL THEN 'late'
         WHEN "sharedDone" THEN 'sharedCompleted'
         WHEN "dueAt"<${now} THEN 'overdue' ELSE 'pending' END AS state
       FROM selected
     )
     SELECT u.id AS "userId",u."displayName",u."isActive",
       count(c."userId")::int AS assigned,
       count(*) FILTER(WHERE c.state='onTime')::int AS "onTime",
       count(*) FILTER(WHERE c.state='late')::int AS late,
       count(*) FILTER(WHERE c.state='pending')::int AS pending,
       count(*) FILTER(WHERE c.state='overdue')::int AS overdue,
       count(*) FILTER(WHERE c.state='sharedCompleted')::int AS "sharedCompleted",
       count(*) FILTER(WHERE c.state='canceled')::int AS canceled,
       count(*) FILTER(WHERE c.state IN ('onTime','late') AND c."requiresApproval" AND c."approvedAt" IS NULL)::int AS "awaitingApproval"
     FROM "app_users" u LEFT JOIN classified c ON c."userId"=u.id
     WHERE (u.role::text IN ('MANAGER','STAFF') OR c."userId" IS NOT NULL)
       AND (${userId??null}::uuid IS NULL OR u.id=${userId??null}::uuid)
       AND (u."isActive" OR c."userId" IS NOT NULL)
     GROUP BY u.id,u."displayName",u."isActive"
     ORDER BY u."displayName",u.id
   `;
   const totals=empty();
   for(const row of rows)for(const key of Object.keys(totals) as (keyof Counts)[])totals[key]+=row[key];
   return {from,to,generatedAt:now,totals,users:rows};
 }
}
