# E-commerce Funnel & Retention Teardown

> Where does the Google Merchandise Store lose buyers, which users come back,
> and what is the biggest revenue opportunity to fix first?

An end-to-end analysis of real GA4 event data in **BigQuery SQL**, with **Python
(pandas, plotly)** for charts and **Data Studio** for a shareable dashboard.

**Live dashboard:** [E-commerce Funnel & Retention Report](https://datastudio.google.com/reporting/9de42c25-7e45-4531-a665-2068f97aed07)
(4 pages: funnel with segment filters, cohort retention heatmap, product
watch-list, opportunity sizing).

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
| 04 | [`sql/04_funnel.sql`](sql/04_funnel.sql) | Session funnel by device / traffic source / country, plus an ordered user-level funnel across sessions |
| 05 | [`sql/05_cohort_retention.sql`](sql/05_cohort_retention.sql) | Weekly cohort retention matrix |
| 06 | [`sql/06_repeat_purchase.sql`](sql/06_repeat_purchase.sql) | Time to second purchase, in a later session (ranked self-join) |
| 07 | [`sql/07_product_performance.sql`](sql/07_product_performance.sql) | Views vs purchase rate per item, "high interest, low conversion" flag |
| 08 | [`sql/08_opportunity_mobile_checkout.sql`](sql/08_opportunity_mobile_checkout.sql) | Hypothesis test: "if mobile checkout converted like desktop, revenue would rise by $X/month" |
| 09 | [`sql/09_opportunity_by_step.sql`](sql/09_opportunity_by_step.sql) | Same mobile-vs-desktop test for every funnel step |
| 10 | [`sql/10_session_timeout_sensitivity.sql`](sql/10_session_timeout_sensitivity.sql) | How much the 30-minute definition matters |
| 11 | [`sql/11_opportunity_step_lift.sql`](sql/11_opportunity_step_lift.sql) | $ per month of +1 percentage point at each funnel step |
| 12 | [`sql/12_dashboard_funnel_long.sql`](sql/12_dashboard_funnel_long.sql) | Session and user funnels stacked in long format (one row per step) for the dashboard |
| 99 | [`sql/99_validation_checks.sql`](sql/99_validation_checks.sql) | Reconciliation and sanity checks (PASS / FAIL / INFO) |
| | [`python/run_pipeline.py`](python/run_pipeline.py) | Runs 01-12 in BigQuery and exports the report tables to CSV |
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
  - **User-level, ordered** (`rpt_funnel_users`): follows each user across all
    sessions; a step counts only if it happens at or after the user first reached
    the previous step. This catches buyers who add to cart in one visit and check
    out in a later one, so it is the headline funnel.
- **Dates** come from the export's `event_date`; **ordering and gaps** use the
  UTC `event_timestamp`.
- **Traffic source** is GA4's user-level first-touch acquisition source, not a
  per-session channel.
- **Cohort**: users with a `first_visit` event in the window, grouped by the
  week (Sunday start) of their first session. Only the 13 full weeks
  2020-11-01 to 2021-01-30 are used.
- **Revenue** is `ecommerce.purchase_revenue_in_usd` on `purchase` events, with
  duplicate transaction ids removed.
- **Repeat purchase**: purchase events in one session are one purchase occasion,
  so a second purchase is always in a later session (split orders minutes apart
  are not counted as a customer coming back).
- **Products** are keyed on `item_name`: this sample uses SKU-style `item_id`s on
  view/cart events but numeric ids on purchase events, so ids never match.

## Known limitations

- The sample covers 92 days, so cohort retention and time-to-second-purchase
  are right-censored. The repeat-purchase summary reports a 30-day rate that
  only counts users with 30 days of follow-up.
- Users whose first visit was before 2020-11-01 are not in any cohort.
- Opportunity sizing is observational (device mix and intent differ), so it is
  an upper bound to validate with an A/B test, not a forecast.
- Identifiers in the sample are obfuscated, and some fields are masked as
  `<Other>`.
- 34% of buyers never fire `add_to_cart`, so any rate into or out of the cart
  step is affected by a tracking gap (reported in the validation output).
- View and cart events often carry many items (median 12), so item-level rates
  are relative signals between items rather than exact rates.

## Run it

1. Open the [BigQuery sandbox](https://cloud.google.com/bigquery/docs/sandbox)
   and note your project id.
2. Either paste the files in `sql/` into the console **in filename order (01 → 12, then 99)**, or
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
3. **Dashboard**: in [Data Studio](https://datastudio.google.com), add
   BigQuery data sources from `ecom_funnel` for `rpt_funnel_long`,
   `rpt_cohort_retention`, `rpt_product_performance`,
   `rpt_opportunity_step_lift` and `rpt_opportunity_mobile_checkout`. In
   `rpt_funnel_long`, use `funnel_level`, `dimension` and `segment` as filter
   controls and `step_name` / `entities` for the funnel chart.

Tables created in the sandbox expire after 60 days by default; rerun the
pipeline to rebuild them (the live dashboard reads these tables, so it needs
the same rerun).

## Results

All validation checks pass. Full write-up with recommendations: [`memo.md`](memo.md).

- **77% of users never view a product.** The two weakest steps are at the top of
  the funnel (user → view item 22.7%, view item → add to cart 20.5%); checkout
  steps convert 71–80%.
- **+1 point at user → view item is worth about $3.2K per month**, the most of any
  step whose rate is not distorted by the cart-tracking gap.
- **Mobile is not the leak:** mobile checkout converts 49.1% vs desktop 46.9%, so
  the "mobile matches desktop" opportunity is only about $200 per month.
- **Retention is low:** 3.9% of new users return in week 1; 8.2% of buyers buy again
  (median 8 days later).
- **Tracking gap:** 34% of buyers have no `add_to_cart` event.

![User funnel](outputs/charts/funnel_users.png)
![Value of +1 point per step](outputs/charts/opportunity_step_lift.png)
![Step conversion by device](outputs/charts/funnel_by_device.png)
![Cohort retention](outputs/charts/cohort_retention.png)
![Time to second purchase](outputs/charts/time_to_second_purchase.png)
![Product interest vs conversion](outputs/charts/product_interest_vs_conversion.png)

Interactive versions of each chart are in `outputs/charts/*.html`, and the
underlying tables in `outputs/data/*.csv`.
