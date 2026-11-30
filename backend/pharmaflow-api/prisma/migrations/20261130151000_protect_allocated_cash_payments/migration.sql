-- Preserve the accounting balance when a linked payment is edited via legacy sync.
CREATE FUNCTION protect_allocated_cash_payment() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM "cash_payment_invoice_allocations" WHERE "cashPaymentId" = OLD."id") THEN
    IF TG_OP = 'DELETE' THEN
      RAISE EXCEPTION 'Allocated cash payment cannot be deleted' USING ERRCODE = '23514';
    END IF;
    IF ROW(NEW."amount", NEW."companyId", NEW."bankAccountId", NEW."paymentDate",
           NEW."paymentMethod", NEW."trackingNumber", NEW."deletedAt", NEW."archivedAt")
       IS DISTINCT FROM
       ROW(OLD."amount", OLD."companyId", OLD."bankAccountId", OLD."paymentDate",
           OLD."paymentMethod", OLD."trackingNumber", OLD."deletedAt", OLD."archivedAt") THEN
      RAISE EXCEPTION 'Allocated cash payment financial fields are protected; use accounting correction' USING ERRCODE = '23514';
    END IF;
  END IF;
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER protect_allocated_cash_payment_trigger
BEFORE UPDATE OR DELETE ON "cash_payments"
FOR EACH ROW EXECUTE FUNCTION protect_allocated_cash_payment();
