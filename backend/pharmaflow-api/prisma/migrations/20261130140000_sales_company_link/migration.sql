ALTER TABLE "sales_invoices" ADD COLUMN "buyerCompanyId" UUID, ADD COLUMN "settlementMode" TEXT NOT NULL DEFAULT 'UNSPECIFIED';
ALTER TABLE "sales_invoices" ADD CONSTRAINT "sales_invoices_buyerCompanyId_fkey" FOREIGN KEY ("buyerCompanyId") REFERENCES "companies"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "sales_invoices" ADD CONSTRAINT "sales_invoices_settlementMode_check" CHECK ("settlementMode" IN ('UNSPECIFIED','CASH','CREDIT'));
