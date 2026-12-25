# E-commerce Funnel & Retention Teardown

> Where does the Google Merchandise Store lose buyers, which users come back,
> and what is the biggest revenue opportunity to fix first?

An end-to-end analysis of real GA4 event data in **BigQuery SQL**, with **Python
(pandas, plotly)** for charts and **Looker Studio** for a shareable dashboard.

## Data

[`bigquery-public-data.ga4_obfuscated_sample_ecommerce.events_*`](https://developers.google.com/analytics/bigquery/web-ecommerce-demo-dataset):
event-level GA4 export from the Google Merchandise Store, 2020-11-01 to
2021-01-31 (92 days). Free to query in the BigQuery sandbox (no credit card,
1 TB of queries per month).

## What is in here

| # | File | What it does |
|---|------|--------------|
| 01 | [`sql/01_events_flat.sql`](sql/01_events_flat.sql) | Flattens nested `event_params` / `items`, de-duplicates purchases |
| 02 | [`sql/02_sessionize.sql`](sql/02_sessionize.sql) | Sessionization in pure SQL: `LAG()` gap, new session if > 30 min, running `SUM() OVER` |
| 03 | [`sql/03_sessions.sql`](sql/03_sessions.sql) | One row per session with open and strict funnel flags, revenue |
| 04 | [`sql/04_funnel.sql`](sql/04_funnel.sql) | Funnel and conversion %, overall and by device / traffic source / country |
| 05 | [`sql/05_cohort_retention.sql`](sql/05_cohort_retention.sql) | Weekly cohort retention matrix |
| 06 | [`sql/06_repeat_purchase.sql`](sql/06_repeat_purchase.sql) | Time to second purchase (ranked self-join) |
| 07 | [`sql/07_product_performance.sql`](sql/07_product_performance.sql) | Views vs purchase rate per item, "high interest, low conversion" flag |
| 08 | [`sql/08_opportunity_mobile_checkout.sql`](sql/08_opportunity_mobile_checkout.sql) | "If mobile checkout converted like desktop, revenue would rise by $X/month" |
| 09 | [`sql/09_opportunity_by_step.sql`](sql/09_opportunity_by_step.sql) | Same sizing for every funnel step, to rank what to fix first |
| 10 | [`sql/10_session_timeout_sensitivity.sql`](sql/10_session_timeout_sensitivity.sql) | How much the 30-minute definition matters |
| 11 | [`sql/11_validation_checks.sql`](sql/11_validation_checks.sql) | Reconciliation and sanity checks (PASS / FAIL / INFO) |
| | [`python/run_pipeline.py`](python/run_pipeline.py) | Runs 01-11 in BigQuery and exports the report tables to CSV |
| | [`python/make_charts.py`](python/make_charts.py) | Builds the plotly charts from those CSVs |
| | [`memo.md`](memo.md) | Findings and recommendations with $ sizing |

SQL concepts shown: CTEs, window functions (`LAG`, `ROW_NUMBER`, `SUM OVER`,
`PERCENTILE_CONT`), `UNNEST` of nested `event_params` and `items`, date
bucketing, conditional aggregation (`COUNTIF`, `LOGICAL_OR`), `QUALIFY`, and a
self-join.

## Definitions (used consistently in every query)

- **Session**: a user's events, split wherever the gap to their previous event
  is more than **30 minutes** (the common web-analytics default, and GA's own
  inactivity timeout). `10_session_timeout_sensitivity.sql` shows how the session
  count moves for 1 to 120 minutes.
- **Funnel**: session → `view_item` → `add_to_cart` → `begin_checkout` →
  `add_payment_info` → `purchase`.
  - **Strict** (`reached_*`): the session fired the step and every earlier step.
    Monotonic by construction; used for all conversion rates and revenue sizing.
  - **Open** (`has_*`): the session fired the event at all. A step can have more
    sessions than the one before it when users skip steps (for example adding to
    cart from a list page). Both counts are reported side by side in `rpt_funnel`.
- **Dates** come from the export's `event_date`; **ordering and gaps** use the
  UTC `event_timestamp`.
- **Traffic source** is GA4's user-level first-touch acquisition source, not a
  per-session channel.
- **Cohort**: users with a `first_visit` event in the window, grouped by the
  week (Sunday start) of their first session. Only the 13 full weeks
  2020-11-01 to 2021-01-30 are used.
- **Revenue** is `ecommerce.purchase_revenue_in_usd` on `purchase` events, with
  duplicate transaction ids removed.

## Known limitations

- The sample covers 92 days, so cohort retention and time-to-second-purchase
  are right-censored. The repeat-purchase summary reports a 30-day rate that
  only counts users with 30 days of follow-up.
- Users whose first visit was before 2020-11-01 are not in any cohort.
- Opportunity sizing is observational (device mix and intent differ), so it is
  an upper bound to validate with an A/B test, not a forecast.
- Identifiers in the sample are obfuscated, and some fields are masked as
  `<Other>`.

## Run it

1. Open the [BigQuery sandbox](https://cloud.google.com/bigquery/docs/sandbox)
   and note your project id.
2. Either paste the files in `sql/` into the console **in order (01 → 11)**, or
   run them from Python:

   ```bash
   python -m venv .venv && source .venv/bin/activate
   pip install -r requirements.txt
   gcloud auth application-default login
   python python/run_pipeline.py --project YOUR_PROJECT_ID
   python python/make_charts.py
   ```

   The pipeline creates a dataset called `ecom_funnel` (US location) in your
   project, prints the validation checks, and stops with an error if any check
   fails. CSVs land in `outputs/data/` and charts in `outputs/charts/`.
3. **Dashboard**: in [Looker Studio](https://lookerstudio.google.com), add
   BigQuery data sources from `ecom_funnel` for `rpt_funnel`,
   `rpt_cohort_retention`, `rpt_product_performance` and the other `rpt_*`
   tables. Use `dimension` / `segment` in `rpt_funnel` as the segment filter.

Tables created in the sandbox expire after 60 days by default; rerun the
pipeline to rebuild them.

## Results

Charts and headline numbers are generated by the pipeline into `outputs/` and
summarised in [`memo.md`](memo.md).
