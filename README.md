<p align="center">
  <img src="banner.png" alt="Local Council Spending Project: audit-ready cleaning, SQL validation and a Power BI dashboard for six councils" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Type-Course%20project-8FA8FF?style=flat-square" alt="Course project">
  <img src="https://img.shields.io/badge/Skill-Python%20(pandas)-FFC79C?style=flat-square" alt="Python (pandas)">
  <img src="https://img.shields.io/badge/Skill-PostgreSQL-B9C6FF?style=flat-square" alt="PostgreSQL">
  <img src="https://img.shields.io/badge/Skill-Power%20BI-FFC79C?style=flat-square" alt="Power BI">
  <img src="https://img.shields.io/badge/Skill-Data%20quality%20%26%20audit-B9C6FF?style=flat-square" alt="Data quality and audit">
</p>

> **Course project** (Fortray AI-Powered Business Analyst Programme). All data is synthetic: the six councils, suppliers and figures are fictional. Supplier concentration, negative amounts and direct awards are **review signals, not proof of misconduct**.

## The question
Can a shared council finance team trust its spending figures, and see where spend differs from budget, without losing track of the rows it removes?

## The problem
- One monthly export of **50,000 transactions** from **six councils** (Jan 2024 – Sep 2026).
- **180** invalid dates, **250** negative amounts, **650** blank suppliers and **300** mistyped statuses (`"paid "`).
- Bad rows were deleted by hand with **no record**, and reports **disagreed** on what counts as spend.

## The solution
A three-layer pipeline. **Python** cleans the raw file and keeps every bad row in an exception file with a reason code. **PostgreSQL** checks, loads and audits the data in one safe transaction. **Power BI** reports spend, budget variance, suppliers and data quality.

## At a glance

| | |
|---|---|
| **Rows** | 50,000 in → 49,570 accepted + 180 rejected + 250 review (reconciled) |
| **Recorded Spend** | £494,674,327.33, identical in Python, SQL staging, final table and views |
| **SQL** | Staging + final tables, 12 validation checks that read Python's real counts, load audit, 4 reporting views (View 3 split into 3 files) |
| **Dashboard** | 4 pages: Overview, Budget Variance, Suppliers, Data Quality |
| **Documents** | BRD, data dictionary, insight readout, evidence screenshots |

## Pipeline at a glance

```
Raw CSV (50,000 rows, unchanged)
   │
   ▼  Python – profile, standardise, convert types, route exceptions
   ├── rejected/rejected_council_spend.csv   180 rows  (INVALID_DATE)
   ├── rejected/review_council_spend.csv     250 rows  (NEGATIVE_SPEND)
   └── processed/clean_council_spend.csv  49,570 rows  + quality_summary.csv, mappings_applied.csv, run_manifest.json
   │
   ▼  PostgreSQL – staging + Python summary → 12 validation checks → promote in one transaction → audit log
   └── council.fact_spend (49,570 rows) + 4 reporting views
   │
   ▼  Power BI – 4-page dashboard (Overview, Budget Variance, Suppliers, Data Quality)
```

## Repository structure

| Folder | Contents |
|---|---|
| `raw/` | Raw source file `Local_Council_Spending_50000_rows.csv` – never modified |
| `python/` | `01_clean_council_spend.py` – repeatable cleaning pipeline · `02_load_to_postgres.py` – loads staging and runs the SQL · `requirements.txt` |
| `processed/` | `clean_council_spend.csv` (accepted rows + engineered columns), `quality_summary.csv`, `mappings_applied.csv`, `run_manifest.json` |
| `rejected/` | `rejected_council_spend.csv`, `review_council_spend.csv` – each row has `reason_code` and `source_row` |
| `sql/` | `02`–`03` tables · `04` validate-and-promote procedure · `04b` run it · `05`–`10` views (View 1, 2, 3a–3c, 4) · `11` evidence queries |
| `powerbi/` | `Council_Spending_Dashboard.pbix`, theme JSON, page screenshots |
| `documentation/` | BRD, data dictionary & metric definitions, insight readout, `evidence/` run outputs (Python rerun hashes, SQL reruns, a deliberate failure test) |

## Phase 1 – Python (data engineering & cleaning)

`python/01_clean_council_spend.py` – a script, not a notebook, so every run does exactly the same steps.

1. **Run metadata:** each run records a run ID, UTC timestamp, the raw file name and its **SHA-256** fingerprint. Paths are relative to the repo – no `C:\Users\...`.
2. **Profile before changing anything:** blanks per column (`supplier_name` only: 650), duplicate IDs (0), date coverage (1 Jan 2024 – 26 Sep 2026).
3. **Standardise every text column the same way:** trim and collapse spaces, title-case `payment_status`, upper-case `currency`. Every change is logged in `mappings_applied.csv` (300 rows of `"paid "` → `Paid`).
4. **Allowed-value checks** on status, currency, council, department, category, spend type, procurement method and funding source.
5. **Strict type conversion:** dates accept ISO `YYYY-MM-DD` or UK `DD/MM/YYYY` only; amounts are numeric or rejected.
6. **Route exceptions with reason codes and source row numbers** (pandas index + 2):
   - Rejected (hard failure): `INVALID_DATE` – 180 rows (plus missing/duplicate ID, missing council/department, invalid values – all 0 here)
   - Review (needs a human decision): `NEGATIVE_SPEND` – 250 rows (all exactly −£250.00)
7. **Stop rule:** if more than **1%** of rows are rejected, the run stops before writing anything – that means the file is wrong (e.g. a new date format), not a few bad rows.
8. **Keep, don't drop, missing suppliers:** labelled `Not recorded` with `missing_supplier_flag = 1` (646 accepted rows).
9. **Engineered columns:** `Is_Recorded`, `Variance_GBP`, `Variance_Pct` (×100), `Recorded_Spend`, `Supplier_Share_Of_Council_Pct` (×100), `high_value_flag` (≥ £100k).
10. **Reconcile and prove repeatability:** 49,570 + 180 + 250 = 50,000 ✅. `run_manifest.json` stores a SHA-256 of every output; two runs give identical hashes (`documentation/evidence/python_rerun_hashes.txt`).

## Phase 2 – SQL (PostgreSQL)

- **Schema `council`** with a permissive **staging** table and a strict **final** table (`PRIMARY KEY`, `NOT NULL`, `CHECK` on status, currency, flags and non-negative spend, `DECIMAL(14,2)` for money).
- **Python's `quality_summary.csv` is loaded into `council.stg_quality_summary`**, so the checks compare staging against the **real Python counts** – nothing is typed in by hand.
- **12 validation checks** (row counts, recorded spend, duplicates, nulls, negative values, budget range, currency, status values, date range, status rule) logged to `validation_log` with expected vs actual values; any failure blocks promotion. A test with 5 staging rows removed **failed and left the final table unchanged** (`evidence/sql_failure_test.txt`).
- **Audit first, then promote:** the `load_audit` row (Python run ID, raw file name, SHA-256) is committed before the checks, so a crash still leaves a record. Promotion is one transaction (full refresh) – reruns never create duplicates.
- **Date check uses the export period** in `council.load_config` (2024-01-01 to 2026-09-30), not `CURRENT_DATE`.
- **4 reporting views, each in its own .sql file**, built with conditional aggregation, derived tables and `NULLIF` safe division (no CTEs; `RANK()` only in View 1, as the brief allows):
  - **View 1** variance register – ranked by absolute £, with materiality and minimum-row rules
  - **View 2** monthly Recorded, Paid and Pending Spend by council, department and category
  - **View 3** concentration, split into three files so every share is correct for its grain: **3a** supplier share (incl. `Not recorded`) · **3b** procurement mix (incl. Direct Award) · **3c** funding mix
  - **View 4** payment status count, value and share for all five statuses, pivoted per council, with missing-supplier rate and rejected/review counts from the load audit

## Status inclusion rule

**Recorded Spend = Paid + Approved + Pending + Under Review.** `Cancelled` is excluded from every spend and budget total but kept in the data (and reported separately). Implemented once as the `Is_Recorded` flag and reused in SQL and Power BI.

**Pending Spend = Approved + Pending + Under Review** – recorded but not yet paid. The same rule is used in SQL View 2, the data dictionary, the readout and Power BI. Under Review is also reported on its own.

## Row-count & value reconciliation

| Layer | Rows | Recorded Spend |
|---|---|---|
| Raw file | 50,000 | – |
| Python accepted (+180 rejected, +250 review) | 49,570 | £494,674,327.33 |
| SQL staging | 49,570 | £494,674,327.33 |
| SQL final (`fact_spend`) | 49,570 | £494,674,327.33 |
| SQL views (variance, monthly, supplier, procurement, funding) | – | £494,674,327.33 each |
| Power BI – FY 2025/26 card vs SQL FY 2025/26 | – | £175.3M = £175,304,037.51 |

## Headline findings (plain English)

1. **Every council spent less than budget in total.** Recorded spend was £494.7M against a £518.6M budget – **£23.9M (4.6%) under**. But 42% of rows are over their own budget, and no single department/category gap is clearly bigger than chance (see the readout).
2. **Almost three-quarters of recorded spend is not yet paid.** Pending Spend (Approved + Pending + Under Review) is **£365.1M (73.8%)**; Under Review alone is £124.7M (25.2%). Only £129.5M (26.2%) is Paid.
3. **A few large rows drive the totals.** 1,153 rows of £100k+ (2.3% of recorded rows) hold **64%** of recorded spend (median row £2.8k), and they explain most of the quarter-to-quarter swings.
4. **Direct awards are significant and uneven.** Direct Award ranges from **17.5% (Eastford) to 23.0% (Greenvale)** of each council's recorded spend. Each council's largest supplier takes only **10.3–11.5%**.
5. **Data gaps are small but real.** 0.9% of rows were rejected or held for review; **all 250 negative amounts are exactly −£250**, which looks like a placeholder, not refunds; 1.1–1.6% of rows per council have no supplier.

Full detail, recommendations, limitations and follow-up questions: [`documentation/insight_readout.md`](documentation/insight_readout.md).

## Dashboard

Screenshots show **FY 2025/26** selected in the Financial Year slicer (the headline findings above use all years, so some percentages differ – e.g. Greenvale's Direct Award share is 27% in FY 2025/26 and 23% across all years).

![Overview](powerbi/Page_1_Overview.png)
![Budget Variance](powerbi/Page_2_Budget_Variance.png)
![Suppliers](powerbi/Page_3_Suppliers.png)
![Data Quality](powerbi/Page_4_Data_Quality.png)

## Environment

| Component | Version |
|---|---|
| Python | 3.14.6 (Anaconda, Windows 64-bit); scripts also tested on 3.13 |
| pandas | 3.0.3 |
| numpy | 2.4.6 |
| PostgreSQL | 19 (pgAdmin 4); SQL also tested on 16 |
| Power BI | Power BI Desktop |

Python packages are listed in `python/requirements.txt`.

## How to run

1. `pip install -r python/requirements.txt`
2. `python python/01_clean_council_spend.py` – writes `processed/` and `rejected/`.
3. In pgAdmin, create database `council_spending`, then run `sql/02_create_tables.sql` and `sql/03_create_audit_tables.sql` once.
4. Set the PostgreSQL environment variables (`PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSWORD`) and run `python python/02_load_to_postgres.py --promote`. It loads staging and the quality summary, creates and calls the validate-and-promote procedure, and builds all views.
   - Manual alternative: import `clean_council_spend.csv` into `council.stg_spend` and `quality_summary.csv` into `council.stg_quality_summary` (CSV, header on), run `04_validate_and_promote.sql`, then run `04b_run_load.sql` **on its own**, then `05`–`10`.
5. Run `sql/11_evidence_queries.sql` to see the audit rows, checks and reconciliation.
6. Open `powerbi/Council_Spending_Dashboard.pbix`.

Database credentials are never stored in the code.

## Assumptions (where the brief gives no rule)

- **Dates:** ISO `YYYY-MM-DD` and UK `DD/MM/YYYY` are both accepted, because the same export has been seen in both formats; anything else is rejected. The run stops if more than 1% of rows fail.
- **High-value rows:** £100,000 or more is flagged (`high_value_flag`), never removed.
- **Material variance:** at least £200,000 and at least 30 rows, chosen from a shuffle test (about the 95th percentile of a cell gap produced by chance). Finance should set its own thresholds.
- **Load type:** full refresh (truncate + insert in one transaction), so a rerun can never duplicate rows.
- **Export period:** 1 Jan 2024 – 30 Sep 2026, held in `council.load_config` instead of using `CURRENT_DATE`.

## PostgreSQL vs SQL Server (platform notes)

Built and tested on PostgreSQL. To run on SQL Server:

| PostgreSQL (this repo) | SQL Server equivalent |
|---|---|
| `CREATE SCHEMA IF NOT EXISTS council` | `IF SCHEMA_ID('council') IS NULL EXEC('CREATE SCHEMA council')` |
| `COPY ... FROM STDIN` (psycopg) / pgAdmin Import | `BULK INSERT` or SQLAlchemy `to_sql` with `pyodbc` |
| `DATE_TRUNC('month', d)` | `DATETRUNC(month, d)` (2022+) or `DATEFROMPARTS(YEAR(d), MONTH(d), 1)` |
| `CREATE OR REPLACE VIEW` | `CREATE OR ALTER VIEW` |
| Procedure with `COMMIT` steps (`LANGUAGE plpgsql`) | `CREATE PROCEDURE` with `BEGIN TRAN / COMMIT` blocks |
| `SERIAL` | `INT IDENTITY(1,1)` |
| `value::DECIMAL` | `CAST(value AS DECIMAL(16,2))` |

## Known limitations & next improvements

- Variance "materiality" (£200k, 30 rows) is a setting chosen from a shuffle test, not a council policy; finance should set its own thresholds.
- The dataset has no status-change dates, so the age of Pending Spend cannot be measured yet.
- Budget is held per transaction rather than as an annual budget, so underspend may reflect how budgets were allocated.
