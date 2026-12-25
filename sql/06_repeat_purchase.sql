-- =============================================================================
-- 06_repeat_purchase.sql
-- Time to second purchase.
--
-- Unit = a PURCHASE SESSION, not a purchase event.
--   On the first run, 234 of 547 "second purchases" sat in the same session as
--   the first one (split or duplicated orders, minutes apart). That is not a
--   customer coming back, so all purchase events in one session are merged into
--   one purchase occasion (timestamp = first purchase event in that session).
--   A "second purchase" therefore always happens in a later session.
--
-- Method: rank each user's purchase sessions with ROW_NUMBER(), then SELF-JOIN
-- the ranked table to itself (occasion #1 joined to occasion #2, same user).
--
-- Caveat: the sample is only ~3 months long, so long gaps are cut off
-- (right-censoring). Someone who bought for the first time in late January has
-- had no chance to buy again inside the data. The summary table therefore also
-- reports a "fair" 30-day repeat rate that only counts first purchasers who
-- had at least 30 days of follow-up.
--
-- Outputs
--   ecom_funnel.rpt_time_to_second_purchase : distribution in gap buckets
--   ecom_funnel.rpt_repeat_purchase_summary : headline numbers (one row)
-- =============================================================================

-- ---- 1) Distribution of the gap between purchase #1 and purchase #2 --------
CREATE OR REPLACE TABLE ecom_funnel.rpt_time_to_second_purchase AS
WITH purchase_sessions AS (
  SELECT user_pseudo_id, session_id, MIN(event_ts) AS event_ts
  FROM ecom_funnel.events_sessionized
  WHERE event_name = 'purchase'
  GROUP BY user_pseudo_id, session_id
),
purchases AS (
  SELECT
    user_pseudo_id,
    event_ts,
    ROW_NUMBER() OVER (PARTITION BY user_pseudo_id ORDER BY event_ts) AS purchase_no
  FROM purchase_sessions
),
pairs AS (
  SELECT
    p1.user_pseudo_id,
    TIMESTAMP_DIFF(p2.event_ts, p1.event_ts, SECOND) / 86400 AS days_to_second
  FROM purchases AS p1
  JOIN purchases AS p2
    ON  p2.user_pseudo_id = p1.user_pseudo_id
    AND p1.purchase_no = 1
    AND p2.purchase_no = 2
),
bucketed AS (
  SELECT
    user_pseudo_id,
    days_to_second,
    CASE
      WHEN days_to_second <  1 THEN 1
      WHEN days_to_second <  7 THEN 2
      WHEN days_to_second < 14 THEN 3
      WHEN days_to_second < 30 THEN 4
      WHEN days_to_second < 60 THEN 5
      ELSE 6
    END AS bucket_order
  FROM pairs
)
SELECT
  bucket_order,
  CASE bucket_order
    WHEN 1 THEN '< 1 day'
    WHEN 2 THEN '1-6 days'
    WHEN 3 THEN '7-13 days'
    WHEN 4 THEN '14-29 days'
    WHEN 5 THEN '30-59 days'
    ELSE        '60+ days'
  END                                              AS gap_bucket,
  COUNT(*)                                         AS users,
  SAFE_DIVIDE(COUNT(*), SUM(COUNT(*)) OVER ())     AS share_of_repeat_buyers
FROM bucketed
GROUP BY bucket_order
ORDER BY bucket_order;

-- ---- 2) Headline repeat-purchase numbers -----------------------------------
CREATE OR REPLACE TABLE ecom_funnel.rpt_repeat_purchase_summary AS
WITH purchase_sessions AS (
  SELECT user_pseudo_id, session_id, MIN(event_ts) AS event_ts
  FROM ecom_funnel.events_sessionized
  WHERE event_name = 'purchase'
  GROUP BY user_pseudo_id, session_id
),
purchases AS (
  SELECT
    user_pseudo_id,
    event_ts,
    ROW_NUMBER() OVER (PARTITION BY user_pseudo_id ORDER BY event_ts) AS purchase_no
  FROM purchase_sessions
),
joined AS (
  SELECT
    p1.user_pseudo_id,
    p1.event_ts AS first_ts,
    p2.event_ts AS second_ts,
    TIMESTAMP_DIFF(p2.event_ts, p1.event_ts, SECOND) / 86400 AS days_to_second
  FROM purchases AS p1
  LEFT JOIN purchases AS p2
    ON  p2.user_pseudo_id = p1.user_pseudo_id
    AND p2.purchase_no = 2
  WHERE p1.purchase_no = 1
),
data_end AS (
  SELECT MAX(event_ts) AS end_ts FROM ecom_funnel.events_flat
)
SELECT
  COUNT(*)                                                    AS purchasers,
  COUNTIF(second_ts IS NOT NULL)                              AS repeat_purchasers,
  SAFE_DIVIDE(COUNTIF(second_ts IS NOT NULL), COUNT(*))       AS repeat_rate_raw,
  -- Only first purchasers with >= 30 days of follow-up in the data:
  COUNTIF(first_ts <= TIMESTAMP_SUB(end_ts, INTERVAL 30 DAY)) AS purchasers_with_30d_followup,
  SAFE_DIVIDE(
    COUNTIF(first_ts <= TIMESTAMP_SUB(end_ts, INTERVAL 30 DAY) AND days_to_second <= 30),
    COUNTIF(first_ts <= TIMESTAMP_SUB(end_ts, INTERVAL 30 DAY))) AS repeat_rate_30d,
  APPROX_QUANTILES(days_to_second, 100)[OFFSET(25)]           AS p25_days_to_second,
  APPROX_QUANTILES(days_to_second, 100)[OFFSET(50)]           AS median_days_to_second,
  APPROX_QUANTILES(days_to_second, 100)[OFFSET(75)]           AS p75_days_to_second
FROM joined
CROSS JOIN data_end;
