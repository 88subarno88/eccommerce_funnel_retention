"""Run the SQL pipeline in BigQuery and export the report tables to CSV.

Usage
-----
    python python/run_pipeline.py --project YOUR_GCP_PROJECT
    python python/run_pipeline.py --project YOUR_GCP_PROJECT --export-only

What it does
  1. Creates the `ecom_funnel` dataset (US location, as the public sample is in US).
  2. Runs sql/01 ... sql/12, then sql/99, in filename order.
  3. Prints the validation checks (sql/99).
  4. Exports every rpt_* table to outputs/data/<table>.csv.

Authentication: run `gcloud auth application-default login` first (or set
GOOGLE_APPLICATION_CREDENTIALS). Nothing secret is read or written by this script.
"""

import argparse
import sys
from pathlib import Path

from google.cloud import bigquery

ROOT = Path(__file__).resolve().parents[1]
SQL_DIR = ROOT / "sql"
OUT_DIR = ROOT / "outputs" / "data"

DATASET = "ecom_funnel"
LOCATION = "US"
VALIDATION_FILE = "99_validation_checks.sql"

REPORT_TABLES = [
    "rpt_funnel",
    "rpt_funnel_users",
    "rpt_funnel_long",
    "rpt_cohort_retention",
    "rpt_time_to_second_purchase",
    "rpt_repeat_purchase_summary",
    "rpt_product_performance",
    "rpt_opportunity_mobile_checkout",
    "rpt_opportunity_by_step",
    "rpt_opportunity_step_lift",
    "rpt_session_timeout_sensitivity",
]


def run_sql_file(client: bigquery.Client, path: Path):
    print(f"-> {path.name}", flush=True)
    job = client.query(path.read_text())
    result = job.result()
    gb = (job.total_bytes_processed or 0) / 1e9
    print(f"   done ({gb:.2f} GB processed)")
    return result


def export_tables(client: bigquery.Client) -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for table in REPORT_TABLES:
        df = client.query(f"SELECT * FROM {DATASET}.{table}").to_dataframe()
        out = OUT_DIR / f"{table}.csv"
        df.to_csv(out, index=False)
        print(f"   exported {table}: {len(df)} rows -> {out.relative_to(ROOT)}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--project", required=True, help="your GCP project id")
    parser.add_argument(
        "--export-only",
        action="store_true",
        help="skip the SQL build, only export the rpt_* tables to CSV",
    )
    args = parser.parse_args()

    client = bigquery.Client(project=args.project, location=LOCATION)

    if not args.export_only:
        dataset = bigquery.Dataset(f"{args.project}.{DATASET}")
        dataset.location = LOCATION
        client.create_dataset(dataset, exists_ok=True)

        failed = []
        for path in sorted(SQL_DIR.glob("*.sql")):
            result = run_sql_file(client, path)
            if path.name == VALIDATION_FILE:
                df = result.to_dataframe()
                print("\nValidation checks:")
                print(df.to_string(index=False))
                OUT_DIR.mkdir(parents=True, exist_ok=True)
                df.to_csv(OUT_DIR / "validation_checks.csv", index=False)
                failed = df[df["status"] == "FAIL"]["check_name"].tolist()
        if failed:
            print("\nFAILED checks:", *failed, sep="\n  - ")
            return 1

    print("\nExporting report tables")
    export_tables(client)
    return 0


if __name__ == "__main__":
    sys.exit(main())
