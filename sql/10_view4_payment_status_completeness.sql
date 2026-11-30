-- View 4: The Payment Status & Data Completeness View (one row per council, for Governance)
-- Count, value and share of total value for each of the five statuses (pivoted across columns),
-- plus completeness: missing-supplier rate, and the rejected and review row counts from the latest
-- successful load audit (load-level counts, the same on every row).
-- Technique: conditional aggregation pivoting statuses, COUNT() and conditional SUM() for percentages.
CREATE OR REPLACE VIEW council.vw_payment_status_completeness AS
SELECT f.council_name,
       COUNT(*)                                                                         AS transactions,
       SUM(f.actual_spend_gbp)                                                          AS total_value_gbp,
       SUM(CASE WHEN f.payment_status = 'Paid'         THEN 1 ELSE 0 END)               AS paid_count,
       SUM(CASE WHEN f.payment_status = 'Paid'         THEN f.actual_spend_gbp ELSE 0 END) AS paid_value_gbp,
       ROUND(SUM(CASE WHEN f.payment_status = 'Paid'         THEN f.actual_spend_gbp ELSE 0 END) * 100 / NULLIF(SUM(f.actual_spend_gbp), 0), 2) AS paid_value_pct,
       SUM(CASE WHEN f.payment_status = 'Approved'     THEN 1 ELSE 0 END)               AS approved_count,
       SUM(CASE WHEN f.payment_status = 'Approved'     THEN f.actual_spend_gbp ELSE 0 END) AS approved_value_gbp,
       ROUND(SUM(CASE WHEN f.payment_status = 'Approved'     THEN f.actual_spend_gbp ELSE 0 END) * 100 / NULLIF(SUM(f.actual_spend_gbp), 0), 2) AS approved_value_pct,
       SUM(CASE WHEN f.payment_status = 'Pending'      THEN 1 ELSE 0 END)               AS pending_count,
       SUM(CASE WHEN f.payment_status = 'Pending'      THEN f.actual_spend_gbp ELSE 0 END) AS pending_value_gbp,
       ROUND(SUM(CASE WHEN f.payment_status = 'Pending'      THEN f.actual_spend_gbp ELSE 0 END) * 100 / NULLIF(SUM(f.actual_spend_gbp), 0), 2) AS pending_value_pct,
       SUM(CASE WHEN f.payment_status = 'Under Review' THEN 1 ELSE 0 END)               AS under_review_count,
       SUM(CASE WHEN f.payment_status = 'Under Review' THEN f.actual_spend_gbp ELSE 0 END) AS under_review_value_gbp,
       ROUND(SUM(CASE WHEN f.payment_status = 'Under Review' THEN f.actual_spend_gbp ELSE 0 END) * 100 / NULLIF(SUM(f.actual_spend_gbp), 0), 2) AS under_review_value_pct,
       SUM(CASE WHEN f.payment_status = 'Cancelled'    THEN 1 ELSE 0 END)               AS cancelled_count,
       SUM(CASE WHEN f.payment_status = 'Cancelled'    THEN f.actual_spend_gbp ELSE 0 END) AS cancelled_value_gbp,
       ROUND(SUM(CASE WHEN f.payment_status = 'Cancelled'    THEN f.actual_spend_gbp ELSE 0 END) * 100 / NULLIF(SUM(f.actual_spend_gbp), 0), 2) AS cancelled_value_pct,
       SUM(f.missing_supplier_flag)                                                     AS missing_supplier_rows,
       ROUND(SUM(f.missing_supplier_flag) * 100.0 / NULLIF(COUNT(*), 0), 2)             AS missing_supplier_pct,
       MAX(a.rejected_rows)                                                             AS load_rejected_rows,
       MAX(a.review_rows)                                                               AS load_review_rows,
       MAX(a.run_id)                                                                    AS load_run_id
FROM council.fact_spend AS f
CROSS JOIN (
    SELECT run_id, rejected_rows, review_rows
    FROM council.load_audit
    WHERE run_id = (SELECT MAX(run_id) FROM council.load_audit WHERE status = 'SUCCESS')
) AS a
GROUP BY f.council_name;
