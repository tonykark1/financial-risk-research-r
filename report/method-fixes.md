# Audit fixes and completed snapshot release

The corrected retained-input replay completed on 2026-09-28: 127,218 main forecasts across seven models and four horizons, plus 36,348 matched-feature ablation forecasts. There were no failed forecast rows. All regression tests and the independent release verifier passed. The fixture demo completed from a clean cache in 3.5 seconds.

## Corrections

- Purged inner training labels unavailable before validation begins, with preprocessing fitted only on the retained inner training subset. Final refits use all eligible outer training data.
- Corrected as-of selection so older-period revisions cannot displace the newest visible observation. Conflicting duplicate release keys fail explicitly.
- Published all six regime availability statuses. The credit-spread regime is unavailable because its initial calibration window contains no credit data; it is not silently treated as inactive.
- Replaced unsupported vintage-verification booleans with explicit input policy and unverified provenance status.
- Used a compatible XGBoost matrix interface with explicit training-mean intercepts, histogram trees and fixed R seeds. Restored Arrow-based Parquet support while preserving the legacy DuckDB output fallback.
- Added matched Ridge/Elastic Net feature ablations, aligned by forecast date, with Holm correction across eight tests.
- Rebuilt the research report, result tables, and eleven figures. Model colours are consistent across figures and every macro series is visible in the coverage chart.
- Added snapshot checksums, dependency versions, source-code hashes and prediction hashes. Release verification independently recalculates forecast metrics and DM tests and checks every expected forecast origin.

## What the completed release establishes

Among the seven primary specifications, Elastic Net has the lowest sample-average QLIKE at 1 and 5 days; HAR + VIX leads at 10 and 22 days. The separate matched-feature results show that smaller Ridge specifications can score slightly better at the longer horizons. Only the 1-day Elastic Net improvement from adding macro variables remains significant at 5% after Holm adjustment across the eight ablation tests. These are sample-specific forecasting results, not evidence of trading profitability.

## Reproduction boundary

The corrected method was first replayed from retained model inputs on 2026-09-28. The published results were then regenerated from the raw source lake. `results/raw_run_manifest.json` records the SHA-256 of each source file and of the prediction panel. Neither the source lake nor the retained-input snapshot is distributed here, because both contain licensed market data. Provider revision histories are not independently verified.

Runtime and XGBoost implementation changes mean the differences from the previous release cannot be attributed exclusively to the validation fix. That release (pre-purge numbers) remains in this repository's git history.

## Run

R 4.6.1 with `renv.lock`:

```text
Rscript scripts/run_demo.R                 # public fixture, no private data
Rscript -e "testthat::test_dir('tests/testthat')"
# Full run (needs the private source lake):
#   Sys.setenv(FINANCIAL_RESEARCH_UPSTREAM_ROOT = "path/to/source-lake")
#   targets::tar_make(); source("scripts/verify_raw_release.R")
```
