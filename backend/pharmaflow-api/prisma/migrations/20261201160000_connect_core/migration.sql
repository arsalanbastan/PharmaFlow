CREATE TABLE "connect_conversations" (
 "id" UUID PRIMARY KEY, "kind" TEXT NOT NULL, "title" TEXT,
 "systemKey" TEXT UNIQUE, "directKey" TEXT UNIQUE, "createdById" UUID,
 "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP, "archivedAt" TIMESTAMP(3),
 CHECK (("kind" = 'DIRECT' AND "directKey" IS NOT NULL AND "systemKey" IS NULL AND "title" IS NULL) OR
 ("kind" = 'GROUP' AND "directKey" IS NULL AND "title" IS NOT NULL))
);
CREATE TABLE "connect_members" (
 "conversationId" UUID NOT NULL REFERENCES "connect_conversations"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
 "userId" UUID NOT NULL REFERENCES "app_users"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
 "canSend" BOOLEAN NOT NULL DEFAULT true, "joinedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
 PRIMARY KEY ("conversationId","userId")
);
CREATE INDEX "connect_members_userId_idx" ON "connect_members"("userId");
CREATE TABLE "connect_messages" (
 "id" UUID PRIMARY KEY,
 "conversationId" UUID NOT NULL REFERENCES "connect_conversations"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
 "senderId" UUID NOT NULL REFERENCES "app_users"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
 "body" TEXT NOT NULL CHECK (char_length(btrim("body")) BETWEEN 1 AND 10000),
 "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX "connect_messages_conversationId_createdAt_id_idx" ON "connect_messages"("conversationId","createdAt","id");
