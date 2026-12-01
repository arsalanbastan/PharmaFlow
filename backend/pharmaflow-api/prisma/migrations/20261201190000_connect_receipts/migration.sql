CREATE TABLE "connect_read_receipts" (
 "messageId" UUID NOT NULL REFERENCES "connect_messages"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
 "userId" UUID NOT NULL REFERENCES "app_users"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
 "readAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
 PRIMARY KEY ("messageId","userId")
);
CREATE INDEX "connect_read_receipts_userId_messageId_idx" ON "connect_read_receipts"("userId","messageId");
