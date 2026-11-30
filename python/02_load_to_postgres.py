"""
Local Council Spending - load Python outputs into PostgreSQL staging (Phase 2 start)

Loads:
  processed/clean_council_spend.csv  -> council.stg_spend
  processed/quality_summary.csv      -> council.stg_quality_summary
Then (optional) creates and calls the validate-and-promote procedure and builds the views.

Connection details are read from the standard PostgreSQL environment variables
(PGHOST, PGPORT, PGDATABASE, PGUSER, PGPASSWORD) - no password is stored in code.

Run from the project folder:
    python python/02_load_to_postgres.py            # load staging only
    python python/02_load_to_postgres.py --promote  # load, validate, promote, build views
"""

import sys
from pathlib import Path

import psycopg

PROJECT = Path(__file__).resolve().parents[1]
CLEAN = PROJECT / "processed" / "clean_council_spend.csv"
SUMMARY = PROJECT / "processed" / "quality_summary.csv"
SQL_DIR = PROJECT / "sql"


def copy_csv(cur, table: str, path: Path) -> None:
    cur.execute(f"TRUNCATE {table}")
    with open(path, "r", encoding="utf-8") as f, \
            cur.copy(f"COPY {table} FROM STDIN WITH (FORMAT csv, HEADER true)") as copy:
        while block := f.read(1 << 20):
            copy.write(block)
    cur.execute(f"SELECT COUNT(*) FROM {table}")
    print(f"{table}: {cur.fetchone()[0]:,} rows loaded from {path.name}")


def main() -> None:
    promote = "--promote" in sys.argv
    with psycopg.connect(autocommit=False) as conn:
        with conn.cursor() as cur:
            copy_csv(cur, "council.stg_spend", CLEAN)
            copy_csv(cur, "council.stg_quality_summary", SUMMARY)
        conn.commit()

    if promote:
        # the procedure manages its own transactions, so run it in autocommit mode
        with psycopg.connect(autocommit=True) as conn:
            conn.add_notice_handler(lambda n: print("NOTICE:", n.message_primary))
            conn.execute((SQL_DIR / "04_validate_and_promote.sql").read_text(encoding="utf-8"))
            conn.execute("CALL council.validate_and_promote()")   # on its own, as in 04b_run_load.sql
            for view_file in sorted(SQL_DIR.glob("[0-9][0-9]_view*.sql")):
                conn.execute(view_file.read_text(encoding="utf-8"))
                print("view built:", view_file.name)


if __name__ == "__main__":
    main()
