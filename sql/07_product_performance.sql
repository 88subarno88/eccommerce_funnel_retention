-- =============================================================================
-- 07_product_performance.sql
-- Which products attract attention but fail to convert?
--
-- Data quirks in this sample (found on the first run)
--   * item_id is NOT consistent across events: view_item / add_to_cart use SKUs
--     like 'GGOEAHPL130910', purchase uses numeric ids like '9195198'. Keying on
--     item_id matches nothing, so items are keyed on item_name instead.
--   * view_item and add_to_cart events often carry many items each (median 12),
--     so "viewed item X" means "item X was in a viewed item list". Treat the
--     item-level rates as relative signals between items, not exact rates.
--
-- Grain: one row per (session, item_name), then rolled up to one row per item.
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
--   Only items with at least 100 view sessions are scored (noisy rates otherwise).
--   "High interest" = views in the top quartile (p75+) of scored items.
--   An item is flagged when its view_to_purchase_rate is in the bottom quartile
--   (below p25) of the HIGH-INTEREST items only.
--   Why compare inside the top group: across all items, views and conversion
--   are strongly negatively related (rank corr about -0.65 on this data), largely
--   because popular items sit in many multi-item view events. Against an
--   all-items median almost every popular item looks "bad" (90 of 97 did), which
--   is not a usable watch-list. Comparing popular items with each other is fair.
--
-- Output : ecom_funnel.rpt_product_performance
-- =============================================================================

CREATE OR REPLACE TABLE ecom_funnel.rpt_product_performance AS
WITH item_events AS (
  SELECT
    e.session_id,
    e.event_name,
    i.item_name,
    i.item_category,
    COALESCE(i.item_revenue_in_usd, i.price_in_usd * i.quantity, 0) AS line_revenue_usd,
    COALESCE(i.quantity, 0)                                         AS units
  FROM ecom_funnel.events_sessionized AS e,
       UNNEST(e.items) AS i
  WHERE e.event_name IN ('view_item', 'add_to_cart', 'purchase')
    AND i.item_name IS NOT NULL
    AND i.item_name NOT IN ('', '(not set)')
),
session_item AS (
  SELECT
    session_id,
    item_name,
    MAX(item_category)                                      AS item_category,
    LOGICAL_OR(event_name = 'view_item')                    AS viewed,
    LOGICAL_OR(event_name = 'add_to_cart')                  AS carted,
    LOGICAL_OR(event_name = 'purchase')                     AS purchased,
    SUM(IF(event_name = 'purchase', line_revenue_usd, 0))   AS revenue_usd,
    SUM(IF(event_name = 'purchase', units, 0))              AS units
  FROM item_events
  GROUP BY session_id, item_name
),
per_item AS (
  SELECT
    item_name,
    MAX(item_category)                AS item_category,
    COUNTIF(viewed)                   AS view_sessions,
    COUNTIF(viewed AND carted)        AS view_to_cart_sessions,
    COUNTIF(viewed AND purchased)     AS view_to_purchase_sessions,
    COUNTIF(purchased)                AS purchase_sessions,
    SUM(revenue_usd)                  AS revenue_usd,
    SUM(units)                        AS units
  FROM session_item
  GROUP BY item_name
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
    PERCENTILE_CONT(view_sessions, 0.75) OVER () AS p75_view_sessions
  FROM qualified
),
top_group AS (
  SELECT
    *,
    view_sessions >= p75_view_sessions AS high_interest
  FROM thresholds
),
peer_threshold AS (
  SELECT
    *,
    -- p25 of conversion among high-interest items (same value on every row).
    MAX(IF(high_interest, p25_in_group, NULL)) OVER () AS p25_rate_high_interest
  FROM (
    SELECT
      *,
      PERCENTILE_CONT(view_to_purchase_rate, 0.25)
        OVER (PARTITION BY high_interest) AS p25_in_group
    FROM top_group
  )
)
SELECT
  * EXCEPT (p75_view_sessions, p25_in_group, p25_rate_high_interest),
  p75_view_sessions,
  p25_rate_high_interest,
  (high_interest
   AND view_to_purchase_rate < p25_rate_high_interest) AS high_interest_low_conversion
FROM peer_threshold
ORDER BY view_sessions DESC;
