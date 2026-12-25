-- =============================================================================
-- 09_opportunity_by_step.sql
-- Which funnel step should be fixed first?
--
-- For each step-to-step transition, ask: "If mobile converted at the desktop
-- rate at THIS step only (everything else unchanged), how many extra purchases
-- and how much revenue per month would that add?"
--
-- Maths (strict funnel counts, mobile = m, desktop = d, steps 1..6):
--   rate_i          = count_(i+1) / count_i
--   Lifting only step i to the desktop rate multiplies mobile purchases by
--   d_rate_i / m_rate_i, so
--   incremental purchases = m_purchases * (d_rate_i / m_rate_i - 1)   (floored at 0)
--   incremental revenue   = incremental purchases * mobile revenue per purchase
--
-- Steps: 1 session -> 2 view_item -> 3 add_to_cart -> 4 begin_checkout ->
--        5 add_payment_info -> 6 purchase
--
-- The result is scaled to a per-month figure using the number of days covered
-- by the data (data_days). The step 1 -> 2 gap mostly reflects browsing vs
-- buying intent on phones, so read it as the least "fixable" step.
--
-- Output : ecom_funnel.rpt_opportunity_by_step (5 rows, one per transition)
-- =============================================================================

CREATE OR REPLACE TABLE ecom_funnel.rpt_opportunity_by_step AS
WITH seg AS (
  SELECT
    device_category,
    COUNT(*)                          AS s1,
    COUNTIF(reached_view_item)        AS s2,
    COUNTIF(reached_add_to_cart)      AS s3,
    COUNTIF(reached_begin_checkout)   AS s4,
    COUNTIF(reached_add_payment_info) AS s5,
    COUNTIF(reached_purchase)         AS s6,
    SUM(IF(reached_purchase, revenue_usd, 0)) AS revenue_usd
  FROM ecom_funnel.sessions
  WHERE device_category IN ('mobile', 'desktop')
  GROUP BY device_category
),
pivoted AS (
  SELECT
    m.s1 AS m1, m.s2 AS m2, m.s3 AS m3, m.s4 AS m4, m.s5 AS m5, m.s6 AS m6,
    d.s1 AS d1, d.s2 AS d2, d.s3 AS d3, d.s4 AS d4, d.s5 AS d5, d.s6 AS d6,
    SAFE_DIVIDE(m.revenue_usd, m.s6) AS mobile_revenue_per_purchase_usd
  FROM seg AS m
  JOIN seg AS d
    ON  m.device_category = 'mobile'
    AND d.device_category = 'desktop'
),
data_span AS (
  SELECT DATE_DIFF(MAX(session_date), MIN(session_date), DAY) + 1 AS data_days
  FROM ecom_funnel.sessions
),
transitions AS (
  SELECT t.*, p.m6 AS mobile_purchases, p.mobile_revenue_per_purchase_usd
  FROM pivoted AS p,
  UNNEST([
    STRUCT(1 AS step_no, 'session -> view_item'            AS transition,
           SAFE_DIVIDE(p.m2, p.m1) AS mobile_rate, SAFE_DIVIDE(p.d2, p.d1) AS desktop_rate),
    STRUCT(2, 'view_item -> add_to_cart',
           SAFE_DIVIDE(p.m3, p.m2), SAFE_DIVIDE(p.d3, p.d2)),
    STRUCT(3, 'add_to_cart -> begin_checkout',
           SAFE_DIVIDE(p.m4, p.m3), SAFE_DIVIDE(p.d4, p.d3)),
    STRUCT(4, 'begin_checkout -> add_payment_info',
           SAFE_DIVIDE(p.m5, p.m4), SAFE_DIVIDE(p.d5, p.d4)),
    STRUCT(5, 'add_payment_info -> purchase',
           SAFE_DIVIDE(p.m6, p.m5), SAFE_DIVIDE(p.d6, p.d5))
  ]) AS t
),
sized AS (
  SELECT
    *,
    desktop_rate - mobile_rate AS rate_gap,
    mobile_purchases
      * GREATEST(SAFE_DIVIDE(desktop_rate, mobile_rate) - 1, 0) AS incremental_purchases_period
  FROM transitions
)
SELECT
  step_no,
  transition,
  mobile_rate,
  desktop_rate,
  rate_gap,
  incremental_purchases_period,
  incremental_purchases_period * mobile_revenue_per_purchase_usd AS incremental_revenue_period_usd,
  incremental_purchases_period * mobile_revenue_per_purchase_usd
    * 30.4375 / data_days                                        AS incremental_revenue_per_month_usd,
  data_days
FROM sized
CROSS JOIN data_span
ORDER BY step_no;
