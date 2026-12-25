-- =============================================================================
-- 07_product_performance.sql
-- Which products attract attention but fail to convert?
--
-- Grain: one row per (session, item), then rolled up to one row per item.
--   viewed    : the item appeared in a view_item event in the session
--   carted    : ... in an add_to_cart event
--   purchased : ... in a purchase event
--
-- Metrics (per item)
--   view_sessions            sessions that viewed the item
--   view_to_cart_rate        viewed AND carted  / viewed
--   view_to_purchase_rate    viewed AND bought  / viewed   (same session)
--   revenue_usd, units       from purchase events
--
-- "High interest, low conversion" flag
--   Among items with at least 100 view sessions (to avoid noisy rates), an item
--   is flagged when its views are in the top quartile (p75+) but its
--   view_to_purchase_rate is below the median of all qualifying items. These are
--   the first candidates to check for a pricing, stock, imagery or UX problem.
--
-- Output : ecom_funnel.rpt_product_performance
-- =============================================================================

CREATE OR REPLACE TABLE ecom_funnel.rpt_product_performance AS
WITH item_events AS (
  SELECT
    e.session_id,
    e.event_name,
    i.item_id,
    i.item_name,
    i.item_category,
    COALESCE(i.item_revenue_in_usd, i.price_in_usd * i.quantity, 0) AS line_revenue_usd,
    COALESCE(i.quantity, 0)                                         AS units
  FROM ecom_funnel.events_sessionized AS e,
       UNNEST(e.items) AS i
  WHERE e.event_name IN ('view_item', 'add_to_cart', 'purchase')
    AND i.item_id IS NOT NULL
    AND i.item_id <> '(not set)'
),
session_item AS (
  SELECT
    session_id,
    item_id,
    MAX(item_name)                                          AS item_name,
    MAX(item_category)                                      AS item_category,
    LOGICAL_OR(event_name = 'view_item')                    AS viewed,
    LOGICAL_OR(event_name = 'add_to_cart')                  AS carted,
    LOGICAL_OR(event_name = 'purchase')                     AS purchased,
    SUM(IF(event_name = 'purchase', line_revenue_usd, 0))   AS revenue_usd,
    SUM(IF(event_name = 'purchase', units, 0))              AS units
  FROM item_events
  GROUP BY session_id, item_id
),
per_item AS (
  SELECT
    item_id,
    MAX(item_name)                    AS item_name,
    MAX(item_category)                AS item_category,
    COUNTIF(viewed)                   AS view_sessions,
    COUNTIF(viewed AND carted)        AS view_to_cart_sessions,
    COUNTIF(viewed AND purchased)     AS view_to_purchase_sessions,
    COUNTIF(purchased)                AS purchase_sessions,
    SUM(revenue_usd)                  AS revenue_usd,
    SUM(units)                        AS units
  FROM session_item
  GROUP BY item_id
),
qualified AS (
  SELECT
    *,
    SAFE_DIVIDE(view_to_cart_sessions,     view_sessions) AS view_to_cart_rate,
    SAFE_DIVIDE(view_to_purchase_sessions, view_sessions) AS view_to_purchase_rate
  FROM per_item
  WHERE view_sessions >= 100
),
thresholds AS (
  SELECT
    *,
    PERCENTILE_CONT(view_sessions, 0.75)         OVER () AS p75_view_sessions,
    PERCENTILE_CONT(view_to_purchase_rate, 0.50) OVER () AS median_view_to_purchase_rate
  FROM qualified
)
SELECT
  * EXCEPT (p75_view_sessions, median_view_to_purchase_rate),
  p75_view_sessions,
  median_view_to_purchase_rate,
  (view_sessions >= p75_view_sessions
   AND view_to_purchase_rate < median_view_to_purchase_rate) AS high_interest_low_conversion
FROM thresholds
ORDER BY view_sessions DESC;
