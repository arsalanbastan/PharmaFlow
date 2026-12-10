-- Local integration-test schema; not an application migration.
BEGIN;
DO $$ BEGIN IF current_database() <> 'pharmaflow_writer_queue_test' THEN RAISE EXCEPTION 'UNSAFE_DATABASE_TARGET'; END IF; END $$;
CREATE SCHEMA IF NOT EXISTS writer_queue_v1;
CREATE TABLE IF NOT EXISTS writer_queue_v1.job (
 id uuid PRIMARY KEY, device text NOT NULL CHECK(length(device) BETWEEN 1 AND 200), actor text NOT NULL CHECK(length(actor) BETWEEN 1 AND 200),
 payload jsonb NOT NULL CHECK(jsonb_typeof(payload)='object'),
 state text NOT NULL DEFAULT 'QUEUED' CHECK(state IN ('QUEUED','LEASED','APPLIED','REVIEW')),
 lease uuid, lease_until timestamptz, attempts integer NOT NULL DEFAULT 0 CHECK(attempts>=0),
 result text CHECK(result IN ('APPLIED','ALREADY_APPLIED','BLOCKED','UNKNOWN')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK ((state='LEASED') = (lease IS NOT NULL AND lease_until IS NOT NULL)),
 CHECK ((state IN ('APPLIED','REVIEW')) = (result IS NOT NULL))
);
CREATE TABLE IF NOT EXISTS writer_queue_v1.proposal_use (
 proposal_id text PRIMARY KEY CHECK(length(proposal_id) BETWEEN 1 AND 200), job_id uuid NOT NULL REFERENCES writer_queue_v1.job(id)
);
CREATE INDEX IF NOT EXISTS writer_job_claim_idx ON writer_queue_v1.job(device,state,created_at,id);
-- Only a future trusted backend adapter may call enqueue; never expose directly to clients.
CREATE OR REPLACE FUNCTION writer_queue_v1.enqueue(p_id uuid,p_device text,p_actor text,p_payload jsonb,p_proposals text[]) RETURNS uuid
LANGUAGE plpgsql AS $$
DECLARE existing writer_queue_v1.job%ROWTYPE;
BEGIN
 IF current_database() <> 'pharmaflow_writer_queue_test' THEN RAISE EXCEPTION 'UNSAFE_DATABASE_TARGET'; END IF;
 IF p_payload->>'requestId' IS DISTINCT FROM p_id::text OR jsonb_typeof(p_payload->'changes') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'INVALID_PAYLOAD'; END IF;
 IF cardinality(p_proposals) IS NULL OR cardinality(p_proposals) NOT BETWEEN 1 AND 1000 OR jsonb_array_length(p_payload->'changes') <> cardinality(p_proposals) OR array_position(p_proposals,NULL) IS NOT NULL OR (SELECT count(DISTINCT x) FROM unnest(p_proposals) x) <> cardinality(p_proposals) THEN RAISE EXCEPTION 'INVALID_BATCH'; END IF;
 -- Serialize same-ID submissions; proposal uniqueness handles overlapping jobs.
 PERFORM pg_advisory_xact_lock(hashtextextended(p_id::text,0));
 SELECT * INTO existing FROM writer_queue_v1.job WHERE id=p_id;
 IF FOUND THEN
  IF existing.device IS DISTINCT FROM p_device OR existing.actor IS DISTINCT FROM p_actor OR existing.payload IS DISTINCT FROM p_payload OR (SELECT array_agg(proposal_id ORDER BY proposal_id) FROM writer_queue_v1.proposal_use WHERE job_id=p_id) IS DISTINCT FROM (SELECT array_agg(x ORDER BY x) FROM unnest(p_proposals) x) THEN RAISE EXCEPTION 'REQUEST_ID_CONFLICT'; END IF;
  RETURN p_id;
 END IF;
 INSERT INTO writer_queue_v1.job(id,device,actor,payload) VALUES(p_id,p_device,p_actor,p_payload);
 INSERT INTO writer_queue_v1.proposal_use(proposal_id,job_id) SELECT x,p_id FROM unnest(p_proposals) x ORDER BY x;
 RETURN p_id;
END $$;
CREATE OR REPLACE FUNCTION writer_queue_v1.claim(p_device text,p_lease uuid) RETURNS SETOF writer_queue_v1.job LANGUAGE sql AS $$
 WITH candidate AS (SELECT id FROM writer_queue_v1.job WHERE current_database()='pharmaflow_writer_queue_test' AND device=p_device AND (state='QUEUED' OR (state='LEASED' AND lease_until<=clock_timestamp())) ORDER BY created_at,id FOR UPDATE SKIP LOCKED LIMIT 1)
 UPDATE writer_queue_v1.job j SET state='LEASED',lease=p_lease,lease_until=clock_timestamp()+interval '120 seconds',attempts=j.attempts+1 FROM candidate c WHERE j.id=c.id RETURNING j.*;
$$;
CREATE OR REPLACE FUNCTION writer_queue_v1.complete(p_id uuid,p_device text,p_lease uuid,p_result text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE s text;
BEGIN
 IF p_result IS NULL OR p_result NOT IN ('APPLIED','ALREADY_APPLIED','BLOCKED','UNKNOWN') THEN RAISE EXCEPTION 'INVALID_RESULT'; END IF;
 UPDATE writer_queue_v1.job SET state=CASE WHEN p_result IN ('APPLIED','ALREADY_APPLIED') THEN 'APPLIED' ELSE 'REVIEW' END,result=p_result,lease=NULL,lease_until=NULL WHERE current_database()='pharmaflow_writer_queue_test' AND id=p_id AND device=p_device AND state='LEASED' AND lease=p_lease AND lease_until>clock_timestamp() RETURNING state INTO s;
 IF NOT FOUND THEN RAISE EXCEPTION 'INVALID_LEASE'; END IF;
 RETURN s;
END $$;
REVOKE ALL ON SCHEMA writer_queue_v1 FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA writer_queue_v1 FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA writer_queue_v1 FROM PUBLIC;
COMMIT;