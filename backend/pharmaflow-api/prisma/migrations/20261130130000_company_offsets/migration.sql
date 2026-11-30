CREATE TABLE "company_offsets" (
 "id" UUID PRIMARY KEY,
 "companyId" UUID NOT NULL REFERENCES "companies"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
 "amount" DECIMAL(20,4) NOT NULL CHECK ("amount" > 0),
 "effectiveDate" DATE NOT NULL,
 "reference" TEXT NOT NULL,
 "description" TEXT NOT NULL,
 "requestHash" VARCHAR(64) NOT NULL,
 "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE UNIQUE INDEX "company_offsets_companyId_reference_key" ON "company_offsets"("companyId","reference");
CREATE INDEX "company_offsets_companyId_effectiveDate_idx" ON "company_offsets"("companyId","effectiveDate");
CREATE TABLE "invoice_offset_allocations" (
 "id" UUID PRIMARY KEY,
 "invoiceId" UUID NOT NULL REFERENCES "arsen_invoices"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
 "offsetId" UUID NOT NULL REFERENCES "company_offsets"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
 "amount" DECIMAL(20,4) NOT NULL CHECK ("amount" > 0)
);
CREATE UNIQUE INDEX "invoice_offset_allocations_invoiceId_offsetId_key" ON "invoice_offset_allocations"("invoiceId","offsetId");
CREATE INDEX "invoice_offset_allocations_offsetId_idx" ON "invoice_offset_allocations"("offsetId");
