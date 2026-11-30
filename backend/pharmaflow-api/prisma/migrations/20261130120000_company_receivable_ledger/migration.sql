CREATE TABLE "company_receivable_entries" (
  "id" UUID NOT NULL PRIMARY KEY,
  "companyId" UUID NOT NULL REFERENCES "companies"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
  "kind" TEXT NOT NULL CHECK ("kind" IN ('RECEIVABLE','RECEIPT')),
  "amount" DECIMAL(20,4) NOT NULL CHECK ("amount" > 0),
  "effectiveDate" DATE NOT NULL,
  "reference" TEXT NOT NULL,
  "description" TEXT NOT NULL,
  "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE UNIQUE INDEX "company_receivable_entries_companyId_kind_reference_key" ON "company_receivable_entries"("companyId","kind","reference");
CREATE INDEX "company_receivable_entries_companyId_effectiveDate_idx" ON "company_receivable_entries"("companyId","effectiveDate");
