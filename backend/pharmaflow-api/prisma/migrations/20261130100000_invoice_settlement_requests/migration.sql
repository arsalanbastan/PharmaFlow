CREATE TABLE "invoice_settlement_requests" (
    "id" UUID NOT NULL,
    "requestHash" VARCHAR(64) NOT NULL,
    "result" JSONB NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "invoice_settlement_requests_pkey" PRIMARY KEY ("id")
);
