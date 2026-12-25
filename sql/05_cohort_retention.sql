-- =============================================================================
-- 05_cohort_retention.sql
-- Weekly cohort retention matrix (first-visit week x weeks since).
--
-- Definitions
--   * New user   : a user with a first_visit event inside the data window.
--                  Users who first visited before 2020-11-01 are left out on
--                  purpose: their true first week is unknown (left-censored).
--   * Cohort week: the week (Sunday start) of the user's first session.
--   * Active     : the user had at least one session starting in that week.
--   * Week 0     : the cohort week itself, so week-0 retention is 100%.
--
-- Window
--   2020-11-01 is a Sunday, so 13 full Sunday-start weeks cover 2020-11-01 ..
--   2021-01-30. The single leftover day (2021-01-31) would form a 1-day week,
--   so it is excluded. The last full week starts on 2021-01-24, and a cell is
--   only reported if its calendar week has fully elapsed inside the data.
--
-- Output : ecom_funnel.rpt_cohort_retention
--          (cohort_week, weeks_since, cohort_size, active_users, retention)
--          Pivot it as a heatmap: rows = cohort_week, columns = weeks_since.
-- =============================================================================

CREATE OR REPLACE TABLE ecom_funnel.rpt_cohort_retention AS
WITH user_weeks AS (
  SELECT
    user_pseudo_id,
    DATE_TRUNC(session_date, WEEK(SUNDAY)) AS active_week
  FROM ecom_funnel.sessions
  WHERE session_date <= DATE '2021-01-30'
  GROUP BY user_pseudo_id, active_week
),
new_users AS (
  SELECT user_pseudo_id
  FROM ecom_funnel.sessions
  GROUP BY user_pseudo_id
  HAVING LOGICAL_OR(has_first_visit)
),
cohorts AS (
  SELECT
    uw.user_pseudo_id,
    MIN(uw.active_week) AS cohort_week
  FROM user_weeks AS uw
  JOIN new_users  AS nu USING (user_pseudo_id)
  GROUP BY uw.user_pseudo_id
),
cohort_sizes AS (
  SELECT cohort_week, COUNT(*) AS cohort_size
  FROM cohorts
  GROUP BY cohort_week
),
retained AS (
  SELECT
    c.cohort_week,
    DATE_DIFF(uw.active_week, c.cohort_week, WEEK) AS weeks_since,
    COUNT(*)                                       AS active_users
  FROM cohorts    AS c
  JOIN user_weeks AS uw USING (user_pseudo_id)
  GROUP BY c.cohort_week, weeks_since
)
SELECT
  cs.cohort_week,
  w                                         AS weeks_since,
  cs.cohort_size,
  COALESCE(r.active_users, 0)               AS active_users,
  SAFE_DIVIDE(COALESCE(r.active_users, 0), cs.cohort_size) AS retention
FROM cohort_sizes AS cs
CROSS JOIN UNNEST(GENERATE_ARRAY(0, 12)) AS w     -- full grid, so zeros show up
LEFT JOIN retained AS r
  ON  r.cohort_week = cs.cohort_week
  AND r.weeks_since = w
WHERE DATE_ADD(cs.cohort_week, INTERVAL w * 7 DAY) <= DATE '2021-01-24'
ORDER BY cs.cohort_week, w;
