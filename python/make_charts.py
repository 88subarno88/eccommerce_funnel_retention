"""Build the charts from the CSVs written by run_pipeline.py.

Usage
-----
    python python/make_charts.py

Reads  outputs/data/*.csv
Writes outputs/charts/<name>.html  (interactive)
       outputs/charts/<name>.png   (static, for the README; needs `kaleido`)
"""

from pathlib import Path

import pandas as pd
import plotly.graph_objects as go

ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = ROOT / "outputs" / "data"
CHART_DIR = ROOT / "outputs" / "charts"

# Categorical slots 1-3 and neutral grey.
BLUE, ORANGE, AQUA, GREY = "#257de0", "#f47230", "#00b894", "#9c9c9c"
TEXT, GRID = "#191919", "#e6e6e6"
# One-hue sequential ramp (light -> dark blue) for retention heatmaps.
SEQUENTIAL = [[0.0, "#eaf2fc"], [0.5, "#7fb2ec"], [1.0, "#0b3d7a"]]

STEPS = ["view_item", "add_to_cart", "begin_checkout", "add_payment_info", "purchase"]
STEP_LABELS = ["View item", "Add to cart", "Begin checkout", "Add payment info", "Purchase"]


def load(name: str):
    path = DATA_DIR / f"{name}.csv"
    if not path.exists():
        print(f"skip: {path.relative_to(ROOT)} not found (run run_pipeline.py first)")
        return None
    return pd.read_csv(path)


def style(fig: go.Figure, title: str, height: int = 460) -> go.Figure:
    fig.update_layout(
        title=dict(text=title, x=0.01, font=dict(size=18, color=TEXT)),
        template="plotly_white",
        height=height,
        width=980,
        margin=dict(l=70, r=30, t=70, b=60),
        font=dict(family="Arial, sans-serif", size=13, color=TEXT),
        plot_bgcolor="white",
        paper_bgcolor="white",
        legend=dict(orientation="h", y=-0.2),
    )
    fig.update_xaxes(gridcolor=GRID, linecolor=GRID)
    fig.update_yaxes(gridcolor=GRID, linecolor=GRID)
    return fig


def save(fig: go.Figure, name: str) -> None:
    CHART_DIR.mkdir(parents=True, exist_ok=True)
    fig.write_html(CHART_DIR / f"{name}.html", include_plotlyjs="cdn")
    try:
        fig.write_image(CHART_DIR / f"{name}.png", scale=2)
    except Exception as exc:  # kaleido / Chrome not available
        print(f"   (png skipped for {name}: {type(exc).__name__})")
    print(f"wrote {name}")


def chart_funnel_overall(df: pd.DataFrame) -> None:
    row = df[df["dimension"] == "overall"].iloc[0]
    labels = ["Sessions"] + STEP_LABELS
    values = [row["sessions"]] + [row[s] for s in STEPS]
    fig = go.Figure(
        go.Funnel(
            y=labels,
            x=values,
            textinfo="value+percent previous",
            marker=dict(color=BLUE),
            connector=dict(line=dict(color=GRID)),
        )
    )
    style(fig, "Session funnel (strict: step and all earlier steps in the same session)")
    save(fig, "funnel_overall")


def chart_funnel_by_device(df: pd.DataFrame) -> None:
    dev = df[df["dimension"] == "device"]
    dev = dev[dev["segment"].isin(["desktop", "mobile", "tablet"])]
    colors = {"desktop": BLUE, "mobile": ORANGE, "tablet": AQUA}
    fig = go.Figure()
    for segment in ["desktop", "mobile", "tablet"]:
        sub = dev[dev["segment"] == segment]
        if sub.empty:
            continue
        r = sub.iloc[0]
        fig.add_bar(
            name=segment,
            x=STEP_LABELS,
            y=[r[f"cr_{s}"] for s in STEPS],
            marker_color=colors[segment],
            text=[f"{r[f'cr_{s}']:.1%}" for s in STEPS],
            textposition="outside",
        )
    fig.update_layout(barmode="group", bargap=0.35)
    fig.update_yaxes(tickformat=".0%", title="Conversion from previous step")
    style(fig, "Step-to-step conversion by device")
    save(fig, "funnel_by_device")


def chart_cohort_heatmap(df: pd.DataFrame) -> None:
    pivot = df.pivot(index="cohort_week", columns="weeks_since", values="retention")
    pivot = pivot.sort_index()
    ylabels = [str(d)[:10] for d in pivot.index]
    fig = go.Figure(
        go.Heatmap(
            z=pivot.values,
            x=[f"W{c}" for c in pivot.columns],
            y=ylabels,
            colorscale=SEQUENTIAL,
            zmin=0,
            zmax=max(0.2, float(pivot.iloc[:, 1:].max().max() or 0)),  # week 0 is 100%; scale to week 1+
            colorbar=dict(title="Retention", tickformat=".0%"),
            text=[[("" if pd.isna(v) else f"{v:.1%}") for v in row] for row in pivot.values],
            texttemplate="%{text}",
            hovertemplate="Cohort %{y}<br>%{x}: %{z:.2%}<extra></extra>",
        )
    )
    fig.update_yaxes(autorange="reversed", type="category", title="Cohort (first-visit week)")
    fig.update_xaxes(title="Weeks since first visit (W0 = 100%, colour scale capped to show W1+)")
    style(fig, "Weekly cohort retention", height=520)
    save(fig, "cohort_retention")


def chart_second_purchase(df: pd.DataFrame) -> None:
    df = df.sort_values("bucket_order")
    fig = go.Figure(
        go.Bar(
            x=df["gap_bucket"],
            y=df["users"],
            marker_color=BLUE,
            text=[f"{v:.0%}" for v in df["share_of_repeat_buyers"]],
            textposition="outside",
        )
    )
    fig.update_yaxes(title="Repeat buyers")
    fig.update_xaxes(title="Time from first to second purchase")
    style(fig, "Time to second purchase (second purchase in a later session)")
    save(fig, "time_to_second_purchase")


def chart_products(df: pd.DataFrame) -> None:
    flagged = df[df["high_interest_low_conversion"]]
    high = df[df["high_interest"] & ~df["high_interest_low_conversion"]]
    rest = df[~df["high_interest"]]
    fig = go.Figure()
    groups = [
        (rest, "Other items", GREY),
        (high, "High interest (top 25% by views)", BLUE),
        (flagged, "High interest, low conversion (watch-list)", ORANGE),
    ]
    for sub, name, color in groups:
        fig.add_scatter(
            x=sub["view_sessions"],
            y=sub["view_to_purchase_rate"],
            mode="markers",
            name=name,
            marker=dict(color=color, size=9, line=dict(color="white", width=1.5)),
            text=sub["item_name"],
            hovertemplate="%{text}<br>%{x} view sessions<br>%{y:.2%} view-to-purchase<extra></extra>",
        )
    fig.update_xaxes(type="log", title="Sessions that viewed the item (log scale)")
    fig.update_yaxes(tickformat=".1%", title="Viewed and bought in same session")
    style(fig, "Product interest vs conversion (items with 100+ view sessions)")
    save(fig, "product_interest_vs_conversion")


def chart_funnel_users(df: pd.DataFrame) -> None:
    row = df[df["dimension"] == "overall"].iloc[0]
    labels = ["Users"] + STEP_LABELS
    values = [row["users"]] + [row[s] for s in STEPS]
    fig = go.Figure(
        go.Funnel(
            y=labels,
            x=values,
            textinfo="value+percent previous",
            marker=dict(color=BLUE),
            connector=dict(line=dict(color=GRID)),
        )
    )
    style(fig, "User funnel across sessions (ordered steps)")
    save(fig, "funnel_users")


def chart_step_lift(df: pd.DataFrame) -> None:
    df = df.sort_values("step_no")
    fig = go.Figure(
        go.Bar(
            y=df["transition"],
            x=df["extra_revenue_per_pp_per_month_usd"],
            orientation="h",
            marker_color=BLUE,
            text=[
                f"${v:,.0f}  (step rate {r:.0%})"
                for v, r in zip(df["extra_revenue_per_pp_per_month_usd"], df["step_rate"])
            ],
            textposition="outside",
        )
    )
    fig.update_yaxes(autorange="reversed")
    fig.update_xaxes(title="Extra revenue per month (USD) for +1 percentage point at this step", tickprefix="$")
    fig.update_xaxes(range=[0, df["extra_revenue_per_pp_per_month_usd"].max() * 1.45])
    style(fig, "What one more point of conversion is worth, by funnel step")
    save(fig, "opportunity_step_lift")


def chart_opportunity_by_step(df: pd.DataFrame) -> None:
    df = df.sort_values("step_no")
    fig = go.Figure(
        go.Bar(
            y=df["transition"],
            x=df["incremental_revenue_per_month_usd"],
            orientation="h",
            marker_color=BLUE,
            text=[f"${v:,.0f}" for v in df["incremental_revenue_per_month_usd"]],
            textposition="outside",
        )
    )
    fig.update_yaxes(autorange="reversed")
    fig.update_xaxes(title="Extra revenue per month (USD) if mobile matched desktop at this step only", tickprefix="$")
    fig.update_xaxes(range=[0, max(df["incremental_revenue_per_month_usd"].max(), 1) * 1.3])
    style(fig, "Hypothesis test: mobile at desktop conversion, by step")
    save(fig, "opportunity_by_step")


def chart_opportunity_monthly(df: pd.DataFrame) -> None:
    fig = go.Figure()
    fig.add_bar(
        name="Using mobile AOV (conservative)",
        x=df["month"],
        y=df["incremental_revenue_usd"],
        marker_color=BLUE,
        text=[f"${v:,.0f}" for v in df["incremental_revenue_usd"]],
        textposition="outside",
    )
    fig.add_bar(
        name="Using desktop AOV (upper bound)",
        x=df["month"],
        y=df["incremental_revenue_usd_desktop_aov"],
        marker_color=ORANGE,
        text=[f"${v:,.0f}" for v in df["incremental_revenue_usd_desktop_aov"]],
        textposition="outside",
    )
    fig.update_layout(barmode="group", bargap=0.35)
    fig.update_yaxes(title="Extra revenue (USD)", tickprefix="$")
    style(fig, "Hypothesis test: mobile checkout at desktop conversion, extra revenue")
    save(fig, "opportunity_mobile_checkout")


def main() -> None:
    funnel = load("rpt_funnel")
    if funnel is not None:
        chart_funnel_overall(funnel)
        chart_funnel_by_device(funnel)

    users = load("rpt_funnel_users")
    if users is not None:
        chart_funnel_users(users)

    lift = load("rpt_opportunity_step_lift")
    if lift is not None:
        chart_step_lift(lift)

    cohort = load("rpt_cohort_retention")
    if cohort is not None:
        chart_cohort_heatmap(cohort)

    second = load("rpt_time_to_second_purchase")
    if second is not None:
        chart_second_purchase(second)

    products = load("rpt_product_performance")
    if products is not None:
        chart_products(products)

    by_step = load("rpt_opportunity_by_step")
    if by_step is not None:
        chart_opportunity_by_step(by_step)

    monthly = load("rpt_opportunity_mobile_checkout")
    if monthly is not None:
        chart_opportunity_monthly(monthly)


if __name__ == "__main__":
    main()
