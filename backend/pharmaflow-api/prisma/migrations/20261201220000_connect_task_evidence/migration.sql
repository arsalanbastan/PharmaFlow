ALTER TABLE "connect_tasks" ADD COLUMN "requiresEvidence" BOOLEAN NOT NULL DEFAULT false, ADD COLUMN "revision" INTEGER NOT NULL DEFAULT 0;
ALTER TABLE "connect_task_assignments" ADD COLUMN "evidenceFileName" TEXT, ADD COLUMN "evidenceFileSize" INTEGER, ADD COLUMN "evidenceStorageKey" TEXT;
ALTER TABLE "connect_task_assignments" ADD CONSTRAINT "connect_task_evidence_check" CHECK (
 ("evidenceFileName" IS NULL AND "evidenceFileSize" IS NULL AND "evidenceStorageKey" IS NULL) OR
 ("evidenceFileName" IS NOT NULL AND "evidenceFileSize" BETWEEN 1 AND 5242880 AND "evidenceStorageKey" IS NOT NULL AND "completedAt" IS NOT NULL)
);
