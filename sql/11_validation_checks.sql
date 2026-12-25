-- =============================================================================
-- 11_validation_checks.sql
-- Sanity checks. Run after the build steps and before trusting any number.
--
-- status values
--   PASS : observed equals expected
--   FAIL : observed differs from expected  -> investigate
--   INFO : context only, no pass/fail (e.g. how our sessions compare to GA's)
-- =============================================================================

WITH checks AS (
  -- Every event made it into the sessionized table, none were duplicated.
  SELECT 'events_flat rows = events_sessionized rows' AS check_name,
         (SELECT COUNT(*) FROM ecom_funnel.events_sessionized) AS observed,
         (SELECT COUNT(*) FROM ecom_funnel.events_flat)        AS expected,
         'EXACT' AS rule

  UNION ALL
  -- No gap inside a session exceeds the timeout. (The first event of a session
  -- carries the gap that opened it, so exclude it.)
  SELECT 'events inside a session with gap > 30 min (must be 0)',
         (SELECT COUNT(*)
            FROM ecom_funnel.events_sessionized AS e
            JOIN ecom_funnel.sessions AS s USING (session_id)
           WHERE e.gap_sec > 30 * 60
             AND e.event_ts > s.session_start_ts),
         0, 'EXACT'

  UNION ALL
  -- Session rows add back up to the event table.
  SELECT 'sum(sessions.n_events) = events_flat rows',
         (SELECT SUM(n_events) FROM ecom_funnel.sessions),
         (SELECT COUNT(*) FROM ecom_funnel.events_flat),
         'EXACT'

  UNION ALL
  -- Revenue is conserved from events to sessions.
  SELECT 'revenue difference: sessions minus events, USD (must be 0)',
         (SELECT ROUND(
                   (SELECT SUM(revenue_usd) FROM ecom_funnel.sessions)
                 - (SELECT SUM(purchase_revenue_usd) FROM ecom_funnel.events_flat), 2)),
         0,
         'EXACT'

  UNION ALL
  -- After de-duplication each usable transaction id appears once.
  SELECT 'duplicate transaction ids remaining (must be 0)',
         (SELECT COUNT(*) FROM (
            SELECT transaction_id
              FROM ecom_funnel.events_flat
             WHERE transaction_id IS NOT NULL
             GROUP BY transaction_id
            HAVING COUNT(*) > 1)),
         0, 'EXACT'

  UNION ALL
  -- The strict funnel must never increase from one step to the next.
  SELECT 'strict funnel steps that increase (must be 0)',
         (SELECT COUNT(*) FROM ecom_funnel.rpt_funnel
           WHERE view_item > sessions
              OR add_to_cart > view_item
              OR begin_checkout > add_to_cart
              OR add_payment_info > begin_checkout
              OR purchase > add_payment_info),
         0, 'EXACT'

  UNION ALL
  -- Cohort week 0 is 100% by construction.
  SELECT 'cohort cells with week-0 retention != 100% (must be 0)',
         (SELECT COUNT(*) FROM ecom_funnel.rpt_cohort_retention
           WHERE weeks_since = 0 AND ROUND(retention, 6) != 1),
         0, 'EXACT'

  UNION ALL
  -- ---- INFO rows: context to look at, not to pass/fail ---------------------
  SELECT 'info: sessions built by our 30-min rule',
         (SELECT COUNT(*) FROM ecom_funnel.sessions), NULL, 'INFO'

  UNION ALL
  -- GA labels sessions with its own ga_session_id. Rules differ slightly (GA
  -- also splits sessions at midnight and on campaign change), so expect the
  -- same ballpark, not equality.
  SELECT 'info: distinct (user, ga_session_id) pairs in raw data',
         (SELECT COUNT(DISTINCT CONCAT(user_pseudo_id, '.', CAST(ga_session_id AS STRING)))
            FROM ecom_funnel.events_flat
           WHERE ga_session_id IS NOT NULL),
         NULL, 'INFO'

  UNION ALL
  -- Open-funnel anomalies: a later step fired without an earlier one.
  SELECT 'info: sessions with purchase but no begin_checkout',
         (SELECT COUNTIF(has_purchase AND NOT has_begin_checkout) FROM ecom_funnel.sessions),
         NULL, 'INFO'

  UNION ALL
  SELECT 'info: sessions with add_to_cart but no view_item',
         (SELECT COUNTIF(has_add_to_cart AND NOT has_view_item) FROM ecom_funnel.sessions),
         NULL, 'INFO'

  UNION ALL
  SELECT 'info: purchase events with no usable transaction id',
         (SELECT COUNTIF(transaction_id IS NULL) FROM ecom_funnel.events_flat WHERE event_name = 'purchase'),
         NULL, 'INFO'
)
SELECT
  check_name,
  observed,
  expected,
  CASE
    WHEN rule = 'INFO'                  THEN 'INFO'
    WHEN observed = expected            THEN 'PASS'
    ELSE 'FAIL'
  END AS status
FROM checks;
