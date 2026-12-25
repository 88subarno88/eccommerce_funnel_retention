-- =============================================================================
-- 02_sessionize.sql
-- Sessionization in pure SQL: a new session starts when the gap since the
-- user's previous event is longer than 30 minutes.
--
-- Technique (the classic "gaps and islands" pattern):
--   1. LAG() gives the previous timestamp per user  -> gap in seconds.
--   2. Flag a row 1 if it is the user's first event or the gap > timeout.
--   3. A running SUM() OVER of the flags turns "session starts" into a
--      session number per user (1, 2, 3, ...).
--   4. session_id = user_pseudo_id + '.' + session number.
--
-- Tie handling: several events can share one microsecond timestamp. Steps 1-3
-- are therefore run on the DISTINCT (user, timestamp) pairs, which gives every
-- row in the window a unique sort key, so the result is deterministic. The
-- session number is then joined back onto every event.
--
-- Output : ecom_funnel.events_sessionized  (events_flat + gap_sec,
--                                           session_seq, session_id)
-- =============================================================================

DECLARE session_timeout_sec FLOAT64 DEFAULT 30 * 60;   -- 30 minutes

CREATE OR REPLACE TABLE ecom_funnel.events_sessionized AS
WITH user_ts AS (
  SELECT DISTINCT user_pseudo_id, event_ts
  FROM ecom_funnel.events_flat
),
gaps AS (
  SELECT
    user_pseudo_id,
    event_ts,
    TIMESTAMP_DIFF(
      event_ts,
      LAG(event_ts) OVER (PARTITION BY user_pseudo_id ORDER BY event_ts),
      MICROSECOND) / 1e6                                   AS gap_sec
  FROM user_ts
),
numbered AS (
  SELECT
    user_pseudo_id,
    event_ts,
    gap_sec,
    SUM(IF(gap_sec IS NULL OR gap_sec > session_timeout_sec, 1, 0))
      OVER (PARTITION BY user_pseudo_id
            ORDER BY event_ts
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS session_seq
  FROM gaps
)
SELECT
  e.*,
  n.gap_sec,
  n.session_seq,
  CONCAT(e.user_pseudo_id, '.', CAST(n.session_seq AS STRING)) AS session_id
FROM ecom_funnel.events_flat AS e
JOIN numbered AS n
  ON  n.user_pseudo_id = e.user_pseudo_id
  AND n.event_ts       = e.event_ts;
