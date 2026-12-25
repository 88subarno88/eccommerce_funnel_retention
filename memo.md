# Memo: where the store loses buyers, and what to fix first

**Data:** GA4 sample ecommerce (Google Merchandise Store), 2020-11-01 to
2021-01-31: 4.30M events, 355,601 sessions, 270,154 users, $339,457 revenue
(about $113K per month). All validation checks pass (`outputs/data/validation_checks.csv`).
Definitions are in the README. Every number below comes from the `rpt_*` tables.

## Top 3 findings

### 1. Most buyers are lost before they ever look at a product
User-level funnel across sessions, in order (`rpt_funnel_users`):

| Step | Users | Conversion from previous step |
|---|---:|---:|
| Users | 270,154 | |
| View item | 61,252 | 22.7% |
| Add to cart | 12,538 | 20.5% |
| Begin checkout | 5,034 | 40.1% |
| Add payment info | 3,568 | 70.9% |
| Purchase | 2,847 | 79.8% |

- **77% of users never view a single product.** The two lowest-converting steps
  are at the top: user → view item (22.7%) and view item → add to cart (20.5%).
  Checkout itself converts well (71–80% per step).
- Sizing (`rpt_opportunity_step_lift`): each +1 percentage point at a step is worth
  per month: **user → view item $3.2K**, view → cart $3.5K, cart → checkout $1.8K,
  checkout → payment $1.0K, payment → purchase $0.9K (revenue per buyer $76.80).
- The session-only funnel tells the same story (0.80% of sessions purchase), but it
  misses buyers who add to cart in one visit and check out in a later one. That is
  why the user-level funnel is the headline.

### 2. Tracking gap: 34% of buyers never fire `add_to_cart`
- 1,502 of 4,408 buyers have no `add_to_cart` event at all, although every buyer
  has `begin_checkout`. The view → cart rate (20.5%) is therefore understated, and
  the $3.5K/month figure for that step is partly a measurement problem, not a
  customer problem.
- Product item IDs also differ between event types (SKU on view/cart, numeric on
  purchase), so products had to be matched by name.

### 3. Mobile is NOT the problem; retention and repeat buying are weak
- **Hypothesis rejected:** mobile checkout converts at least as well as desktop
  (begin checkout → purchase: mobile 49.1% vs desktop 46.9% over the period; mobile
  ahead in Nov and Jan, behind by 0.6 pp in Dec). Matching desktop would add only
  about **$200 per month** (`rpt_opportunity_mobile_checkout`, `rpt_opportunity_by_step`).
  Device, country and source funnels are nearly identical step by step.
- **Retention** (`rpt_cohort_retention`): average week-1 retention of new users is
  **3.9%**, falling below 1% by week 4. November cohorts held better (W1 4.2–5.4%)
  than late-December/January cohorts (2.4–4.0%), which fits holiday gift buyers who
  do not return.
- **Repeat purchase** (`rpt_repeat_purchase_summary`, second purchase in a later
  session): **8.2%** of buyers buy again (7.8% within 30 days among buyers with 30
  days of follow-up). Median gap 8.0 days (p25 1.8, p75 21.5); 47% of repeats
  happen within a week.
- Users first acquired via the store's own site or with "(data deleted)" source
  convert 1.2–1.8% per session vs 0.65% for google. These groups are likely
  returning or logged-in users, so this is a signal, not a channel to buy.

## Product watch-list (`rpt_product_performance`)
24 of the 97 most-viewed items convert in the bottom quarter of their peers
(under 0.29% view-to-purchase). Most striking: items that are carted often but
**never bought** in the data, e.g. Google Women's Striped L/S (11,791 view
sessions, 29% carted, 0 purchases), Google F/C Long Sleeve Tee Charcoal and Ash,
Google Eco Tee Black, Google Land & Sea Unisex Tee. Check stock/size availability
first, then whether the item name differs on purchase events.

## Recommendations
1. **Fix `add_to_cart` tracking first.** It is cheap and must happen before any
   cart-step test can be measured. Then re-measure the view → cart rate.
2. **A/B test product discovery** (target: user → view item). For example, product
   modules on landing pages and search. Each +1 pp is worth about $3.2K per month
   (about 2.8% of monthly revenue). Randomise by user, primary metric =
   users reaching view_item, guardrail = revenue per user.
3. **Work the watch-list:** audit the "carted but never bought" items for stock or
   size gaps.
4. **Do not prioritise a mobile checkout redesign:** the data shows parity.
5. **Retention:** a post-purchase email 3–7 days after the first order, when most
   repeat purchases already happen.

## Caveats
- Observational data. The sizes are yardsticks for ranking steps, not forecasts;
  confirm each with an A/B test.
- 92-day window: retention and repeat-purchase are right-censored (handled with
  the 30-day follow-up rate and the full-week cohort rule).
- Obfuscated sample: some values are masked (`<Other>`, "(data deleted)"), and
  segments look more alike than real traffic usually does.
- View/cart events often list many items (median 12), so item-level rates are
  relative signals between items.
