if ("--raw-source" %in% commandArgs(trailingOnly = TRUE)) {
  source("scripts/verify_raw_release.R")
  quit(save = "no", status = 0L)
}
source("scripts/snapshot_runtime.R")
# Verify a completed release from the repository root; no DuckDB required.
library(data.table)
library(jsonlite)
for (f in list.files("R", pattern="\\.R$", recursive=TRUE, full.names=TRUE)) source(f)
fail <- function(message) stop(message, call.=FALSE)
headline <- read_json("results/headline_metrics.json", simplifyVector=TRUE)
if (!identical(headline$result_status,"current") || !identical(headline$method_revision,macro_method_revision()))
  fail("Release requires a rebuild under the current method")
manifest <- read_json("results/run_manifest.json", simplifyVector=TRUE)
if (!identical(manifest$status,"completed") || !identical(manifest$method_revision,macro_method_revision()) ||
    !identical(headline$reproduction_scope,manifest$reproduction_scope)) fail("Run provenance mismatch")
if (is.null(manifest$release_source_sha256)) fail("Missing source-code provenance")
for (path in names(manifest$release_source_sha256)) {
  if (!file.exists(path) || !identical(digest::digest(file=path,algo="sha256"),
      manifest$release_source_sha256[[path]])) fail(paste("Release source changed:",path))
}
snapshot <- load_macro_snapshot(getwd())
if (!identical(manifest$input_provenance$forecast_inputs_sha256,snapshot$provenance$forecast_inputs_sha256) ||
    !identical(manifest$input_provenance$retained_macro_releases_sha256,snapshot$provenance$retained_macro_releases_sha256))
  fail("Run does not match retained input hashes")
prediction_path <- "data/gold/macro_vol/walk_forward_predictions.parquet"
if (!identical(digest::digest(file=prediction_path,algo="sha256"),manifest$prediction_sha256)) fail("Prediction hash mismatch")
p <- as.data.table(arrow::read_parquet(prediction_path))
assert_current_macro_predictions(p)
if (anyDuplicated(p[,.(model,horizon,forecast_date)]) || any(!is.finite(p$predicted_variance)) ||
    any(!is.finite(p$actual_variance)) || any(p$predicted_variance <= 0)) fail("Invalid or duplicate prediction rows")
if (any(p$training_end >= p$forecast_date) || any(p$target_available_date <= p$forecast_date)) fail("Invalid forecast chronology")
config <- yaml::read_yaml("config.yml")$default
expected_models <- names(macro_predictor_sets(snapshot$panel))
if (!setequal(unique(p$model), expected_models) ||
    !setequal(unique(p$horizon), config$macro_vol$horizons_days)) fail("Model/horizon coverage mismatch")
for (h in unique(p$horizon)) {
  available_col <- paste0("target_available_date_",h,"d")
  target_col <- paste0("log_forward_rv_",h,"d")
  eligible <- snapshot$panel[!is.na(get(target_col)) & !is.na(get(available_col))]
  expected_dates <- eligible$date[seq.int(config$macro_vol$initial_window_days + 1L,nrow(eligible))]
  for (model_name in expected_models) {
    observed_dates <- sort(p[horizon==h & model==model_name]$forecast_date)
    if (!identical(as.Date(observed_dates), as.Date(expected_dates))) fail("Missing forecast origins")
  }
  rows <- p[horizon==h]
  matched <- match(rows$forecast_date,snapshot$panel$date)
  if (anyNA(matched) || max(abs(rows$actual_variance-snapshot$panel[[paste0("forward_rv_",h,"d")]][matched]))>1e-10)
    fail("Actuals do not match reconstructed forward variance")
  train_end <- match(rows$training_end,snapshot$panel$date)
  if (anyNA(train_end) || any(snapshot$panel[[paste0("target_available_date_",h,"d")]][train_end] >= rows$forecast_date))
    fail("Training label availability violation")
}
metrics <- p[,.(forecasts=.N, QLIKE=qlike(actual_variance,predicted_variance),
  log_MSE=mean((actual-prediction)^2), RMSE=rmse(actual_variance,predicted_variance),
  MAE=mae(actual_variance,predicted_variance)),by=.(model,horizon)]
metrics[,rank_QLIKE:=frank(QLIKE,ties.method="min"),by=horizon]
compare <- function(actual,expected,keys,label) {
  actual<-copy(actual);expected<-copy(expected)
  setorderv(actual,keys);setorderv(expected,keys)
  if (!isTRUE(all.equal(actual,expected,check.attributes=FALSE,tolerance=1e-10))) fail(paste(label,"differs from recomputed values"))
}
compare(fread("results/model_metrics.csv"),metrics,c("horizon","model"),"CSV metrics")
compare(as.data.table(arrow::read_parquet("data/gold/macro_vol/model_metrics.parquet")),metrics,c("horizon","model"),"Parquet metrics")
har <- p[model=="HAR",.(horizon,forecast_date,har_prediction=predicted_variance)]
paired <- merge(p,har,by=c("horizon","forecast_date"))
dm <- paired[model!="HAR",dm_hac_test(actual_variance,predicted_variance,har_prediction,horizon[[1]]),by=.(model,horizon)]
compare(fread("results/dm_tests.csv"),dm,c("horizon","model"),"DM tests")
regimes <- define_macro_regimes(snapshot$panel)
compare(fread("results/regime_coverage.csv"),summarize_macro_regime_coverage(regimes),"regime","Regime coverage")
best <- metrics[, .SD[which.min(QLIKE)],by=horizon][order(horizon)]
saved_best <- as.data.table(headline$best_qlike_by_horizon)[order(horizon_days)]
if (!identical(best$model,saved_best$model) || max(abs(best$QLIKE-saved_best$qlike))>1e-9 ||
    headline$model_forecasts!=nrow(p) || headline$failed_forecast_rows!=0 ||
    headline$model_horizon_combinations!=nrow(metrics) || headline$unique_forecast_dates!=uniqueN(p$forecast_date))
  fail("Headline does not match predictions")
figures <- c("figures/benchmark-relative-qlike.png",list.files("figures/macro_gallery",pattern="\\.png$",full.names=TRUE))
if(length(figures)!=11L) fail("Expected eleven figures")
signature <- as.raw(c(0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a))
for(path in figures) {
  handle<-file(path,"rb");actual<-readBin(handle,"raw",n=8L);close(handle)
  if(!identical(signature,actual)) fail(paste("Invalid PNG",path))
}
runtime <- read_json("demo/output/runtime.json",simplifyVector=TRUE)
if(!identical(runtime$status,"completed") || !isTRUE(runtime$within_runtime_contract)) fail("Demo runtime contract failed")
if (is.null(manifest$ablation_prediction_sha256)) fail("Missing ablation provenance")
if (!identical(digest::digest(file="data/gold/macro_vol/ablation_predictions.parquet",algo="sha256"),
    manifest$ablation_prediction_sha256)) fail("Ablation prediction hash mismatch")
baseline <- as.data.table(arrow::read_parquet("data/gold/macro_vol/ablation_predictions.parquet"))
assert_current_macro_predictions(baseline)
ab <- merge(p[model %in% c("Ridge","Elastic_Net")],baseline,
  by=c("model","horizon","forecast_date"),suffixes=c("_full","_base"))
if(nrow(ab)!=nrow(baseline) || any(ab$actual_full!=ab$actual_base)) fail("Unpaired ablation dates")
expected_ablation <- ab[, {
  test <- dm_hac_test(actual_variance_full,predicted_variance_full,predicted_variance_base,horizon[[1]])
  f <- qlike(actual_variance_full,predicted_variance_full)
  b <- qlike(actual_variance_base,predicted_variance_base)
  .(forecasts=.N,full_QLIKE=f,HAR_VIX_only_QLIKE=b,full_minus_base_QLIKE=f-b,
    DM_statistic=test$statistic,nominal_p_value=test$p_value)
},by=.(model,horizon)]
expected_ablation[,holm_p_value:=p.adjust(nominal_p_value,"holm")]
compare(fread("results/feature_ablation.csv"),expected_ablation,c("model","horizon"),"Feature ablation")
cat(sprintf("Release verified: %s forecasts; %s model/horizon combinations; metrics, DM tests, chronology, hashes and figures agree.\n",nrow(p),nrow(metrics)))
cat("Reproduction scope:",manifest$reproduction_scope,"\n")
