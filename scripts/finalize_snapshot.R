source("scripts/snapshot_runtime.R")
for (f in list.files("R",pattern="\\.R$",recursive=TRUE,full.names=TRUE)) source(f)
library(data.table)
full <- as.data.table(arrow::read_parquet("data/gold/macro_vol/walk_forward_predictions.parquet"))
base <- as.data.table(arrow::read_parquet("data/gold/macro_vol/ablation_predictions.parquet"))
assert_current_macro_predictions(full);assert_current_macro_predictions(base)
if(anyDuplicated(base[,.(model,horizon,forecast_date)])) stop("Duplicate ablation predictions")
paired <- merge(full[model %in% c("Ridge","Elastic_Net")],base,
 by=c("model","horizon","forecast_date"),suffixes=c("_full","_base"))
if(nrow(paired)!=nrow(base) || any(paired$actual_full!=paired$actual_base)) stop("Ablation forecast alignment failed")
ablation <- paired[, {
  test <- dm_hac_test(actual_variance_full,predicted_variance_full,predicted_variance_base,horizon[[1]])
  a <- qlike(actual_variance_full,predicted_variance_full)
  b <- qlike(actual_variance_base,predicted_variance_base)
  .(forecasts=.N,full_QLIKE=a,HAR_VIX_only_QLIKE=b,full_minus_base_QLIKE=a-b,
    DM_statistic=test$statistic,nominal_p_value=test$p_value)
},by=.(model,horizon)][order(model,horizon)]
ablation[,holm_p_value:=p.adjust(nominal_p_value,method="holm")]
fwrite(ablation,"results/feature_ablation.csv")
manifest <- jsonlite::read_json("results/run_manifest.json",simplifyVector=FALSE)
manifest$ablation_prediction_sha256 <- digest::digest(file="data/gold/macro_vol/ablation_predictions.parquet",algo="sha256")
manifest$ablation_forecasts <- nrow(base)
release_sources <- c(list.files("R",pattern="[.]R$",recursive=TRUE,full.names=TRUE),
  list.files("scripts",pattern="[.]R$",full.names=TRUE), "renv.snapshot.lock", "config.yml")
manifest$release_source_sha256 <- as.list(stats::setNames(vapply(release_sources,
  function(path) digest::digest(file=path,algo="sha256"),character(1)),release_sources))

jsonlite::write_json(manifest,"results/run_manifest.json",auto_unbox=TRUE,pretty=TRUE,digits=12)
metrics <- fread("results/model_metrics.csv")
best <- metrics[, .SD[which.min(QLIKE)],by=horizon][order(horizon)]
headline <- jsonlite::read_json("results/headline_metrics.json",simplifyVector=TRUE)
coverage <- fread("results/regime_coverage.csv")
summary <- macro_winner_summary(metrics)
table <- best[,.(Horizon=paste0(horizon," days"),Model=model,Forecasts=forecasts,QLIKE=round(QLIKE,6),RMSE=round(RMSE,7))]
readme <- c("# Point-in-Time Volatility Forecasting","",
 "R research project comparing equity-index variance forecasts using chronological evaluation and availability-dated macro inputs.","",
 "## Current release","",
 paste0("The corrected model experiment was rerun from retained input snapshots on ",Sys.Date(),". ",summary),"",
 write_markdown_table(table),"",
 sprintf("The main experiment contains **%s forecasts** across seven models and four horizons. A separate matched-feature ablation adds %s forecasts. Models and horizons reuse dates; these are not independent market events.",format(nrow(full),big.mark=","),format(nrow(base),big.mark=",")),"",
 "![Forecast loss relative to HAR](figures/benchmark-relative-qlike.png)","",
 "## What is reproducible","",
 "The included Parquet snapshots preserve 5,309 input dates and retained macro release records. The rerun reconstructs forward targets, reapplies the corrected as-of selector to those records, refits all models, and regenerates metrics, statistical tests and figures. SHA-256 hashes and runtime versions are recorded in `results/run_manifest.json`.","",
 "**Scope: retained-input replay.** The original source lake is unavailable. Retained release records came from the previous as-of cache and do not constitute the provider's complete vintage history. Declared release dates are enforced, but historical source values have not been independently verified. Initial rolling features retain pre-window history. This is not a fresh raw-source rebuild.","",
 "## Run","",
 "The tested environment is R 4.3.1 with `renv.snapshot.lock`. The snapshot workflow uses Arrow instead of DuckDB and runs independently of the legacy renv autoloader.","",
 "```text","Rscript --vanilla scripts/setup_snapshot.R","Rscript --vanilla scripts/complete_release.R","```","",
 "`setup_snapshot.R` restores packages into `.r-lib-snapshot`. `complete_release.R` rebuilds all models and the feature ablation, refreshes the report/README, runs the demo and tests, and verifies the release. Two worker processes run the main horizons; set `SNAPSHOT_WORKERS=1` for sequential execution. Completed horizons are cached under ignored `work/snapshot-rebuild/` directories keyed by inputs, configuration, code and package versions.","",
 "For a fast check without refitting the full experiment:","",
 "```text","Rscript --vanilla scripts/test_snapshot.R","Rscript --vanilla scripts/run_demo.R","```","",
 "The legacy `_targets.R` workflow still requires the original source lake and the separate `renv.lock` environment; it is not the snapshot reproduction entry point.","",
 "## Method","",
 "- Forecast 1-, 5-, 10- and 22-day sums of subsequent squared S&P 500 close-to-close returns.",
 "- Compare HAR, HAR + VIX, HAR + rates, Ridge, Elastic Net, Random Forest and XGBoost.",
 "- Begin forecasting after 756 rows; admit training targets only when their full horizon ends strictly before the forecast origin.",
 "- Tune on a chronological validation tail, purging unavailable training labels and fitting preprocessing on the inner training subset.",
 "- Refit selected models using all eligible outer training data. Linear models retrain every 22 trading days; tree models every 66.",
 "- Rank by QLIKE; report RMSE, MAE, log-MSE and HAC/Newey-West Diebold-Mariano comparisons against HAR.",
 "- Use explicit XGBoost training-mean intercepts, histogram trees and R seeds. Dependency and implementation changes mean differences from the old release cannot be attributed solely to the validation fix.","",
 "## Macro-feature comparison","",
 "Ridge and Elastic Net are also fitted with HAR + VIX alone, holding the estimator, tuning protocol, forecast dates and retraining schedule fixed. Negative full-minus-base QLIKE favours adding macro variables. Eight paired tests include Holm-adjusted p-values.","",
 write_markdown_table(ablation[,.(model,horizon,full_minus_base_QLIKE=round(full_minus_base_QLIKE,6),holm_p_value=signif(holm_p_value,4))]),"",
 "## Limitations","",
 "- One index and one historical sample; this is forecast evaluation, not evidence of trading profitability.",
 "- Daily squared returns are a noisy variance proxy, not intraday realized volatility.",
 "- Macro provenance is limited to retained records. Market data are retrieval-time observations.",
 "- Credit-spread inputs begin in August 2023. The initial calibration window has no credit data, so that regime is explicitly unavailable; the full-feature models impute the missing input earlier in the sample.",
 "- Searches are narrow and tune log-MSE rather than QLIKE. Log forecasts are exponentiated without a separate retransformation correction.",
 "- Main model-versus-HAR p-values are nominal; ablation p-values additionally report Holm adjustment. Average winners are not automatically statistically superior to runners-up.","",
 "## Files","",
 "- `report/analysis.md`: generated research report and coverage diagnostics.",
 "- `results/`: metrics, feature ablation, input/run provenance and runtime record.",
 "- `data/research_snapshot/`: portable retained inputs with checksums.",
 "- `data/gold/macro_vol/`: generated row-level forecasts (ignored by Git; recreated by the runner).",
 "- `figures/macro_gallery/`: ten diagnostic figures.",
 "- `tests/testthat/`: timing, leakage, revision, snapshot and publication regression tests.",
 "- `archive/`: earlier case studies and historical material.")
writeLines(readme,"README.md")
write_macro_report(list(metrics=metrics,dm_tests=fread("results/dm_tests.csv"),
  regime_coverage=coverage),fread("results/vintage_coverage.csv"),full,
  list(project_root=getwd(),reproduction_scope=headline$reproduction_scope,
    input_provenance=headline$input_provenance))
report <- readLines("report/analysis.md")
report <- gsub("A full numerical rebuild requires the private source lake. The public demo verifies mechanics, not the full headline result.", "A raw-source reconstruction requires the unavailable source lake. The included retained snapshots support a complete model replay; the demo checks mechanics on a separate illustrative fixture.", report, fixed=TRUE)
report <- gsub("Before the full pipeline, set `FINANCIAL_RESEARCH_UPSTREAM_ROOT` to the supplied source-lake directory. For a portable check that needs no private data, run:", "For the current retained-input release, run `Rscript --vanilla scripts/complete_release.R`. The legacy targets pipeline above additionally requires the original source lake and its separate dependency environment. For the quick fixture demo, run:", report, fixed=TRUE)
# Idempotently replace the supplemental ablation section on repeated finalization.
marker <- match("## Matched-feature ablation",report)
if(!is.na(marker)) report<-report[seq_len(marker-1L)]
writeLines(c(report,"","## Matched-feature ablation","",
 "These comparisons hold the estimator and evaluation protocol fixed while adding macro inputs to HAR + VIX. Negative full-minus-base QLIKE favours the full feature set. Holm adjustment covers the eight reported ablation tests.","",write_markdown_table(ablation)),"report/analysis.md")
cat(summary,"\n");print(ablation)
