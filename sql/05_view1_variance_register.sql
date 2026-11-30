-- View 1: The "Spend vs Budget" Variance Register
-- Grain: council x department x spend_category, Recorded rows only (status inclusion rule).
-- Ranked by ABSOLUTE GBP variance for the Finance Director. A cell is "material" only if it passes
-- BOTH the GBP threshold and the minimum row count in council.load_config (small cells swing by chance).
-- Technique: conditional aggregation on the inclusion flag, NULLIF safe division, RANK()
-- (RANK is the one window function the brief allows, in this view).
CREATE OR REPLACE VIEW council.vw_variance_register AS
SELECT v.council_name, v.department, v.spend_category,
       v.recorded_spend_gbp, v.budget_gbp,
       v.recorded_spend_gbp - v.budget_gbp                                            AS variance_gbp,
       ABS(v.recorded_spend_gbp - v.budget_gbp)                                       AS abs_variance_gbp,
       ROUND((v.recorded_spend_gbp - v.budget_gbp) * 100 / NULLIF(v.budget_gbp, 0), 2) AS variance_pct,
       CASE WHEN v.recorded_spend_gbp > v.budget_gbp THEN 'Overspend' ELSE 'Underspend' END AS direction,
       v.transaction_count,
       (ABS(v.recorded_spend_gbp - v.budget_gbp) >= c.materiality_gbp
        AND v.transaction_count >= c.min_rows)                                        AS is_material,
       RANK() OVER (ORDER BY ABS(v.recorded_spend_gbp - v.budget_gbp) DESC)           AS abs_variance_rank
FROM (
    SELECT council_name, department, spend_category,
           SUM(CASE WHEN is_recorded = 1 THEN actual_spend_gbp  ELSE 0 END) AS recorded_spend_gbp,
           SUM(CASE WHEN is_recorded = 1 THEN budget_amount_gbp ELSE 0 END) AS budget_gbp,
           SUM(CASE WHEN is_recorded = 1 THEN 1 ELSE 0 END)                 AS transaction_count
    FROM council.fact_spend
    GROUP BY council_name, department, spend_category
) AS v
CROSS JOIN (
    SELECT MAX(CASE WHEN config_key = 'materiality_gbp'      THEN config_value END)::DECIMAL AS materiality_gbp,
           MAX(CASE WHEN config_key = 'min_rows_for_finding' THEN config_value END)::INTEGER AS min_rows
    FROM council.load_config
) AS c;
