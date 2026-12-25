-- =============================================================================
-- 10_session_timeout_sensitivity.sql
-- How much does the 30-minute session timeout matter?
--
-- For a range of timeouts, count the sessions the same event stream would
-- produce: one session per user plus one for every gap longer than the timeout.
-- If the session count barely moves around 30 minutes, the choice is not
-- driving the results. A steep curve would mean the definition needs defending.
--
-- Uses the same distinct (user, timestamp) logic as 02_sessionize.sql.
--
-- Output : ecom_funnel.rpt_session_timeout_sensitivity
-- =============================================================================

CREATE OR REPLACE TABLE ecom_funnel.rpt_session_timeout_sensitivity AS
WITH user_ts AS (
  SELECT DISTINCT user_pseudo_id, event_ts
  FROM ecom_funnel.events_flat
),
gaps AS (
  SELECT
    TIMESTAMP_DIFF(
      event_ts,
      LAG(event_ts) OVER (PARTITION BY user_pseudo_id ORDER BY event_ts),
      MICROSECOND) / 1e6 AS gap_sec
  FROM user_ts
)
SELECT
  timeout_minutes,
  COUNTIF(gap_sec IS NULL OR gap_sec > timeout_minutes * 60) AS sessions,
  SAFE_DIVIDE(
    COUNTIF(gap_sec IS NULL OR gap_sec > timeout_minutes * 60),
    COUNTIF(gap_sec IS NULL OR gap_sec > 30 * 60))           AS sessions_vs_30min
FROM gaps
CROSS JOIN UNNEST([1, 5, 10, 15, 30, 60, 120]) AS timeout_minutes
GROUP BY timeout_minutes
ORDER BY timeout_minutes;
