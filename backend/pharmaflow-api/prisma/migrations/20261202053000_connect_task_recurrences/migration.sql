CREATE TABLE "connect_task_recurrences" (
 "id" UUID PRIMARY KEY,
 "creatorId" UUID NOT NULL REFERENCES "app_users"("id") ON DELETE RESTRICT,
 "template" JSONB NOT NULL,
 "frequency" TEXT NOT NULL CHECK ("frequency" IN ('DAILY','WEEKLY','MONTHLY')),
 "weekdays" INTEGER[] NOT NULL,
 "monthDay" INTEGER CHECK ("monthDay" BETWEEN 1 AND 31),
 "firstDueAt" TIMESTAMP(3) NOT NULL,
 "nextDueAt" TIMESTAMP(3),
 "nextCreateAt" TIMESTAMP(3),
 "endAt" TIMESTAMP(3),
 "maxOccurrences" INTEGER CHECK ("maxOccurrences" BETWEEN 1 AND 10000),
 "generatedCount" INTEGER NOT NULL DEFAULT 0 CHECK ("generatedCount" >= 0),
 "stoppedAt" TIMESTAMP(3),
 "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
 "requestHash" VARCHAR(64) NOT NULL,
 CHECK (("nextDueAt" IS NULL)=("nextCreateAt" IS NULL))
);
CREATE INDEX "connect_task_recurrences_stoppedAt_nextCreateAt_idx" ON "connect_task_recurrences"("stoppedAt","nextCreateAt");
ALTER TABLE "connect_tasks" ADD COLUMN "recurrenceId" UUID REFERENCES "connect_task_recurrences"("id") ON DELETE RESTRICT ON UPDATE CASCADE, ADD COLUMN "occurrenceAt" TIMESTAMP(3);
ALTER TABLE "connect_tasks" ADD CONSTRAINT "connect_task_occurrence_pair_check" CHECK (("recurrenceId" IS NULL)=("occurrenceAt" IS NULL));
CREATE UNIQUE INDEX "connect_tasks_recurrenceId_occurrenceAt_key" ON "connect_tasks"("recurrenceId","occurrenceAt");
