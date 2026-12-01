ALTER TABLE "connect_messages" ADD COLUMN "replyToId" UUID, ADD COLUMN "editedAt" TIMESTAMP(3), ADD COLUMN "deletedAt" TIMESTAMP(3), ADD COLUMN "forwarded" BOOLEAN NOT NULL DEFAULT false;
CREATE TABLE "connect_reactions" ("messageId" UUID NOT NULL REFERENCES "connect_messages"("id") ON DELETE RESTRICT ON UPDATE CASCADE, "userId" UUID NOT NULL REFERENCES "app_users"("id") ON DELETE RESTRICT, "emoji" TEXT NOT NULL, PRIMARY KEY ("messageId","userId"));
ALTER TABLE "connect_conversations" ADD COLUMN "revision" INTEGER NOT NULL DEFAULT 0;
