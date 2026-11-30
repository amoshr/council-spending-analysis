# Insight Readout

**Scope:** 49,570 accepted transactions, six fictional councils, 1 Jan 2024 – 26 Sep 2026.
**Rules (identical in Python, SQL and Power BI):**
- **Recorded Spend** = Paid + Approved + Pending + Under Review (Cancelled excluded).
- **Pending Spend** = Approved + Pending + Under Review, i.e. recorded but **not yet paid**. Under Review is also reported on its own.
**Reminder:** all data is synthetic. These findings point to **areas for finance review and data-quality improvement**; they are not evidence of non-compliance or wrongdoing.

---

## 1. Every council is under budget in total – but no single cell gap is proven to be more than chance

- Recorded spend **£494.7M** against budget **£518.6M**: **£23.9M (4.6%) underspent**.
- All six councils are under budget in total: Northbridge −5.6% (−£5.0M), Greenvale −5.1% (−£4.3M), Rivermouth lowest at −3.6%.
- This is a total, not a row pattern: **42.3% of recorded rows are over their own budget**.
- **Variance register (View 1)** is ranked by absolute £ variance and only calls a cell "material" if it is at least **£200k** and has at least **30 rows** (settings in `council.load_config`). 30 of 486 cells pass; only one of them is an overspend.
- Largest gap: **Greenvale – Housing – Grants, −£447k (−19.5%, 87 rows)**. Largest overspend: **Northbridge – Adult Social Care – Maintenance, +£230k (+17.7%, 84 rows)**.
- **Chance check:** I shuffled each row's actual ÷ budget ratio across all rows 500 times. The largest cell gap produced by chance alone was typically about **£361k**, and was at least as big as Greenvale's £447k in **7% of shuffles**. So Greenvale Housing Grants is worth a look, but it is **not strong evidence** of a real problem on its own; a ±17–20% swing in an ~85-row cell is normal noise.

**Recommendation:** Finance review the material cells in View 1 by absolute £, starting with Greenvale Housing, and treat the council-wide 4.6% underspend as the main finding.
**Limitations:** Budget is held per transaction, not as an annual departmental budget, so underspend may reflect how budgets were allocated rather than real savings. Underspend is not automatically good – it can mean services or grants were not delivered.
**Follow-up questions:** Were Greenvale's housing grants delayed or cancelled? Are budgets re-profiled during the year?

## 2. Almost three-quarters of recorded spend is not yet paid

- **Pending Spend £365.1M (73.8% of recorded spend)** is Approved, Pending or Under Review – recorded but not yet paid.
- Within that: **Under Review £124.7M (25.2%)**, **Approved £120.4M (24.3%)** and **Pending £120.0M (24.3%)**. Approved spend is agreed but is still **not cash paid**.
- Only **£129.5M (26.2%)** of recorded spend is Paid.

**Recommendation:** Track the ageing of Pending Spend (days since transaction date), starting with Under Review, and set a target time to decision.
**Limitations:** The dataset has no status-change dates, so we cannot tell how long items have been waiting, or whether "Under Review" means a query or routine checking.
**Follow-up questions:** What is the expected time from transaction to payment? Do any departments hold a much larger share of items under review?

## 2b. A small number of very large rows drive the totals and the quarterly swings

- **1,153 recorded rows of £100k or more (2.3% of recorded rows) hold 64.2% of recorded spend.** The median row is only **£2.8k**.
- Quarterly movements follow how many of these large rows land in a quarter: **Jan–Mar 2026 had 85** and spend was **£38.8M**; **Apr–Jun 2026 had 117** and spend was **£49.9M**.
- These rows carry `high_value_flag = 1` (Python, SQL and View 2), so the dashboard can show spend with and without them.

**Recommendation:** Review high-value rows as their own list each month; do not read a quarterly rise or fall as a trend until the high-value count is checked.
**Limitations:** A large row is not suspicious in itself (e.g. capital works). The £100k threshold is a setting, not a policy limit.
**Follow-up questions:** Which departments raise most £100k+ rows? Are any of them split or duplicated payments?

## 3. Cancelled transactions are unusually high

- **9,736 transactions (19.6% of accepted rows)** worth **£122.4M** are Cancelled.
- They are excluded from Recorded Spend but kept in the data and reported separately.

**Recommendation:** Confirm the cancellation reasons with each council; a cancellation rate near 1 in 5 would normally prompt a process review.
**Limitations:** No cancellation reason field exists, and in synthetic data statuses are spread almost evenly (each ~20%), which may not reflect real behaviour.
**Follow-up questions:** Are cancellations duplicates, raised in error, or genuine changes of plan?

## 4. Direct awards vary between councils; supplier concentration is low

- **Direct Award** share of recorded spend ranges from **17.5% (Eastford) to 23.0% (Greenvale)**.
- Each council's **largest supplier** takes only **10.3% – 11.5%** of its recorded spend, close to an even split across the 11 named suppliers (~9% each). No single supplier dominates.

**Recommendation:** Review the justification records for Greenvale's direct awards, since it is 3–6 points above the other councils.
**Limitations:** Direct awards can be fully legitimate (urgent repairs, specialist providers, value below tender thresholds). The data has no contract values, thresholds or award reasons.
**Follow-up questions:** What share of Greenvale's direct awards are emergency spend? Do any direct awards exceed procurement thresholds?

## 5. Data quality is good, with clear, fixable gaps

- **180 rows (0.36%)** rejected for invalid dates; **250 rows (0.5%)** held for review as negative spend.
- **All 250 negative amounts are exactly −£250.00**, spread across every status (Cancelled 58, Under Review 55, Approved 49, Paid 44, Pending 44). Random refunds would vary in size, so this looks like a **systematic placeholder or standard adjustment**, not genuine refunds.
- **646 accepted rows (1.3%)** have no supplier recorded, worth **0.8% – 2.2%** of each council's recorded spend (highest in Eastford).
- **646 accepted rows** without a supplier = **1.1%–1.6% missing-supplier rate** by council (highest Westhaven 1.6%).
- **300 status labels** (`"paid "`) were inconsistent; every text column is now standardised the same way (trim, single spaces, title case for status) and each change is logged in `processed/mappings_applied.csv`.
- After cleaning, all 12 SQL validation checks passed (expected values are read from Python's `quality_summary.csv`, not typed in) and every layer reconciles: 49,570 rows and £494,674,327.33 in Python, staging, final table and all views.

**Recommendation:** Make supplier and date mandatory in the source finance system, and use a drop-down list for payment status to stop free-text variants.
**Limitations:** Negative amounts may be legitimate refunds or credit notes; they need a finance decision, not automatic deletion.
**Follow-up questions:** Which system or team creates rows without a supplier? Why is every negative row exactly −£250 – is it a standard fee, a reversal code or a system default?

---

## Reconciliation evidence

| Check | Result |
|---|---|
| 49,570 accepted + 180 rejected + 250 review = 50,000 source rows | ✅ True |
| Python accepted rows = SQL staging = SQL final | ✅ 49,570 each (`staged_rows_match_python`) |
| Recorded Spend: Python = staging = final = all views | ✅ £494,674,327.33 |
| Power BI FY 2025/26 Recorded Spend vs SQL | ✅ £175.3M vs £175,304,037.51 |
| SQL validation checks (`council.validation_log`) | ✅ 12 of 12 passed; a test with 5 rows removed FAILED and blocked promotion |
| Rerun | ✅ Python outputs byte-identical (SHA-256); SQL reruns give identical SUCCESS rows |

Evidence files: `documentation/evidence/`.

## Partial periods

FY 2023/24 covers only Jan–Mar 2024 and FY 2026/27 only Apr–26 Sep 2026; September 2026 is missing its last four days. Do not compare these periods with full years or months without adjusting.
