-- View 3a: Supplier share of each council's Recorded Spend (one row per council x supplier; 'Not recorded' is its own group)
-- View 3 is split into three files (supplier share, procurement mix, funding mix) as the reviewer asked,
-- so each row's share is correct for its grain.
-- Technique: grouped aggregation against a council-level total in a derived table, NULLIF safe division.
-- Concentration is a review signal only - it needs contract and service context.
CREATE OR REPLACE VIEW council.vw_supplier_share AS
SELECT s.council_name, s.supplier_name, s.recorded_spend_gbp, s.transaction_count,
       ROUND(s.recorded_spend_gbp * 100 / NULLIF(t.council_recorded_gbp, 0), 2) AS share_of_council_pct,
       (s.supplier_name = 'Not recorded')                                         AS is_not_recorded
FROM (
    SELECT council_name, supplier_name,
           SUM(actual_spend_gbp) AS recorded_spend_gbp,
           COUNT(*)              AS transaction_count
    FROM council.fact_spend
    WHERE is_recorded = 1
    GROUP BY council_name, supplier_name
) AS s
JOIN (
    SELECT council_name, SUM(actual_spend_gbp) AS council_recorded_gbp
    FROM council.fact_spend
    WHERE is_recorded = 1
    GROUP BY council_name
) AS t ON t.council_name = s.council_name;
