-- IMDb ratings for shows and episodes, imported by the imdb-ratings job from the IMDb non-commercial
-- datasets (https://datasets.imdbws.com). Only the titles Tipsarr cares about are kept, so the tables
-- stay a few MB; the raw downloads (tens of MB) are streamed and never stored.
CREATE TABLE imdb_shows (
    tmdb_id    BIGINT      NOT NULL PRIMARY KEY,
    tconst     VARCHAR(12) NOT NULL, -- the show's IMDb id ('' when TMDB has none as of checked_at)
    checked_at BIGINT      NOT NULL  -- when the TMDB mapping was resolved (unix)
);
CREATE TABLE imdb_ratings (
    tconst VARCHAR(12)       NOT NULL PRIMARY KEY,
    rating REAL              NOT NULL,
    votes  BIGINT            NOT NULL
);
CREATE TABLE imdb_episodes (
    tconst  VARCHAR(12) NOT NULL PRIMARY KEY,
    parent  VARCHAR(12) NOT NULL, -- the series tconst
    season  INT         NOT NULL,
    episode INT         NOT NULL
);
CREATE INDEX idx_imdb_episodes_parent ON imdb_episodes (parent, season, episode);