CREATE TABLE "company_opening_adjustments" (
  "id" UUID NOT NULL PRIMARY KEY,
  "companyId" UUID NOT NULL REFERENCES "companies"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
  "effectiveDate" DATE NOT NULL,
  "amount" DECIMAL(20,4) NOT NULL CHECK ("amount" <> 0),
  "reason" TEXT NOT NULL CHECK (length(trim("reason")) > 0),
  "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX "company_opening_adjustments_companyId_effectiveDate_idx" ON "company_opening_adjustments"("companyId","effectiveDate");
