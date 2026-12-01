CREATE TABLE "connect_tasks" (
 "id" UUID PRIMARY KEY,
 "creatorId" UUID NOT NULL REFERENCES "app_users"("id") ON DELETE RESTRICT,
 "title" TEXT NOT NULL CHECK (char_length(btrim("title")) BETWEEN 1 AND 160),
 "description" TEXT NOT NULL CHECK (char_length("description") <= 10000),
 "dueAt" TIMESTAMP(3) NOT NULL,
 "priority" TEXT NOT NULL CHECK ("priority" IN ('NORMAL','IMPORTANT','URGENT')),
 "completionMode" TEXT NOT NULL CHECK ("completionMode" IN ('ANY','ALL')),
 "requiresApproval" BOOLEAN NOT NULL,
 "reminderMinutes" INTEGER CHECK ("reminderMinutes" IN (15,60,1440)),
 "requestHash" VARCHAR(64) NOT NULL,
 "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
 "canceledAt" TIMESTAMP(3),
 "approvedAt" TIMESTAMP(3),
 "approvedById" UUID REFERENCES "app_users"("id") ON DELETE RESTRICT,
 CHECK (("approvedAt" IS NULL) = ("approvedById" IS NULL))
);
CREATE INDEX "connect_tasks_dueAt_idx" ON "connect_tasks"("dueAt");
CREATE INDEX "connect_tasks_creatorId_createdAt_idx" ON "connect_tasks"("creatorId","createdAt");
CREATE TABLE "connect_task_assignments" (
 "taskId" UUID NOT NULL REFERENCES "connect_tasks"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
 "userId" UUID NOT NULL REFERENCES "app_users"("id") ON DELETE RESTRICT,
 "displayName" TEXT NOT NULL,
 "completedAt" TIMESTAMP(3),
 "completionNote" TEXT,
 PRIMARY KEY ("taskId","userId")
);
CREATE INDEX "connect_task_assignments_userId_completedAt_idx" ON "connect_task_assignments"("userId","completedAt");
