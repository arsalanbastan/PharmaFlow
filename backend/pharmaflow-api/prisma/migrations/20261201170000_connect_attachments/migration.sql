CREATE TABLE "connect_attachments" (
 "messageId" UUID PRIMARY KEY REFERENCES "connect_messages"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
 "fileName" TEXT NOT NULL, "fileSize" INTEGER NOT NULL CHECK ("fileSize" BETWEEN 1 AND 5242880),
 "mimeType" TEXT NOT NULL, "storageKey" TEXT NOT NULL UNIQUE
);
ALTER TABLE "connect_messages" DROP CONSTRAINT "connect_messages_body_check";
ALTER TABLE "connect_messages" ADD CONSTRAINT "connect_messages_body_check" CHECK (char_length(btrim("body")) <= 10000);
