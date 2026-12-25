-- =============================================================================
-- 11_opportunity_step_lift.sql
-- Which funnel step is worth fixing first?  ($ per +1 percentage point)
--
-- 08 / 09 tested the hypothesis "mobile checkout lags desktop". It did not hold
-- in this data (mobile converts about the same or better), so that sizing is
-- close to $0. This file sizes the leaks that DO exist, on the user-level
-- ordered funnel (rpt_funnel_users, overall row), which counts buyers who come
-- back in a later session to check out.
--
-- Maths: the funnel is a chain of step rates, purchasers = users x r1 x ... x r5.
-- Raising ONE step rate r_i by +1 percentage point (0.01), others unchanged,
-- multiplies purchasers by (r_i + 0.01) / r_i, so
--   extra purchasers = purchasers x 0.01 / r_i
--   extra revenue    = extra purchasers x revenue per purchaser
-- then scaled to a month: x 30.4375 / data_days.
-- The step with the LOWEST rate gains the most from each point, which is why
-- the low-converting top-of-funnel steps usually win.
--
-- Caveat: "+1 pp" is a yardstick for comparing steps, not a promise; how hard a
-- point is to win differs by step. Confirm with an A/B test.
--
-- Output : ecom_funnel.rpt_opportunity_step_lift (5 rows)
-- =============================================================================

CREATE OR REPLACE TABLE ecom_funnel.rpt_opportunity_step_lift AS
WITH f AS (
  SELECT *
  FROM ecom_funnel.rpt_funnel_users
  WHERE dimension = 'overall'
),
data_span AS (
  SELECT DATE_DIFF(MAX(event_date), MIN(event_date), DAY) + 1 AS data_days
  FROM ecom_funnel.events_flat
),
steps AS (
  SELECT
    t.*,
    f.purchase                             AS purchasers,
    SAFE_DIVIDE(f.revenue_usd, f.purchase) AS revenue_per_purchaser_usd
  FROM f,
  UNNEST([
    STRUCT(1 AS step_no, 'user -> view_item' AS transition,
           f.users AS entering, f.view_item AS converting),
    STRUCT(2, 'view_item -> add_to_cart',            f.view_item,        f.add_to_cart),
    STRUCT(3, 'add_to_cart -> begin_checkout',       f.add_to_cart,      f.begin_checkout),
    STRUCT(4, 'begin_checkout -> add_payment_info',  f.begin_checkout,   f.add_payment_info),
    STRUCT(5, 'add_payment_info -> purchase',        f.add_payment_info, f.purchase)
  ]) AS t
),
rated AS (
  SELECT *, SAFE_DIVIDE(converting, entering) AS step_rate
  FROM steps
)
SELECT
  step_no,
  transition,
  entering,
  converting,
  entering - converting                                       AS lost_users,
  step_rate,
  purchasers * SAFE_DIVIDE(0.01, step_rate)                   AS extra_purchasers_per_pp_period,
  purchasers * SAFE_DIVIDE(0.01, step_rate)
    * revenue_per_purchaser_usd                               AS extra_revenue_per_pp_period_usd,
  purchasers * SAFE_DIVIDE(0.01, step_rate)
    * revenue_per_purchaser_usd * 30.4375 / data_days         AS extra_revenue_per_pp_per_month_usd,
  revenue_per_purchaser_usd,
  data_days
FROM rated
CROSS JOIN data_span
ORDER BY step_no;
