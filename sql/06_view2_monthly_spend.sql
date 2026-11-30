-- View 2: The Monthly Spend Movement View
-- Grain: month x council x department x spend_category (so service managers see category trends).
-- Rows rejected for invalid dates never reach fact_spend, so they cannot appear here.
-- Status rule (identical in Python, SQL and Power BI):
--   Recorded Spend = Paid + Approved + Pending + Under Review   (Cancelled excluded)
--   Paid Spend     = Paid
--   Pending Spend  = Approved + Pending + Under Review           (recorded, cash not yet paid)
--   Under Review and Cancelled values are also reported separately.
-- Technique: date-truncation grouping + conditional aggregation.
CREATE OR REPLACE VIEW council.vw_monthly_spend AS
SELECT DATE_TRUNC('month', transaction_date)::DATE                                                  AS spend_month,
       council_name, department, spend_category,
       SUM(CASE WHEN is_recorded = 1 THEN 1 ELSE 0 END)                                              AS recorded_rows,
       SUM(CASE WHEN is_recorded = 1 THEN actual_spend_gbp ELSE 0 END)                               AS recorded_spend_gbp,
       SUM(CASE WHEN payment_status = 'Paid' THEN actual_spend_gbp ELSE 0 END)                       AS paid_spend_gbp,
       SUM(CASE WHEN payment_status IN ('Approved','Pending','Under Review') THEN actual_spend_gbp ELSE 0 END) AS pending_spend_gbp,
       SUM(CASE WHEN payment_status = 'Under Review' THEN actual_spend_gbp ELSE 0 END)               AS under_review_gbp,
       SUM(CASE WHEN payment_status = 'Cancelled' THEN actual_spend_gbp ELSE 0 END)                  AS cancelled_gbp,
       SUM(CASE WHEN is_recorded = 1 THEN budget_amount_gbp ELSE 0 END)                              AS budget_gbp,
       SUM(CASE WHEN is_recorded = 1 AND high_value_flag = 1 THEN 1 ELSE 0 END)                      AS high_value_rows,
       SUM(CASE WHEN is_recorded = 1 AND high_value_flag = 1 THEN actual_spend_gbp ELSE 0 END)       AS high_value_spend_gbp
FROM council.fact_spend
GROUP BY 1, 2, 3, 4;
