-- =============================================================================
-- 12_dashboard_funnel_long.sql
-- Funnel tables reshaped to one row per step, for dashboards.
--
-- rpt_funnel (sessions) and rpt_funnel_users (users) are wide: one column per
-- step. BI tools such as Looker Studio chart a funnel as bars from a long table
-- (step on the axis, count as the metric), so this stacks both into one table.
--
-- Columns
--   funnel_level        'session' or 'user'
--   dimension, segment  as in the source tables ('overall'/'all', 'device'/..)
--   step_no, step_name  1 = entry (sessions or users) .. 6 = purchase
--   entities            count reaching the step (strict / ordered definition)
--   conv_from_previous  entities / previous step
--   conv_from_start     entities / step 1
--
-- Output : ecom_funnel.rpt_funnel_long
-- =============================================================================

CREATE OR REPLACE TABLE ecom_funnel.rpt_funnel_long AS
WITH wide AS (
  SELECT 'session' AS funnel_level, dimension, segment,
         sessions AS entry, view_item, add_to_cart, begin_checkout,
         add_payment_info, purchase
  FROM ecom_funnel.rpt_funnel
  UNION ALL
  SELECT 'user', dimension, segment,
         users, view_item, add_to_cart, begin_checkout,
         add_payment_info, purchase
  FROM ecom_funnel.rpt_funnel_users
),
long AS (
  SELECT w.funnel_level, w.dimension, w.segment, s.step_no, s.step_name, s.entities, w.entry
  FROM wide AS w,
  UNNEST([
    STRUCT(1 AS step_no, '1 Entry' AS step_name, w.entry AS entities),
    STRUCT(2, '2 View item',        w.view_item),
    STRUCT(3, '3 Add to cart',      w.add_to_cart),
    STRUCT(4, '4 Begin checkout',   w.begin_checkout),
    STRUCT(5, '5 Add payment info', w.add_payment_info),
    STRUCT(6, '6 Purchase',         w.purchase)
  ]) AS s
)
SELECT
  funnel_level,
  dimension,
  segment,
  step_no,
  step_name,
  entities,
  SAFE_DIVIDE(entities, LAG(entities) OVER (
    PARTITION BY funnel_level, dimension, segment ORDER BY step_no)) AS conv_from_previous,
  SAFE_DIVIDE(entities, entry)                                      AS conv_from_start
FROM long
ORDER BY funnel_level, dimension, segment, step_no;
