-- 11_evidence_queries.sql - screenshots for the documentation/evidence folder

-- A. Every load run (a rerun should show a second SUCCESS row with identical counts)
SELECT run_id, python_run_id, source_filename, input_rows, accepted_rows, rejected_rows,
       review_rows, staged_rows, final_rows, final_recorded_gbp, status
FROM council.load_audit
ORDER BY run_id;

-- B. Checks for the latest run - expected (from Python) vs actual (from staging)
SELECT check_name, expected, actual, failed_rows, passed
FROM council.validation_log
WHERE run_id = (SELECT MAX(run_id) FROM council.load_audit)
ORDER BY check_name;

-- C. Recorded Spend reconciles across views (all should equal Python's recorded_spend_gbp)
SELECT 'fact_spend' AS source, SUM(actual_spend_gbp) FILTER (WHERE is_recorded = 1) AS recorded_gbp FROM council.fact_spend
UNION ALL SELECT 'vw_variance_register', SUM(recorded_spend_gbp) FROM council.vw_variance_register
UNION ALL SELECT 'vw_monthly_spend',     SUM(recorded_spend_gbp) FROM council.vw_monthly_spend
UNION ALL SELECT 'vw_supplier_share',    SUM(recorded_spend_gbp) FROM council.vw_supplier_share
UNION ALL SELECT 'vw_procurement_mix',   SUM(recorded_spend_gbp) FROM council.vw_procurement_mix
UNION ALL SELECT 'vw_funding_mix',       SUM(recorded_spend_gbp) FROM council.vw_funding_mix
UNION ALL SELECT 'python quality_summary', value::DECIMAL FROM council.stg_quality_summary WHERE metric = 'recorded_spend_gbp';

-- D. View 4: statuses and completeness per council (the five status shares add to 100%)
SELECT council_name, transactions, paid_value_pct, approved_value_pct, pending_value_pct,
       under_review_value_pct, cancelled_value_pct, missing_supplier_pct, load_rejected_rows, load_review_rows
FROM council.vw_payment_status_completeness
ORDER BY council_name;
