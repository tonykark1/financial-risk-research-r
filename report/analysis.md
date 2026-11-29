# Point-in-Time Volatility Forecasting

Reproduction scope: **raw_source_lake**. The input provenance is recorded in results/run_manifest.json. Saved-input replay does not reconstruct provider revision histories.

## Research question

**Does information genuinely available at forecast time improve equity-index volatility forecasts beyond a parsimonious HAR baseline?**

Among the 7 primary specifications, lowest sample-average QLIKE by horizon: 1 days: Elastic_Net; 5 days: Elastic_Net; 10 days: HAR_VIX; 22 days: HAR_VIX. These are sample- and metric-specific rankings, not pairwise significance claims.

![Benchmark-relative forecast loss](../figures/benchmark-relative-qlike.png)

## Data and forecast target

The input panel contains S&P 500 close-to-close daily returns and daily VIX observations from the retained research snapshot. The target is the sum of subsequent squared daily returns over 1, 5, 10, or 22 trading days. It is a **daily close-to-close variance proxy**, not an intraday realized-volatility measure.

Release-dated macro candidates include the federal funds rate, 2- and 10-year Treasury yields, the high-yield spread, unemployment, CPI, industrial production, and real GDP. A coverage audit also retains VIXCLS and T10Y2Y, but the model uses market VIX and reconstructs the curve slope from DGS10 minus DGS2. Forecast dates run from 2008-07-03 through 2026-08-07. The analysis imposes an after-close convention for same-day HAR and market-VIX inputs; the source records do not contain intraday availability timestamps, and each target uses only subsequent returns.

## Point-in-time design

- Each macro observation carries both an observation date and an availability date.
- As-of joins reject releases that were not yet visible on the forecast date.
- A forward target becomes eligible for training only after its full horizon has elapsed.
- Forecasting begins after a 756-row history; horizon-specific target gating leaves slightly fewer eligible training observations.
- Imputation and scaling use the outer training window; the held-out test observations never enter preprocessing or fitting.
- Linear and regularised models retrain every 22 trading days; tree models retrain every 66 days.
- Overlapping-horizon Diebold-Mariano comparisons use Newey-West/HAC covariance with horizon-dependent lags.
- Fitting errors are retained as missing row-level predictions; this execution recorded 0 failed forecast rows. Underperforming specifications remain in the committed metrics.

Hyperparameter selection purges training labels unavailable before the first validation origin. Inner imputation and scaling use only the purged training subset. Selected models are then refitted with preprocessing estimated from the full eligible outer training window.

## Models

1. **HAR:** log daily, weekly, and monthly volatility components.
2. **HAR + VIX:** HAR plus log market VIX.
3. **HAR + rates:** HAR plus the policy rate, 10-year yield, and curve slope.
4. **Ridge:** the full candidate set, fixed alpha 0, with 30 candidate penalties.
5. **Elastic Net:** the full set, fixed alpha 0.5, with 30 candidate penalties.
6. **Random Forest:** a small predefined search over `mtry`; 400 trees in the final fit.
7. **XGBoost:** four depth/learning-rate combinations with fixed sampling settings.

Hyperparameters are selected on a chronological validation tail using log-variance mean squared error. QLIKE is the primary final ranking metric, so the tree-model result should be read as a comparison of the implemented protocols rather than an exhaustive optimisation of QLIKE.

**Method revision (September 2026):** tuning now purges unavailable labels and nests preprocessing. Macro joins preserve the newest visible observation when older periods are revised. XGBoost uses an explicit training-mean intercept, histogram trees and a fixed seed; runtime versions are recorded. Regime coverage and unverified source provenance are reported explicitly.

## Evaluation scale

The saved predictions contain **127,218 model forecasts** across **28 model-horizon combinations**. This count is 7 models multiplied by 18,174 date-horizon evaluations. The evaluations reuse the same forecast origins across models and horizons, and multi-day targets overlap, so they are not 127,218 independent market events. The largest horizon-specific panel contains 4,552 unique forecast dates.

## Main results



|Horizon |Lowest-QLIKE model | Forecast records|     QLIKE|      RMSE|
|:-------|:------------------|----------------:|---------:|---------:|
|1 days  |Elastic_Net        |             4552| -6.604444| 0.0005686|
|5 days  |Elastic_Net        |             4548| -6.681293| 0.0017835|
|10 days |HAR_VIX            |             4543| -5.916593| 0.0030070|
|22 days |HAR_VIX            |             4531| -4.946431| 0.0065556|

Lower QLIKE is better. The implementation averages `log(f) + y/f`, where `f` is forecast variance and `y` is the variance proxy. It omits an actual-only normalisation, which does not affect paired rankings; compare models within a horizon rather than raw QLIKE levels across horizons.

![QLIKE across models and horizons](../figures/macro_gallery/01-macro-qlike-by-horizon.png)
The table reports sample-average winners. Establishing superiority over the runner-up requires a direct paired comparison.


Negative HAC Diebold-Mariano statistics favour HAR plus VIX over HAR. The p-values below are nominal and unadjusted for the family of model-horizon comparisons.



|Horizon | HAC DM statistic|Nominal p-value |
|:-------|----------------:|:---------------|
|1 days  |           -7.945|< 1e-07         |
|5 days  |           -6.668|< 1e-07         |
|10 days |           -4.949|7.714e-07       |
|22 days |           -1.963|0.04971         |

![HAC Diebold-Mariano comparison](../figures/macro_gallery/09-macro-dm-significance.png)

## Interpreting model comparisons

The reported rankings apply to the implemented feature sets, tuning objective and retraining schedules. Matched feature ablations are needed to isolate the incremental contribution of macro inputs from changes in estimator. They do not establish a general result about nonlinear forecasting.

## Regime coverage

Counts below cover the full input panel, including the initial calibration window. Unavailable regimes are explicitly listed and excluded from conditional loss estimates; they are not treated as inactive.



|regime                 | total_dates| observed_dates| missing_dates| active_dates|first_observed_date |status                          |
|:----------------------|-----------:|--------------:|-------------:|------------:|:-------------------|:-------------------------------|
|high_vix               |        5309|           5309|             0|         1763|2005-07-01          |available                       |
|rapid_tightening       |        5309|           5244|            65|          150|2005-10-04          |available                       |
|credit_spread_widening |        5309|              0|          5309|            0|NA                  |unavailable_no_calibration_data |
|equity_drawdown        |        5309|           5309|             0|         1273|2005-07-01          |available                       |
|inflation_shock        |        5309|           5057|           252|          797|2006-07-03          |available                       |
|growth_slowdown        |        5309|           5057|           252|         2230|2006-07-03          |available                       |

## Vintage coverage



|Series       | Visible release dates| Median release lag (days)|Revision provenance        |
|:------------|---------------------:|-------------------------:|:--------------------------|
|DFF          |                  5074|                         1|not_independently_verified |
|DGS2         |                  5069|                         1|not_independently_verified |
|DGS10        |                  5069|                         1|not_independently_verified |
|T10Y2Y       |                  3089|                         0|not_independently_verified |
|BAMLH0A0HYM2 |                   751|                         0|not_independently_verified |
|VIXCLS       |                  3893|                         0|not_independently_verified |
|UNRATE       |                   254|                        34|not_independently_verified |
|CPIAUCSL     |                   253|                        44|not_independently_verified |
|INDPRO       |                   253|                        45|not_independently_verified |
|GDPC1        |                    86|                       119|not_independently_verified |

Source vintage flags and declared availability dates are enforced as input policy. Historical release values have not been independently verified; legitimately available revisions are allowed.

![Vintage coverage](../figures/macro_gallery/10-macro-vintage-coverage.png)

## Limitations

- The target is based on daily close-to-close returns, not intraday realized volatility.
- The evidence covers one equity index and forecast dates from 2008-07-03 through 2026-08-07; other indices and periods are untested.
- Market history is retrieval-time data; availability-date controls apply to the macro-release panel.
- The tuning grids are deliberately small, selection uses log-MSE rather than QLIKE, and tree models retrain less often.
- Models are fitted to log variance and exponentiated for level metrics without a separate smearing correction.
- Nominal DM p-values are not adjusted for multiple comparisons.
- The analysis evaluates forecast loss, not positions, turnover, transaction costs, or trading profitability.
- A raw-source reconstruction requires the unavailable source lake. The included retained snapshots support a complete model replay; the demo checks mechanics on a separate illustrative fixture.

## Reproduction

```text
Rscript --vanilla scripts/setup_snapshot.R
Rscript --vanilla scripts/complete_release.R
```

The commands above replay retained inputs. The separate legacy `_targets.R` source-lake workflow requires the original source lake and its own dependency environment. For the quick fixture demo, run:

```text
Rscript --vanilla scripts/run_demo.R
```

The committed result snapshots are in [`results/`](../results/).
