CREATE TABLE IF NOT EXISTS events (
    id          SERIAL PRIMARY KEY,
    title       TEXT        NOT NULL,
    description TEXT        NOT NULL DEFAULT '',
    venue       TEXT        NOT NULL,
    starts_at   TIMESTAMPTZ NOT NULL,
    capacity    INTEGER     NOT NULL CHECK (capacity > 0)
);

CREATE TABLE IF NOT EXISTS registrations (
    id         SERIAL PRIMARY KEY,
    event_id   INTEGER     NOT NULL REFERENCES events(id) ON DELETE CASCADE,
    name       TEXT        NOT NULL,
    email      TEXT        NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (event_id, email)
);
