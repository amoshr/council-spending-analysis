-- 04_validate_and_promote.sql
-- Before running: load processed/clean_council_spend.csv into council.stg_spend
-- and processed/quality_summary.csv into council.stg_quality_summary
-- (python/02_load_to_postgres.py does both, or use pgAdmin Import/Export with header on).
--
-- This file only CREATES the procedure. Then run 04b_run_load.sql ON ITS OWN
-- (the procedure commits in steps, so it cannot run inside a multi-statement script).
--
-- How it protects the data:
--   * Every expected count is READ from Python's quality summary - nothing is typed in by hand,
--     so a check fails if staging and Python disagree.
--   * The audit row is committed FIRST, in its own transaction. If the run crashes later,
--     the audit row stays as STARTED, so the failure is still on record.
--   * Promotion (truncate + insert) is one transaction: all rows or none.
--   * Running it twice gives two audit rows with the same final counts (full refresh, no duplicates).

CREATE OR REPLACE PROCEDURE council.validate_and_promote()
LANGUAGE plpgsql
AS $$
DECLARE
    v_run_id        INTEGER;
    v_py_run_id     VARCHAR(40);
    v_source_file   VARCHAR(200);
    v_source_sha    CHAR(64);
    v_input         INTEGER;
    v_accepted      INTEGER;
    v_rejected      INTEGER;
    v_review        INTEGER;
    v_py_recorded   DECIMAL(16,2);
    v_py_reconciled BOOLEAN;
    v_period_start  DATE;
    v_period_end    DATE;
    v_staged        INTEGER;
    v_stg_recorded  DECIMAL(16,2);
    v_final         INTEGER;
    v_final_rec     DECIMAL(16,2);
    v_failed        INTEGER;
BEGIN
    -- 1. Read Python's run results (fails loudly if the summary was not loaded)
    SELECT MAX(value) FILTER (WHERE metric = 'run_id'),
           MAX(value) FILTER (WHERE metric = 'source_filename'),
           MAX(value) FILTER (WHERE metric = 'source_sha256'),
           MAX(value) FILTER (WHERE metric = 'source_rows')::INTEGER,
           MAX(value) FILTER (WHERE metric = 'accepted_rows')::INTEGER,
           MAX(value) FILTER (WHERE metric = 'rejected_rows')::INTEGER,
           MAX(value) FILTER (WHERE metric = 'review_rows')::INTEGER,
           MAX(value) FILTER (WHERE metric = 'recorded_spend_gbp')::DECIMAL(16,2),
           MAX(value) FILTER (WHERE metric = 'reconciled')::BOOLEAN
    INTO v_py_run_id, v_source_file, v_source_sha, v_input, v_accepted,
         v_rejected, v_review, v_py_recorded, v_py_reconciled
    FROM council.stg_quality_summary;

    IF v_py_run_id IS NULL OR v_input IS NULL OR v_accepted IS NULL THEN
        RAISE EXCEPTION 'quality_summary.csv is not loaded into council.stg_quality_summary - stop';
    END IF;

    SELECT MAX(config_value) FILTER (WHERE config_key = 'period_start')::DATE,
           MAX(config_value) FILTER (WHERE config_key = 'period_end')::DATE
    INTO v_period_start, v_period_end
    FROM council.load_config;

    -- 2. Open the audit row and COMMIT it straight away
    INSERT INTO council.load_audit (python_run_id, source_filename, source_sha256,
                                    input_rows, accepted_rows, rejected_rows, review_rows)
    VALUES (v_py_run_id, v_source_file, v_source_sha, v_input, v_accepted, v_rejected, v_review)
    RETURNING run_id INTO v_run_id;
    COMMIT;

    -- 3. Validation checks: expected values come from Python, actual values from staging
    SELECT COUNT(*),
           COALESCE(SUM(CASE WHEN is_recorded = 1 THEN actual_spend_gbp END), 0)
    INTO v_staged, v_stg_recorded
    FROM council.stg_spend;

    INSERT INTO council.validation_log (run_id, check_name, expected, actual, failed_rows, passed)
    SELECT v_run_id, check_name, expected, actual, failed_rows, failed_rows = 0
    FROM (
        SELECT 'staged_rows_match_python' AS check_name,
               v_accepted::TEXT AS expected, v_staged::TEXT AS actual,
               ABS(v_staged - v_accepted) AS failed_rows
        UNION ALL
        SELECT 'python_rows_reconcile_to_source',
               v_input::TEXT, (v_accepted + v_rejected + v_review)::TEXT,
               ABS(v_accepted + v_rejected + v_review - v_input)
        UNION ALL
        SELECT 'python_reported_reconciled', 'true', v_py_reconciled::TEXT,
               CASE WHEN v_py_reconciled THEN 0 ELSE 1 END
        UNION ALL
        SELECT 'staged_recorded_spend_matches_python',
               v_py_recorded::TEXT, v_stg_recorded::TEXT,
               CASE WHEN v_stg_recorded = v_py_recorded THEN 0 ELSE 1 END
        UNION ALL
        SELECT 'duplicate_transaction_id', '0', NULL,
               (SELECT COUNT(*) - COUNT(DISTINCT transaction_id) FROM council.stg_spend)::INTEGER
        UNION ALL
        SELECT 'null_required_fields', '0', NULL,
               (SELECT COUNT(*) FROM council.stg_spend
                WHERE transaction_id IS NULL OR transaction_date IS NULL OR supplier_name IS NULL
                   OR council_name IS NULL OR department IS NULL OR currency IS NULL)::INTEGER
        UNION ALL
        SELECT 'negative_spend', '0', NULL,
               (SELECT COUNT(*) FROM council.stg_spend WHERE actual_spend_gbp < 0)::INTEGER
        UNION ALL
        SELECT 'budget_not_positive', '0', NULL,
               (SELECT COUNT(*) FROM council.stg_spend WHERE budget_amount_gbp <= 0)::INTEGER
        UNION ALL
        SELECT 'non_gbp_currency', '0', NULL,
               (SELECT COUNT(*) FROM council.stg_spend WHERE currency <> 'GBP')::INTEGER
        UNION ALL
        SELECT 'invalid_payment_status', '0', NULL,
               (SELECT COUNT(*) FROM council.stg_spend
                WHERE payment_status NOT IN ('Paid','Approved','Pending','Under Review','Cancelled'))::INTEGER
        UNION ALL
        SELECT 'date_outside_export_period',
               v_period_start::TEXT || ' to ' || v_period_end::TEXT, NULL,
               (SELECT COUNT(*) FROM council.stg_spend
                WHERE transaction_date < v_period_start OR transaction_date > v_period_end)::INTEGER
        UNION ALL
        SELECT 'is_recorded_rule_mismatch', '0', NULL,
               (SELECT COUNT(*) FROM council.stg_spend
                WHERE is_recorded <> CASE WHEN payment_status = 'Cancelled' THEN 0 ELSE 1 END)::INTEGER
    ) AS checks;

    SELECT COUNT(*) INTO v_failed
    FROM council.validation_log
    WHERE run_id = v_run_id AND passed = FALSE;

    IF v_failed > 0 THEN
        UPDATE council.load_audit
        SET staged_rows = v_staged, final_rows = 0, ended_at = clock_timestamp(), status = 'FAILED'
        WHERE run_id = v_run_id;
        COMMIT;
        RAISE NOTICE 'Run %: % check(s) failed - promotion blocked, final table unchanged', v_run_id, v_failed;
        RETURN;
    END IF;
    COMMIT;   -- keep the passed checks on record before promotion starts

    -- 4. Promote in one transaction (full refresh)
    TRUNCATE council.fact_spend;

    INSERT INTO council.fact_spend (
        transaction_id, transaction_date, council_name, department, spend_category,
        supplier_name, description, actual_spend_gbp, budget_amount_gbp, spend_type,
        payment_status, procurement_method, funding_source, currency,
        missing_supplier_flag, is_recorded, variance_gbp, variance_pct,
        recorded_spend_gbp, supplier_share_of_council_pct, high_value_flag)
    SELECT
        transaction_id, transaction_date, council_name, department, spend_category,
        supplier_name, description, actual_spend_gbp, budget_amount_gbp, spend_type,
        payment_status, procurement_method, funding_source, currency,
        missing_supplier_flag, is_recorded, variance_gbp, variance_pct,
        recorded_spend_gbp, supplier_share_of_council_pct, high_value_flag
    FROM council.stg_spend;

    SELECT COUNT(*), SUM(CASE WHEN is_recorded = 1 THEN actual_spend_gbp END)
    INTO v_final, v_final_rec
    FROM council.fact_spend;

    UPDATE council.load_audit
    SET staged_rows = v_staged, final_rows = v_final, final_recorded_gbp = v_final_rec,
        ended_at = clock_timestamp(), status = 'SUCCESS'
    WHERE run_id = v_run_id;
    COMMIT;

    RAISE NOTICE 'Run %: all checks passed, % rows promoted (Python run %)', v_run_id, v_final, v_py_run_id;
END;
$$;
