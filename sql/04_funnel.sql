-- =============================================================================
-- 04_funnel.sql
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
