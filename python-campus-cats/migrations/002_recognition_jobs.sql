CREATE TABLE recognition_jobs (
    user_id BIGINT NOT NULL REFERENCES actors,
    id TEXT NOT NULL CHECK (id ~ '^cats-[0-9a-f]{32}$'),
    state TEXT NOT NULL CHECK (state IN ('queued','running','done','failed')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    lease_until TIMESTAMPTZ,
    lease_token UUID,
    photo BYTEA,
    result JSONB,
    PRIMARY KEY(user_id, id),
    CHECK ((state IN ('queued','running')) = (photo IS NOT NULL)),
    CHECK ((state = 'running') = (lease_until IS NOT NULL AND lease_token IS NOT NULL))
);
CREATE INDEX recognition_jobs_by_time ON recognition_jobs(created_at);
CREATE INDEX recognition_jobs_by_account ON recognition_jobs(user_id, created_at DESC);
