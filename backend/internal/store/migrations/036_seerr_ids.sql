-- Integer ids for the Seerr-compatible API: its clients read the ids of requests, people, issues and comments as
-- integers, ours are strings. A number is given the first time an id is shown and is never reused.
CREATE TABLE seerr_ids (
    num  BIGINT       NOT NULL PRIMARY KEY,
    kind VARCHAR(16)  NOT NULL,
    ref  VARCHAR(64)  NOT NULL
);
CREATE UNIQUE INDEX idx_seerr_ids_ref ON seerr_ids (kind, ref);
