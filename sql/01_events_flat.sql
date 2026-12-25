-- =============================================================================
-- 01_events_flat.sql
-- Flatten the raw GA4 export into one narrow, query-friendly event table.
--
-- Why a flat table?
--   * The raw export is wide and nested (event_params, items, ...). Every later
--     query would otherwise re-scan and re-UNNEST it.
--   * Pulling the few fields we need once keeps later queries cheap (the
--     BigQuery sandbox gives 1 TB of queries per month).
--
-- Source : bigquery-public-data.ga4_obfuscated_sample_ecommerce.events_*
-- Window : 2020-11-01 .. 2021-01-31 (the whole public sample)
-- Output : ecom_funnel.events_flat   (one row per event)
--
-- Run order: this is step 1. Create the dataset first:
--   CREATE SCHEMA IF NOT EXISTS ecom_funnel OPTIONS (location = 'US');
--
-- Conventions used by every later file
--   * event_date : the export's own event_date (property-local day). Used for
--                  all day / week / month bucketing so it lines up with the
--                  daily export tables.
--   * event_ts   : TIMESTAMP from event_timestamp (UTC, microseconds). Used for
--                  ordering events and measuring gaps between them.
--   * traffic_*  : GA4 exports traffic_source at the USER level (how the user
--                  was first acquired), not per session.
-- =============================================================================

CREATE OR REPLACE TABLE ecom_funnel.events_flat AS
WITH raw AS (
  SELECT
    PARSE_DATE('%Y%m%d', event_date)                         AS event_date,
    TIMESTAMP_MICROS(event_timestamp)                        AS event_ts,
    event_name,
    user_pseudo_id,

    -- GA's own session identifiers live inside the nested event_params array.
    -- We keep them only to validate our own sessionization (see 99_validation_checks).
    (SELECT ep.value.int_value
       FROM UNNEST(event_params) AS ep
      WHERE ep.key = 'ga_session_id')                        AS ga_session_id,
    (SELECT ep.value.int_value
       FROM UNNEST(event_params) AS ep
      WHERE ep.key = 'ga_session_number')                    AS ga_session_number,

    -- Segment attributes. COALESCE so a NULL never breaks ARRAY_AGG later on.
    COALESCE(NULLIF(device.category, ''), '(unknown)')       AS device_category,
    COALESCE(NULLIF(geo.country, ''), '(unknown)')           AS country,
    COALESCE(NULLIF(traffic_source.source, ''), '(unknown)') AS traffic_source,
    COALESCE(NULLIF(traffic_source.medium, ''), '(unknown)') AS traffic_medium,

    -- Revenue is only meaningful on purchase events.
    IF(event_name = 'purchase',
       COALESCE(ecommerce.purchase_revenue_in_usd, 0),
       0)                                                    AS purchase_revenue_usd,

    -- A usable transaction id (used only to drop duplicate purchase events).
    IF(event_name = 'purchase'
         AND ecommerce.transaction_id IS NOT NULL
         AND ecommerce.transaction_id NOT IN ('', '(not set)'),
       ecommerce.transaction_id,
       NULL)                                                 AS transaction_id,

    -- Keep only the item fields we analyse (product analysis, file 07).
    ARRAY(
      SELECT AS STRUCT
        i.item_id,
        i.item_name,
        i.item_category,
        i.price_in_usd,
        i.quantity,
        i.item_revenue_in_usd
      FROM UNNEST(items) AS i
    )                                                        AS items
  FROM `bigquery-public-data.ga4_obfuscated_sample_ecommerce.events_*`
  WHERE _TABLE_SUFFIX BETWEEN '20201101' AND '20210131'
    AND user_pseudo_id IS NOT NULL
)
SELECT *
FROM raw
WHERE TRUE   -- BigQuery wants a WHERE / GROUP BY / HAVING next to QUALIFY
-- De-duplicate purchases: if the same transaction id shows up more than once,
-- keep the earliest event. Events without a usable transaction id are kept.
QUALIFY transaction_id IS NULL
     OR ROW_NUMBER() OVER (PARTITION BY transaction_id
                           ORDER BY event_ts, user_pseudo_id) = 1;
