-- Protect accounting allocations against direct edits and legacy sync upserts.
CREATE FUNCTION protect_allocated_cheque() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM "cheque_invoice_allocations" WHERE "chequeId" = OLD."id") THEN
    IF TG_OP = 'DELETE' THEN
      RAISE EXCEPTION 'Allocated cheque cannot be deleted' USING ERRCODE = '23514';
    END IF;
    IF ROW(NEW."amount", NEW."companyId", NEW."bankAccountId", NEW."chequeNumber",
           NEW."chequeDate", NEW."dueDate", NEW."status", NEW."deletedAt", NEW."archivedAt")
       IS DISTINCT FROM
       ROW(OLD."amount", OLD."companyId", OLD."bankAccountId", OLD."chequeNumber",
           OLD."chequeDate", OLD."dueDate", OLD."status", OLD."deletedAt", OLD."archivedAt") THEN
      RAISE EXCEPTION 'Allocated cheque financial fields are protected; use accounting correction' USING ERRCODE = '23514';
    END IF;
  END IF;
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER protect_allocated_cheque_trigger
BEFORE UPDATE OR DELETE ON "cheques"
FOR EACH ROW EXECUTE FUNCTION protect_allocated_cheque();
