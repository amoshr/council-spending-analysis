"""
Local Council Spending - cleaning pipeline (Phase 1)

What it does, in order:
  1. Reads the raw export without changing it, records a run ID, timestamp, file name,
     row and column counts and SHA-256 fingerprint, and profiles duplicate keys,
     numeric ranges and category values before anything is changed.
  2. Standardises every text column the same way (trim + single spaces), and
     payment_status with .str.title(). Every change is logged in mappings_applied.csv.
  3. Checks every category column against its allowed list.
  4. Converts dates (ISO YYYY-MM-DD or UK DD/MM/YYYY) and amounts strictly.
  5. Routes bad rows to the rejected or review file with a reason code and the
     line number in the raw file (pandas index + 2, because line 1 is the header).
  6. Stops the run if more than 1% of rows are rejected - that means the file
     itself is wrong (e.g. a new date format), not a few bad rows.
  7. Adds the engineered columns and writes the clean file, quality summary
     and a run manifest with output hashes (so a rerun can be proved identical).

Run from the project folder:   python python/01_clean_council_spend.py
"""

import hashlib
import json
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path

import pandas as pd

# ---------------------------------------------------------------- settings
PROJECT = Path(__file__).resolve().parents[1]          # repo root, no C:\Users paths
RAW_FILE = PROJECT / "raw" / "Local_Council_Spending_50000_rows.csv"
PROCESSED = PROJECT / "processed"
REJECTED = PROJECT / "rejected"

MAX_REJECT_RATE = 0.01          # stop if more than 1% of rows are hard failures
HIGH_VALUE_GBP = 100_000        # rows at or above this are flagged for review focus

RECORDED_STATUSES = ["Paid", "Approved", "Pending", "Under Review"]   # Cancelled excluded

ALLOWED = {
    "payment_status": ["Paid", "Approved", "Pending", "Under Review", "Cancelled"],
    "currency": ["GBP"],
    "spend_type": ["Revenue", "Capital"],
    "procurement_method": ["Competitive Tender", "Direct Award", "Framework", "Grant", "Purchase Order"],
    "funding_source": ["General Fund", "Capital Programme", "Housing Fund", "Public Health Grant"],
    "council_name": ["Southmoor Council", "Northbridge Borough", "Greenvale Council",
                     "Rivermouth Council", "Westhaven Council", "Eastford Council"],
    "department": ["Planning", "Highways", "Children's Services", "Public Health", "Adult Social Care",
                   "Housing", "Parks & Environment", "Waste & Recycling", "Libraries & Culture"],
    "spend_category": ["Staffing", "Maintenance", "Capital Works", "Transport", "Contracted Services",
                       "Equipment", "Utilities", "Technology", "Grants"],
}
TEXT_COLUMNS = ["transaction_id", "transaction_date", "council_name", "department", "spend_category",
                "supplier_name", "description", "spend_type", "payment_status",
                "procurement_method", "funding_source", "currency"]


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def main() -> None:
    run_id = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ") + "-" + uuid.uuid4().hex[:6]
    run_at = datetime.now(timezone.utc).isoformat(timespec="seconds")
    raw_hash = sha256(RAW_FILE)
    print(f"Run {run_id} | {RAW_FILE.name} | sha256 {raw_hash[:12]}...")

    # ------------------------------------------------------------ 1. read + profile
    raw = pd.read_csv(RAW_FILE, dtype=str, keep_default_na=False)   # everything as text first
    source_rows = len(raw)
    df = raw.copy()
    df["source_row"] = df.index + 2

    null_counts = {c: int((df[c].str.strip() == "").sum()) for c in TEXT_COLUMNS}
    # profile before cleaning: duplicate keys, numeric ranges, category counts
    raw_actual = pd.to_numeric(df["actual_spend_gbp"], errors="coerce")
    raw_budget = pd.to_numeric(df["budget_amount_gbp"], errors="coerce")
    profile = [
        ("source_columns", raw.shape[1]),
        ("profile_duplicate_ids", int(df["transaction_id"].str.strip().duplicated().sum())),
        ("profile_actual_min_gbp", f"{raw_actual.min():.2f}"),
        ("profile_actual_max_gbp", f"{raw_actual.max():.2f}"),
        ("profile_budget_min_gbp", f"{raw_budget.min():.2f}"),
        ("profile_budget_max_gbp", f"{raw_budget.max():.2f}"),
        ("profile_non_numeric_actual", int(raw_actual.isna().sum())),
        ("profile_non_numeric_budget", int(raw_budget.isna().sum())),
    ]
    for col in ["council_name", "payment_status", "currency", "procurement_method", "funding_source", "spend_type"]:
        profile += [(f"profile_{col}:{k!r}", int(v)) for k, v in df[col].value_counts(dropna=False).items()]

    # ------------------------------------------------------------ 2. standardise text
    mappings = []
    for col in TEXT_COLUMNS:
        before = df[col]
        after = before.str.strip().str.replace(r"\s+", " ", regex=True)
        if col == "payment_status":
            after = after.str.title()
        if col == "currency":
            after = after.str.upper()
        changed = before != after
        if changed.any():
            pairs = (pd.DataFrame({"from": before[changed], "to": after[changed]})
                     .value_counts().reset_index(name="rows"))
            pairs.insert(0, "column", col)
            mappings.append(pairs)
        df[col] = after.replace("", pd.NA)
    mappings = (pd.concat(mappings, ignore_index=True) if mappings
                else pd.DataFrame(columns=["column", "from", "to", "rows"]))

    # ------------------------------------------------------------ 3-4. types + rules
    iso = pd.to_datetime(df["transaction_date"], format="%Y-%m-%d", errors="coerce")
    uk = pd.to_datetime(df["transaction_date"], format="%d/%m/%Y", errors="coerce")
    df["transaction_date_clean"] = iso.fillna(uk)
    df["actual_spend_gbp"] = pd.to_numeric(df["actual_spend_gbp"], errors="coerce")
    df["budget_amount_gbp"] = pd.to_numeric(df["budget_amount_gbp"], errors="coerce")

    reason = pd.Series(pd.NA, index=df.index, dtype="object")

    def flag(mask, code):
        reason.loc[mask & reason.isna()] = code     # first failing rule wins

    flag(df["transaction_id"].isna(), "MISSING_ID")
    flag(df["transaction_id"].duplicated(keep="first") & df["transaction_id"].notna(), "DUPLICATE_ID")
    flag(df["council_name"].isna() | df["department"].isna(), "MISSING_COUNCIL_OR_DEPT")
    flag(df["transaction_date_clean"].isna(), "INVALID_DATE")
    flag(df["actual_spend_gbp"].isna(), "NON_NUMERIC_SPEND")
    flag(df["budget_amount_gbp"].isna(), "NON_NUMERIC_BUDGET")
    for col, allowed in ALLOWED.items():
        flag(df[col].notna() & ~df[col].isin(allowed), f"INVALID_{col.upper()}")

    rejected = df[reason.notna()].assign(reason_code=reason[reason.notna()])
    reject_rate = len(rejected) / source_rows
    if reject_rate > MAX_REJECT_RATE:
        sys.exit(f"STOPPED: {len(rejected):,} rows ({reject_rate:.1%}) failed hard checks, above the "
                 f"{MAX_REJECT_RATE:.0%} limit. Check the file format before loading. "
                 f"Top reasons:\n{rejected['reason_code'].value_counts().head()}")

    ok = df[reason.isna()]
    review = ok[ok["actual_spend_gbp"] < 0].assign(reason_code="NEGATIVE_SPEND")
    accepted = ok[ok["actual_spend_gbp"] >= 0].copy()

    # ------------------------------------------------------------ 5. engineered columns
    accepted["missing_supplier_flag"] = accepted["supplier_name"].isna().astype(int)
    accepted["supplier_name"] = accepted["supplier_name"].fillna("Not recorded")
    accepted["Is_Recorded"] = accepted["payment_status"].isin(RECORDED_STATUSES).astype(int)
    accepted["Variance_GBP"] = (accepted["actual_spend_gbp"] - accepted["budget_amount_gbp"]).round(2)
    safe_budget = accepted["budget_amount_gbp"].where(accepted["budget_amount_gbp"] != 0)
    accepted["Variance_Pct"] = (accepted["Variance_GBP"] / safe_budget * 100).round(4)      # x100
    accepted["Recorded_Spend"] = (accepted["actual_spend_gbp"] * accepted["Is_Recorded"]).round(2)
    supplier_total = accepted.groupby(["council_name", "supplier_name"])["Recorded_Spend"].transform("sum")
    council_total = accepted.groupby("council_name")["Recorded_Spend"].transform("sum")
    accepted["Supplier_Share_Of_Council_Pct"] = (supplier_total / council_total.where(council_total != 0)
                                                 * 100).round(4)                            # x100
    accepted["high_value_flag"] = (accepted["actual_spend_gbp"] >= HIGH_VALUE_GBP).astype(int)

    # ------------------------------------------------------------ 6. reconcile
    reconciled = len(accepted) + len(rejected) + len(review) == source_rows
    assert reconciled, "Row counts do not reconcile - stop and investigate"

    # ------------------------------------------------------------ 7. write outputs
    PROCESSED.mkdir(exist_ok=True)
    REJECTED.mkdir(exist_ok=True)

    raw_cols = list(raw.columns)
    clean_cols = raw_cols + ["date_clean", "missing_supplier_flag", "Is_Recorded", "Variance_GBP",
                             "Variance_Pct", "Recorded_Spend", "Supplier_Share_Of_Council_Pct",
                             "high_value_flag"]
    accepted["date_clean"] = accepted["transaction_date_clean"].dt.strftime("%Y-%m-%d")
    accepted[clean_cols].to_csv(PROCESSED / "clean_council_spend.csv", index=False)

    # exception files keep the raw values exactly as received, plus the parsed date (blank if invalid)
    exc_cols = raw_cols + ["date_clean", "reason_code", "source_row"]
    for rows, name in [(rejected, "rejected_council_spend.csv"), (review, "review_council_spend.csv")]:
        raw.loc[rows.index].assign(
            date_clean=rows["transaction_date_clean"].dt.strftime("%Y-%m-%d"),
            reason_code=rows["reason_code"], source_row=rows["source_row"],
        )[exc_cols].to_csv(REJECTED / name, index=False)
    mappings.to_csv(PROCESSED / "mappings_applied.csv", index=False)

    rec = accepted[accepted["Is_Recorded"] == 1]
    metrics = [
        ("run_id", run_id),
        ("run_timestamp_utc", run_at),
        ("source_filename", RAW_FILE.name),
        ("source_sha256", raw_hash),
        ("source_rows", source_rows),
        ("source_columns", raw.shape[1]),
        ("accepted_rows", len(accepted)),
        ("rejected_rows", len(rejected)),
        ("review_rows", len(review)),
        ("reject_rate_pct", round(reject_rate * 100, 3)),
        ("reconciled", reconciled),
    ]
    metrics += [(f"rejected_{k}", int(v)) for k, v in rejected["reason_code"].value_counts().items()]
    metrics += [(f"review_{k}", int(v)) for k, v in review["reason_code"].value_counts().items()]
    metrics += [(f"null_raw_{k}", v) for k, v in null_counts.items()]
    metrics += [m for m in profile if m[0] != "source_columns"]
    metrics += [(f"mapping_{r.column}:{r['from']!r}->{r.to!r}", int(r.rows)) for _, r in mappings.iterrows()]
    metrics += [
        ("missing_supplier_rows", int(accepted["missing_supplier_flag"].sum())),
        ("high_value_rows_recorded", int(rec["high_value_flag"].sum())),
        ("recorded_spend_gbp", f"{rec['actual_spend_gbp'].sum():.2f}"),
        ("min_transaction_date", accepted["date_clean"].min()),
        ("max_transaction_date", accepted["date_clean"].max()),
    ]
    summary = pd.DataFrame(metrics, columns=["metric", "value"])
    summary.to_csv(PROCESSED / "quality_summary.csv", index=False)

    outputs = ["processed/clean_council_spend.csv", "rejected/rejected_council_spend.csv",
               "rejected/review_council_spend.csv", "processed/mappings_applied.csv"]
    manifest = {"run_id": run_id, "run_timestamp_utc": run_at, "source_filename": RAW_FILE.name,
                "source_sha256": raw_hash, "outputs_sha256": {o: sha256(PROJECT / o) for o in outputs}}
    (PROCESSED / "run_manifest.json").write_text(json.dumps(manifest, indent=2))

    print(f"Accepted {len(accepted):,} + rejected {len(rejected):,} + review {len(review):,} "
          f"= {source_rows:,} -> reconciled {reconciled}")
    print(f"Recorded spend GBP {rec['actual_spend_gbp'].sum():,.2f}")


if __name__ == "__main__":
    main()
