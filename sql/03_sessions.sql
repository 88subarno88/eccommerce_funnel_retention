-- =============================================================================
-- 03_sessions.sql
-- Collapse events into one row per session, with funnel flags and revenue.
--
-- Two kinds of funnel flags are produced here and reused everywhere:
--   has_<step>      OPEN   : the session fired that event at least once.
--   reached_<step>  STRICT : the session fired that event AND every earlier
--                            funnel step (order inside the session is ignored).
--
-- Why both?  Real sessions skip steps (e.g. add to cart straight from a list
-- page without a view_item event, or purchase without add_payment_info), so an
-- OPEN funnel can show a later step with MORE sessions than the one before it.
-- The STRICT funnel is monotonic by construction and is what every conversion
-- rate and revenue sizing in this project uses.
--
-- Funnel steps:
--   session (every session; the "session_start" step) -> view_item ->
--   add_to_cart -> begin_checkout -> add_payment_info -> purchase
--
-- Segment attributes (device / source / country) are taken from the FIRST event
-- of the session. traffic_source is the user's first-touch acquisition source.
--
-- Output : ecom_funnel.sessions  (one row per session)
-- =============================================================================

CREATE OR REPLACE TABLE ecom_funnel.sessions AS
WITH per_session AS (
  SELECT
    session_id,
    user_pseudo_id,
    session_seq,                                   -- 1 = the user's first session in the data
    MIN(event_ts)                                  AS session_start_ts,
    MAX(event_ts)                                  AS session_end_ts,
    TIMESTAMP_DIFF(MAX(event_ts), MIN(event_ts), SECOND) AS duration_sec,
    MIN(event_date)                                AS session_date,
    COUNT(*)                                       AS n_events,

    ARRAY_AGG(device_category ORDER BY event_ts, event_name LIMIT 1)[OFFSET(0)] AS device_category,
    ARRAY_AGG(country         ORDER BY event_ts, event_name LIMIT 1)[OFFSET(0)] AS country,
    ARRAY_AGG(traffic_source  ORDER BY event_ts, event_name LIMIT 1)[OFFSET(0)] AS traffic_source,
    ARRAY_AGG(traffic_medium  ORDER BY event_ts, event_name LIMIT 1)[OFFSET(0)] AS traffic_medium,

    LOGICAL_OR(event_name = 'first_visit')         AS has_first_visit,
    LOGICAL_OR(event_name = 'view_item')           AS has_view_item,
    LOGICAL_OR(event_name = 'add_to_cart')         AS has_add_to_cart,
    LOGICAL_OR(event_name = 'begin_checkout')      AS has_begin_checkout,
    LOGICAL_OR(event_name = 'add_payment_info')    AS has_add_payment_info,
    LOGICAL_OR(event_name = 'purchase')            AS has_purchase,

    COUNTIF(event_name = 'purchase')               AS purchases,
    SUM(purchase_revenue_usd)                      AS revenue_usd
  FROM ecom_funnel.events_sessionized
  GROUP BY session_id, user_pseudo_id, session_seq
)
SELECT
  *,
  -- STRICT (cumulative) funnel flags
  has_view_item                                                   AS reached_view_item,
  has_view_item AND has_add_to_cart                               AS reached_add_to_cart,
  has_view_item AND has_add_to_cart AND has_begin_checkout        AS reached_begin_checkout,
  has_view_item AND has_add_to_cart AND has_begin_checkout
    AND has_add_payment_info                                      AS reached_add_payment_info,
  has_view_item AND has_add_to_cart AND has_begin_checkout
    AND has_add_payment_info AND has_purchase                     AS reached_purchase
FROM per_session;
