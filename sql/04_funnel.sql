-- =============================================================================
-- 04_funnel.sql  (1) session funnel  (2) user funnel, further below
-- Funnel conversion, overall and split by device / traffic source / country.
--
--   session -> view_item -> add_to_cart -> begin_checkout ->
--   add_payment_info -> purchase
--
-- Columns
--   <step>        STRICT count: sessions that reached this step and all earlier
--                 ones (see 03_sessions.sql, reached_* flags).
--   open_<step>   OPEN count: sessions that fired the event at all. Compare it
--                 with the strict count to see how often steps are skipped.
--   cr_<step>     step-to-step conversion (strict count / previous step).
--   cr_overall    purchases / sessions.
--
-- traffic_source and country have a long tail, so only the 10 biggest values
-- (by session count) are kept; everything else is grouped as 'Other'.
--
-- Output : ecom_funnel.rpt_funnel  (long over dimension / segment)
-- =============================================================================

CREATE OR REPLACE TABLE ecom_funnel.rpt_funnel AS
WITH top_sources AS (
  SELECT traffic_source
  FROM ecom_funnel.sessions
  GROUP BY traffic_source
  ORDER BY COUNT(*) DESC
  LIMIT 10
),
top_countries AS (
  SELECT country
  FROM ecom_funnel.sessions
  GROUP BY country
  ORDER BY COUNT(*) DESC
  LIMIT 10
),
labeled AS (
  SELECT
    s.*,
    IF(ts.traffic_source IS NULL, 'Other', s.traffic_source) AS source_label,
    IF(tc.country        IS NULL, 'Other', s.country)        AS country_label
  FROM ecom_funnel.sessions AS s
  LEFT JOIN top_sources   AS ts ON ts.traffic_source = s.traffic_source
  LEFT JOIN top_countries AS tc ON tc.country        = s.country
),
-- Every session is repeated once per dimension so a single GROUP BY builds
-- the overall funnel and all three splits together.
segmented AS (
  SELECT d.dimension, d.segment, l.*
  FROM labeled AS l,
  UNNEST([
    STRUCT('overall' AS dimension, 'all' AS segment),
    STRUCT('device',         l.device_category),
    STRUCT('traffic_source', l.source_label),
    STRUCT('country',        l.country_label)
  ]) AS d
),
agg AS (
  SELECT
    dimension,
    segment,
    COUNT(*)                          AS sessions,
    COUNTIF(reached_view_item)        AS view_item,
    COUNTIF(reached_add_to_cart)      AS add_to_cart,
    COUNTIF(reached_begin_checkout)   AS begin_checkout,
    COUNTIF(reached_add_payment_info) AS add_payment_info,
    COUNTIF(reached_purchase)         AS purchase,
    COUNTIF(has_view_item)            AS open_view_item,
    COUNTIF(has_add_to_cart)          AS open_add_to_cart,
    COUNTIF(has_begin_checkout)       AS open_begin_checkout,
    COUNTIF(has_add_payment_info)     AS open_add_payment_info,
    COUNTIF(has_purchase)             AS open_purchase
  FROM segmented
  GROUP BY dimension, segment
)
SELECT
  *,
  SAFE_DIVIDE(view_item,        sessions)         AS cr_view_item,
  SAFE_DIVIDE(add_to_cart,      view_item)        AS cr_add_to_cart,
  SAFE_DIVIDE(begin_checkout,   add_to_cart)      AS cr_begin_checkout,
  SAFE_DIVIDE(add_payment_info, begin_checkout)   AS cr_add_payment_info,
  SAFE_DIVIDE(purchase,         add_payment_info) AS cr_purchase,
  SAFE_DIVIDE(purchase,         sessions)         AS cr_overall
FROM agg
ORDER BY dimension, sessions DESC;

-- =============================================================================
-- 2) USER-LEVEL funnel across sessions (ordered)
--
-- Why: the session funnel only sees one visit. On the first run 41% of purchase
-- sessions failed the strict session funnel, mostly because people add to cart
-- in one visit and check out in a later one. This funnel follows the USER over
-- the whole window and also enforces ORDER:
--
--   step n is reached if the user fired step n at or after the moment they
--   first reached step n-1   (chained MIN timestamps, one CTE per step).
--
-- Taking the earliest qualifying event at every step is enough: if any ordered
-- path exists, the earliest-first path exists too.
--
-- Columns mirror rpt_funnel, with `users` instead of `sessions`. open_<step>
-- counts users who fired the event at all; revenue_usd is the purchase revenue
-- of users who reached purchase, from their first ordered purchase onward.
-- Device = device of the user's first session.
--
-- Output : ecom_funnel.rpt_funnel_users (overall + device)
-- =============================================================================

CREATE OR REPLACE TABLE ecom_funnel.rpt_funnel_users AS
WITH step_events AS (
  SELECT user_pseudo_id, event_name, event_ts, purchase_revenue_usd
  FROM ecom_funnel.events_flat
  WHERE event_name IN ('view_item', 'add_to_cart', 'begin_checkout',
                       'add_payment_info', 'purchase')
),
users AS (
  SELECT
    user_pseudo_id,
    ARRAY_AGG(device_category ORDER BY session_start_ts LIMIT 1)[OFFSET(0)] AS device_category
  FROM ecom_funnel.sessions
  GROUP BY user_pseudo_id
),
s2 AS (   -- view_item
  SELECT user_pseudo_id, MIN(event_ts) AS ts
  FROM step_events
  WHERE event_name = 'view_item'
  GROUP BY user_pseudo_id
),
s3 AS (   -- add_to_cart at/after first view_item
  SELECT e.user_pseudo_id, MIN(e.event_ts) AS ts
  FROM step_events AS e
  JOIN s2 ON s2.user_pseudo_id = e.user_pseudo_id
  WHERE e.event_name = 'add_to_cart' AND e.event_ts >= s2.ts
  GROUP BY e.user_pseudo_id
),
s4 AS (   -- begin_checkout at/after that add_to_cart
  SELECT e.user_pseudo_id, MIN(e.event_ts) AS ts
  FROM step_events AS e
  JOIN s3 ON s3.user_pseudo_id = e.user_pseudo_id
  WHERE e.event_name = 'begin_checkout' AND e.event_ts >= s3.ts
  GROUP BY e.user_pseudo_id
),
s5 AS (   -- add_payment_info at/after that begin_checkout
  SELECT e.user_pseudo_id, MIN(e.event_ts) AS ts
  FROM step_events AS e
  JOIN s4 ON s4.user_pseudo_id = e.user_pseudo_id
  WHERE e.event_name = 'add_payment_info' AND e.event_ts >= s4.ts
  GROUP BY e.user_pseudo_id
),
s6 AS (   -- purchase at/after that add_payment_info
  SELECT e.user_pseudo_id, MIN(e.event_ts) AS ts
  FROM step_events AS e
  JOIN s5 ON s5.user_pseudo_id = e.user_pseudo_id
  WHERE e.event_name = 'purchase' AND e.event_ts >= s5.ts
  GROUP BY e.user_pseudo_id
),
buyer_revenue AS (
  SELECT e.user_pseudo_id, SUM(e.purchase_revenue_usd) AS revenue_usd
  FROM step_events AS e
  JOIN s6 ON s6.user_pseudo_id = e.user_pseudo_id
  WHERE e.event_name = 'purchase' AND e.event_ts >= s6.ts
  GROUP BY e.user_pseudo_id
),
any_step AS (
  SELECT
    user_pseudo_id,
    LOGICAL_OR(event_name = 'view_item')        AS has_view_item,
    LOGICAL_OR(event_name = 'add_to_cart')      AS has_add_to_cart,
    LOGICAL_OR(event_name = 'begin_checkout')   AS has_begin_checkout,
    LOGICAL_OR(event_name = 'add_payment_info') AS has_add_payment_info,
    LOGICAL_OR(event_name = 'purchase')         AS has_purchase
  FROM step_events
  GROUP BY user_pseudo_id
),
flags AS (
  SELECT
    u.user_pseudo_id,
    u.device_category,
    s2.ts IS NOT NULL AS reached_view_item,
    s3.ts IS NOT NULL AS reached_add_to_cart,
    s4.ts IS NOT NULL AS reached_begin_checkout,
    s5.ts IS NOT NULL AS reached_add_payment_info,
    s6.ts IS NOT NULL AS reached_purchase,
    COALESCE(a.has_view_item, FALSE)        AS has_view_item,
    COALESCE(a.has_add_to_cart, FALSE)      AS has_add_to_cart,
    COALESCE(a.has_begin_checkout, FALSE)   AS has_begin_checkout,
    COALESCE(a.has_add_payment_info, FALSE) AS has_add_payment_info,
    COALESCE(a.has_purchase, FALSE)         AS has_purchase,
    COALESCE(r.revenue_usd, 0)              AS revenue_usd
  FROM users AS u
  LEFT JOIN s2            ON s2.user_pseudo_id = u.user_pseudo_id
  LEFT JOIN s3            ON s3.user_pseudo_id = u.user_pseudo_id
  LEFT JOIN s4            ON s4.user_pseudo_id = u.user_pseudo_id
  LEFT JOIN s5            ON s5.user_pseudo_id = u.user_pseudo_id
  LEFT JOIN s6            ON s6.user_pseudo_id = u.user_pseudo_id
  LEFT JOIN any_step AS a ON a.user_pseudo_id  = u.user_pseudo_id
  LEFT JOIN buyer_revenue AS r ON r.user_pseudo_id = u.user_pseudo_id
),
segmented AS (
  SELECT d.dimension, d.segment, f.*
  FROM flags AS f,
  UNNEST([
    STRUCT('overall' AS dimension, 'all' AS segment),
    STRUCT('device', f.device_category)
  ]) AS d
),
agg AS (
  SELECT
    dimension,
    segment,
    COUNT(*)                          AS users,
    COUNTIF(reached_view_item)        AS view_item,
    COUNTIF(reached_add_to_cart)      AS add_to_cart,
    COUNTIF(reached_begin_checkout)   AS begin_checkout,
    COUNTIF(reached_add_payment_info) AS add_payment_info,
    COUNTIF(reached_purchase)         AS purchase,
    COUNTIF(has_view_item)            AS open_view_item,
    COUNTIF(has_add_to_cart)          AS open_add_to_cart,
    COUNTIF(has_begin_checkout)       AS open_begin_checkout,
    COUNTIF(has_add_payment_info)     AS open_add_payment_info,
    COUNTIF(has_purchase)             AS open_purchase,
    SUM(revenue_usd)                  AS revenue_usd
  FROM segmented
  GROUP BY dimension, segment
)
SELECT
  *,
  SAFE_DIVIDE(view_item,        users)            AS cr_view_item,
  SAFE_DIVIDE(add_to_cart,      view_item)        AS cr_add_to_cart,
  SAFE_DIVIDE(begin_checkout,   add_to_cart)      AS cr_begin_checkout,
  SAFE_DIVIDE(add_payment_info, begin_checkout)   AS cr_add_payment_info,
  SAFE_DIVIDE(purchase,         add_payment_info) AS cr_purchase,
  SAFE_DIVIDE(purchase,         users)            AS cr_overall
FROM agg
ORDER BY dimension, users DESC;
