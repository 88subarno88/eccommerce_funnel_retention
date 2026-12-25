-- =============================================================================
-- 08_opportunity_mobile_checkout.sql
-- Opportunity sizing: "If mobile checkout conversion matched desktop, revenue
-- would rise by $X per month."
--
-- Checkout conversion = sessions that reached purchase / sessions that reached
-- begin_checkout, using the STRICT funnel flags (reached_*), per device.
--
-- Incremental orders  = mobile checkout sessions x (desktop rate - mobile rate)
-- Incremental revenue = incremental orders x mobile average order value (AOV)
--   Using the MOBILE AOV is the conservative choice. The desktop-AOV figure is
--   shown too, as an upper bound.
--
-- Months: 2020-11, 2020-12 and 2021-01 are all complete in the sample, so each
-- row is a true calendar month and can be read as "per month" directly.
-- If mobile is already ahead of desktop in a month, the gap is floored at 0.
--
-- Caveat: this is observational. Mobile and desktop users differ in intent and
-- basket (browse on phone, buy on laptop), so treat the number as an upper
-- bound for what a fix could capture, then validate with an A/B test.
--
-- Output : ecom_funnel.rpt_opportunity_mobile_checkout (one row per month)
-- =============================================================================

CREATE OR REPLACE TABLE ecom_funnel.rpt_opportunity_mobile_checkout AS
WITH monthly AS (
  SELECT
    FORMAT_DATE('%Y-%m', session_date)                         AS month,
    device_category,
    COUNTIF(reached_begin_checkout)                            AS checkout_sessions,
    COUNTIF(reached_purchase)                                  AS orders,
    SUM(IF(reached_purchase, revenue_usd, 0))                  AS revenue_usd
  FROM ecom_funnel.sessions
  WHERE device_category IN ('mobile', 'desktop')
  GROUP BY month, device_category
),
rates AS (
  SELECT
    *,
    SAFE_DIVIDE(orders, checkout_sessions) AS checkout_conversion,
    SAFE_DIVIDE(revenue_usd, orders)       AS aov_usd
  FROM monthly
),
paired AS (
  SELECT
    m.month,
    m.checkout_sessions        AS mobile_checkout_sessions,
    m.orders                   AS mobile_orders,
    m.revenue_usd              AS mobile_revenue_usd,
    m.checkout_conversion      AS mobile_checkout_conversion,
    d.checkout_conversion      AS desktop_checkout_conversion,
    m.aov_usd                  AS mobile_aov_usd,
    d.aov_usd                  AS desktop_aov_usd
  FROM rates AS m
  JOIN rates AS d
    ON  d.month = m.month
    AND m.device_category = 'mobile'
    AND d.device_category = 'desktop'
),
sized AS (
  SELECT
    *,
    desktop_checkout_conversion - mobile_checkout_conversion AS conversion_gap,
    mobile_checkout_sessions
      * GREATEST(desktop_checkout_conversion - mobile_checkout_conversion, 0) AS incremental_orders
  FROM paired
)
SELECT
  *,
  incremental_orders * mobile_aov_usd  AS incremental_revenue_usd,          -- conservative
  incremental_orders * desktop_aov_usd AS incremental_revenue_usd_desktop_aov  -- upper bound
FROM sized
ORDER BY month;
