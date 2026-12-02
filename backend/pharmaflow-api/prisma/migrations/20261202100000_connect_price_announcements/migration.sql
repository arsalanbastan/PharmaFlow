ALTER TABLE "connect_messages" ADD COLUMN "priceIncreaseId" UUID REFERENCES "price_increases"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
CREATE UNIQUE INDEX "connect_messages_priceIncreaseId_key" ON "connect_messages"("priceIncreaseId");
