import { Prisma } from '@prisma/client';

export const taskEvents = ['CONNECT_TASK_CREATED','CONNECT_TASK_REMINDER','CONNECT_TASK_OVERDUE','CONNECT_TASK_COMPLETED','CONNECT_TASK_APPROVED'] as const;
export type TaskEvent = typeof taskEvents[number];
export function isTaskEvent(value:string):value is TaskEvent {
  return (taskEvents as readonly string[]).includes(value);
}
type Task = Prisma.ConnectTaskGetPayload<{include:{assignments:true}}>;
export function taskRecipients(t:Task,event:TaskEvent):string[] {
  if(t.canceledAt)return [];
  const completed=t.assignments.filter(a=>a.completedAt!==null);
  const finished=t.completionMode==='ANY'?completed.length>0:completed.length===t.assignments.length;
  if(event==='CONNECT_TASK_COMPLETED')return finished?[t.creatorId]:[];
  if(event==='CONNECT_TASK_APPROVED')return t.approvedAt?completed.map(a=>a.userId):[];
  if(finished)return [];
  const pending=t.assignments.filter(a=>!a.completedAt).map(a=>a.userId);
  if(event==='CONNECT_TASK_OVERDUE')return [...new Set([...pending,t.creatorId])];
  return pending;
}
export async function enqueueTaskEvent(db:Pick<Prisma.TransactionClient,'pushOutbox'>,id:string,event:TaskEvent) {
  await db.pushOutbox.upsert({
    where:{eventType_aggregateId:{eventType:event,aggregateId:id}},
    create:{eventType:event,aggregateType:'CONNECT_TASK',aggregateId:id,targetRole:'CONNECT_TASK_RECIPIENTS',payload:{type:event}},
    update:{}
  });
}
// Enqueue only when due, so the existing outbox TTL never expires a future reminder.
export async function enqueueDueTaskEvents(db:Pick<Prisma.TransactionClient,'$executeRaw'>,now:Date) {
  await db.$executeRaw`
    INSERT INTO "push_outbox" ("id","eventType","aggregateType","aggregateId","targetRole","payload","status","attempts","nextAttemptAt","createdAt","updatedAt")
    SELECT gen_random_uuid(), e.kind, 'CONNECT_TASK',t.id,'CONNECT_TASK_RECIPIENTS',jsonb_build_object('type',e.kind),'PENDING',0,${now},${now},${now}
    FROM "connect_tasks" t
    CROSS JOIN LATERAL (
      SELECT CASE WHEN t."dueAt" <= ${now} THEN 'CONNECT_TASK_OVERDUE'
        WHEN t."reminderMinutes" IS NOT NULL AND t."dueAt" - t."reminderMinutes" * interval '1 minute' <= ${now} THEN 'CONNECT_TASK_REMINDER'
        ELSE NULL END AS kind
    ) e
    WHERE t."canceledAt" IS NULL AND e.kind IS NOT NULL
      AND EXISTS(SELECT 1 FROM "connect_task_assignments" a WHERE a."taskId"=t.id AND a."completedAt" IS NULL)
      AND (t."completionMode"='ALL' OR NOT EXISTS(SELECT 1 FROM "connect_task_assignments" a WHERE a."taskId"=t.id AND a."completedAt" IS NOT NULL))
      AND NOT EXISTS(SELECT 1 FROM "push_outbox" p WHERE p."eventType"=e.kind AND p."aggregateId"=t.id)
    ORDER BY t."dueAt",t.id LIMIT 100
    ON CONFLICT ("eventType","aggregateId") DO NOTHING
  `;
}
