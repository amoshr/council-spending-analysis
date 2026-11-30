# Data Dictionary & Metric Definitions

## 1. Source fields (raw file, before cleaning)

| Column | Raw type | Description | Quality notes & handling |
|---|---|---|---|
| `transaction_id` | Text | Unique transaction key | Must be present and unique. 0 blanks, 0 duplicates. Primary key in SQL. |
| `transaction_date` | Text (ISO `YYYY-MM-DD`; UK `DD/MM/YYYY` also accepted) | Date of the transaction | 180 rows contain `not_a_date` → **rejected** (`INVALID_DATE`). Valid range 1 Jan 2024 – 26 Sep 2026. If more than 1% of rows fail (e.g. an unexpected date format), the run **stops**. |
| `council_name` | Text | One of six fictional councils (Southmoor, Northbridge, Greenvale, Rivermouth, Westhaven, Eastford) | Required. 0 blanks. |
| `department` | Text | Service area (e.g. Adult Social Care, Highways, Housing) | Required. 0 blanks. |
| `spend_category` | Text | Type of spend (e.g. Staffing, Maintenance, Grants, Technology) | No issues found. |
| `supplier_name` | Text | Supplier paid | 650 blanks in raw (646 in accepted rows). **Kept**, labelled `Not recorded`, flagged. |
| `description` | Text | Narrative of the transaction | No issues found. |
| `actual_spend_gbp` | Numeric | Actual amount in GBP | 250 negative values → **review** (`NEGATIVE_SPEND`). High-value tail: top 1% above ~£334k (max £449,980). |
| `budget_amount_gbp` | Numeric | Budgeted amount in GBP; denominator for variance | No zero or negative values; safe division still applied. |
| `spend_type` | Text | Revenue or Capital | No issues found. |
| `payment_status` | Text | Paid, Approved, Pending, Under Review, Cancelled | 300 rows of `"paid "` (lower case + trailing space) → `.str.strip().str.title()` → `Paid`. Logged in `mappings_applied.csv`. |
| `procurement_method` | Text | Competitive Tender, Direct Award, Framework, Grant, Purchase Order | No issues found. |
| `funding_source` | Text | General Fund, Capital Programme, Housing Fund, Public Health Grant | No issues found. |
| `currency` | Text | Currency code | Must be `GBP` (hard failure otherwise). All rows GBP. |

## 2. Fields added in Python

| Column | Type | Definition |
|---|---|---|
| `date_clean` (SQL: `transaction_date`) | Date | `transaction_date` converted strictly: ISO `%Y-%m-%d` first, then UK `%d/%m/%Y`; anything else is blank and rejected. |
| `missing_supplier_flag` | Integer 0/1 | 1 if `supplier_name` was blank in the raw file. |
| `Is_Recorded` | Integer 0/1 | 1 if `payment_status` is Paid, Approved, Pending or Under Review; 0 if Cancelled. |
| `Variance_GBP` | Decimal | `actual_spend_gbp − budget_amount_gbp` (positive = overspend, negative = underspend). |
| `Variance_Pct` | Decimal (percentage ×100) | `Variance_GBP ÷ budget_amount_gbp × 100` (e.g. −19.5 = −19.5%); blank if budget is 0. Row level only – never average it. |
| `Recorded_Spend` | Decimal | `actual_spend_gbp × Is_Recorded` (Cancelled rows = 0). |
| `Supplier_Share_Of_Council_Pct` | Decimal (percentage ×100) | Supplier's Recorded Spend within the council ÷ council's total Recorded Spend × 100. `Not recorded` is treated as its own supplier group. |
| `high_value_flag` | Integer 0/1 | 1 if `actual_spend_gbp` ≥ £100,000 (setting `HIGH_VALUE_GBP` in the script / `high_value_gbp` in `council.load_config`). |
| `reason_code` (exception files) | Text | Rejected: `INVALID_DATE`, `MISSING_ID`, `DUPLICATE_ID`, `MISSING_COUNCIL_OR_DEPT`, `NON_NUMERIC_SPEND`, `NON_NUMERIC_BUDGET`, `INVALID_<COLUMN>` (value not in the allowed list). Review: `NEGATIVE_SPEND`. Exception files keep the raw values exactly as received. |
| `source_row` (exception files) | Integer | Line number in the raw CSV (pandas index + 2, because line 1 is the header). |

## 3. Metric dictionary (same rules in Python, SQL views and Power BI DAX)

All money is **GBP**, from `actual_spend_gbp` / `budget_amount_gbp` (DECIMAL(14,2) in SQL). Every ratio uses safe division (`NULLIF` in SQL, `DIVIDE()` in DAX), so a zero or missing denominator returns blank, never an error. Rows rejected in Python never reach these measures; review rows (negative amounts) are excluded until finance decides.

| Measure | Numerator | Denominator | Filter / inclusion rule | Missing values | Where |
|---|---|---|---|---|---|
| **Recorded Spend** | Σ actual_spend_gbp | – | status ∈ Paid, Approved, Pending, Under Review | missing supplier kept as `Not recorded` | All views; DAX `Recorded Spend` |
| **Paid Spend** | Σ actual_spend_gbp | – | status = Paid | – | View 2, View 4 |
| **Pending Spend** | Σ actual_spend_gbp | – | status ∈ Approved, Pending, Under Review (recorded, **not yet paid**) | – | View 2 `pending_spend_gbp` |
| **Under Review Value** | Σ actual_spend_gbp | – | status = Under Review (also inside Pending) | – | View 2, View 4 |
| **Cancelled Value** | Σ actual_spend_gbp | – | status = Cancelled; excluded from Recorded, Paid and Pending | – | View 2, View 4 |
| **Budget** | Σ budget_amount_gbp | – | same recorded rows as Recorded Spend (like-for-like) | – | View 1, View 2 |
| **Variance £** | Recorded Spend − Budget | – | recorded rows; + = overspend, − = underspend | – | View 1 |
| **Variance %** | Variance £ | Budget | recorded rows; from **totals**, never an average of row % | blank if Budget = 0 | View 1 (×100) |
| **Transaction Count** | count of rows | – | recorded rows unless stated | – | View 1–4 |
| **Supplier Share %** | supplier's Recorded Spend | council's Recorded Spend | recorded rows | `Not recorded` is its own supplier group | View 3a (×100) |
| **Procurement / Direct Award Share %** | Recorded Spend for the method | council's Recorded Spend | recorded rows | – | View 3b (×100) |
| **Funding Share %** | Recorded Spend for the source | council's Recorded Spend | recorded rows | – | View 3c (×100) |
| **Status Value Share %** | value for one status | value of all five statuses | all accepted rows (statuses add to 100%) | – | View 4 (×100) |
| **Missing Supplier Rate %** | rows with missing_supplier_flag = 1 | accepted rows | all accepted rows | – | View 4 (×100) |
| **High-value Spend** | Recorded Spend | – | recorded rows with actual_spend_gbp ≥ £100,000 | – | View 2 |
| **Material variance** | – | – | View 1 cell with absolute variance ≥ £200k **and** ≥ 30 rows (`council.load_config`); ranked by absolute £ | – | View 1 |
| **Accepted / Rejected / Review rows** | row counts | – | from `quality_summary.csv`, stored in `council.load_audit` with Python run ID, raw file name and SHA-256 | – | View 4, audit |
| **Financial Year** | – | – | UK FY April–March (FY 2025/26 = 1 Apr 2025 – 31 Mar 2026). FY 2023/24 (Jan–Mar 2024) and FY 2026/27 (Apr–Sep 2026) are partial | – | Power BI Date table |

## 4. Exception rules

| Rule | Type | Rows | Action |
|---|---|---|---|
| Invalid / unparseable date | Hard failure | 180 | Rejected file |
| Missing or duplicate `transaction_id` | Hard failure | 0 | Rejected file (pipeline stops if found) |
| Missing council or department | Hard failure | 0 | Rejected file (pipeline stops if found) |
| Currency not GBP | Hard failure | 0 | Rejected file (pipeline stops if found) |
| Non-numeric spend | Hard failure | 0 | Rejected file (pipeline stops if found) |
| Value not in allowed list (status, currency, council, department, category, spend type, method, funding) | Hard failure | 0 | Rejected file |
| More than 1% of rows rejected | Run stop | – | Pipeline stops before writing outputs |
| Negative spend | Review warning | 250 | Review file – a person decides (all 250 are exactly −£250.00) |
| Missing supplier | Quality warning | 646 accepted | Kept, labelled `Not recorded`, flagged |

## 5. Run files written by Python

| File | Contents |
|---|---|
| `processed/quality_summary.csv` | Run ID, timestamp, raw file name and SHA-256, row counts, counts by reason code, blanks per raw column, mappings applied, recorded spend |
| `processed/mappings_applied.csv` | Every text value that was changed: column, from, to, rows |
| `processed/run_manifest.json` | Run ID and SHA-256 of every output file (two runs on the same raw file must match) |
