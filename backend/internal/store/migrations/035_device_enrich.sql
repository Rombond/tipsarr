-- The app completes its alerts itself (title, poster, who) with details from this server: the relay is asked for the
-- format that lets it. 0 for apps that never said so.

ALTER TABLE devices ADD COLUMN enrich INT NOT NULL DEFAULT 0;
