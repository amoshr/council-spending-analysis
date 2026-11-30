-- 03_create_audit_tables.sql
-- Run once on a new database, after 02_create_tables.sql.

-- Settings the checks and views use, kept in one place instead of typed into each query.
CREATE TABLE IF NOT EXISTS council.load_config (
    config_key    VARCHAR(50)  PRIMARY KEY,
    config_value  VARCHAR(50)  NOT NULL,
    note          VARCHAR(200)
);
INSERT INTO council.load_config VALUES
    ('period_start',        '2024-01-01', 'First date covered by the export'),
    ('period_end',          '2026-09-30', 'Last date covered by the export (not CURRENT_DATE)'),
    ('materiality_gbp',     '200000',     'Variance cells below this absolute GBP amount are not called out (about the 95th percentile of a cell gap produced by chance)'),
    ('min_rows_for_finding','30',         'Variance cells with fewer rows are too small to rank'),
    ('high_value_gbp',      '100000',     'Rows at or above this amount are flagged as high value')
ON CONFLICT (config_key) DO NOTHING;

-- Python's quality_summary.csv is loaded here, so SQL compares against the real Python counts.
DROP TABLE IF EXISTS council.stg_quality_summary;
CREATE TABLE council.stg_quality_summary (
    metric  VARCHAR(200) NOT NULL,
    value   VARCHAR(200)
);

CREATE TABLE IF NOT EXISTS council.load_audit (
    run_id                SERIAL        PRIMARY KEY,
    python_run_id         VARCHAR(40),
    source_filename       VARCHAR(200),          -- the RAW file name, from Python
    source_sha256         CHAR(64),              -- fingerprint of the raw file
    started_at            TIMESTAMP     NOT NULL DEFAULT clock_timestamp(),
    ended_at              TIMESTAMP,
    input_rows            INTEGER,
    accepted_rows         INTEGER,
    rejected_rows         INTEGER,
    review_rows           INTEGER,
    staged_rows           INTEGER,
    final_rows            INTEGER,
    final_recorded_gbp    DECIMAL(16,2),
    status                VARCHAR(20)   NOT NULL DEFAULT 'STARTED'   -- STARTED / FAILED / SUCCESS
);

CREATE TABLE IF NOT EXISTS council.validation_log (
    run_id       INTEGER      NOT NULL REFERENCES council.load_audit(run_id),
    check_name   VARCHAR(100) NOT NULL,
    expected     VARCHAR(60),
    actual       VARCHAR(60),
    failed_rows  INTEGER      NOT NULL,
    passed       BOOLEAN      NOT NULL,
    checked_at   TIMESTAMP    NOT NULL DEFAULT clock_timestamp()
);
