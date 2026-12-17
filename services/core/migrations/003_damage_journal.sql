-- Each receipt belongs to a result, a matching store and a manager in that store.
-- Existing releases and employee results stay immutable.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE UNIQUE INDEX IF NOT EXISTS inspection_store_row
    ON inspections (store_id, inspection_id);

CREATE TABLE IF NOT EXISTS inspection_acknowledgements (
    inspection_id uuid PRIMARY KEY REFERENCES results (inspection_id),
    store_id uuid NOT NULL,
    acknowledged_by uuid NOT NULL,
    acknowledged_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    FOREIGN KEY (store_id, inspection_id) REFERENCES inspections (store_id, inspection_id),
    FOREIGN KEY (store_id, acknowledged_by) REFERENCES users (store_id, user_id)
);

CREATE INDEX IF NOT EXISTS damaged_results
    ON results (inspection_id) WHERE answers @> '{"damaged":true}'::jsonb;
COMMIT;
