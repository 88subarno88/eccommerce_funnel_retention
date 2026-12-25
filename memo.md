# Memo: where the store loses buyers, and what to fix first

**Status: template.** Fill every `__` from the pipeline outputs
(`outputs/data/*.csv`) after running it. Do not publish numbers that did not
come from a run.

**Data:** GA4 sample ecommerce, 2020-11-01 to 2021-01-31, __ M events,
__ K sessions, __ K users. Funnel conversions use the strict definition (see
README).

## Top 3 findings

### 1. The biggest leak is __ (`rpt_funnel`)
- Overall funnel: sessions → view_item __% → add_to_cart __% →
  begin_checkout __% → add_payment_info __% → purchase __%.
- The step with the lowest step-to-step conversion is __ (__%).
- Open vs strict counts differ most at __ (__ sessions skip an earlier step).

### 2. Mobile converts worse than desktop at __ (`rpt_funnel`, `rpt_opportunity_*`)
- Checkout conversion (begin_checkout → purchase): mobile __% vs desktop __%.
- If mobile matched desktop, revenue would rise by about **$__K per month**
  (mobile AOV, conservative), up to **$__K per month** at desktop AOV.
- Per-step sizing ranks the fixes: __ (+$__K/month), __ (+$__K/month), __.

### 3. Retention and repeat buying (`rpt_cohort_retention`, `rpt_repeat_purchase_summary`)
- Week-1 retention is __%, falling to __% by week __.
- __% of buyers purchase a second time; the median gap is __ days. The
  30-day repeat rate (users with full follow-up) is __%.

## Product watch-list (`rpt_product_performance`)
- High-interest, low-conversion items: __, __, __ (__ view sessions, __%
  view-to-purchase against a median of __%). Check price, stock and page
  quality first.

## Recommendations
1. Run an A/B test on __ (target step: __; expected lift sized above).
2. __
3. __

## Caveats
- Observational data; device mix and intent differ, so sizing is an upper bound.
- 92-day window: retention and repeat-purchase gaps are right-censored.
- Validation checks all passed on the run used here: yes / no (`validation_checks.csv`).
