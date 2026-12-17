BEGIN;

CREATE TABLE stores (
    store_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code text NOT NULL UNIQUE
);

CREATE TABLE users (
    user_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    store_id uuid NOT NULL REFERENCES stores,
    login text NOT NULL UNIQUE,
    password_hash text NOT NULL,
    role text NOT NULL CHECK (role IN ('manager','employee')),
    active boolean NOT NULL DEFAULT true,
    UNIQUE (store_id, user_id)
);

CREATE TABLE sessions (
    token_hash bytea PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES users,
    expires_at timestamptz NOT NULL,
    revoked_at timestamptz
);

CREATE TABLE forms (
    store_id uuid NOT NULL REFERENCES stores,
    form_key text NOT NULL CHECK (form_key IN ('dairy','produce')),
    title text NOT NULL,
    current_version bigint,
    PRIMARY KEY (store_id, form_key)
);

CREATE TABLE releases (
    release_id uuid PRIMARY KEY,
    store_id uuid NOT NULL,
    form_key text NOT NULL,
    version bigint NOT NULL CHECK (version > 0),
    snapshot jsonb NOT NULL,
    published_by uuid NOT NULL,
    published_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    draft_id uuid,
    restore_version bigint,
    reason text,
    fingerprint bytea NOT NULL,
    UNIQUE (store_id, form_key, version),
    UNIQUE (store_id, form_key, release_id),
    FOREIGN KEY (store_id, form_key) REFERENCES forms,
    FOREIGN KEY (store_id, published_by) REFERENCES users (store_id, user_id),
    FOREIGN KEY (store_id, form_key, restore_version) REFERENCES releases (store_id, form_key, version),
    CHECK ((draft_id IS NOT NULL AND restore_version IS NULL AND reason IS NULL) OR
           (draft_id IS NULL AND restore_version IS NOT NULL AND restore_version < version - 1
            AND reason IS NOT NULL AND length(btrim(reason)) > 0))
);

ALTER TABLE forms ADD FOREIGN KEY (store_id, form_key, current_version)
    REFERENCES releases (store_id, form_key, version);

CREATE TABLE inspections (
    inspection_id uuid PRIMARY KEY,
    store_id uuid NOT NULL,
    form_key text NOT NULL,
    delivery_ref text NOT NULL CHECK (delivery_ref ~ '^[A-Z0-9-]{1,32}$'),
    line_no integer NOT NULL CHECK (line_no BETWEEN 1 AND 9999),
    employee_id uuid NOT NULL,
    release_id uuid NOT NULL,
    status text NOT NULL DEFAULT 'in_progress' CHECK (status IN ('in_progress','completed')),
    started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    fingerprint bytea NOT NULL,
    UNIQUE (store_id, delivery_ref, line_no),
    FOREIGN KEY (store_id, employee_id) REFERENCES users (store_id, user_id),
    FOREIGN KEY (store_id, form_key, release_id) REFERENCES releases (store_id, form_key, release_id)
);

CREATE INDEX store_journal ON inspections (store_id, started_at DESC, inspection_id DESC);
CREATE INDEX employee_journal ON inspections (store_id, employee_id, started_at DESC, inspection_id DESC);

CREATE TABLE results (
    inspection_id uuid PRIMARY KEY REFERENCES inspections,
    answers jsonb NOT NULL,
    completed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    fingerprint bytea NOT NULL
);

COMMIT;
