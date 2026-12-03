# Run after targets::tar_make(names = macro_report) from the project root.
library(data.table)
for (file in list.files("R", pattern = "[.]R$", recursive = TRUE, full.names = TRUE))
  source(file)
config <- targets::tar_read(config)
inputs <- targets::tar_read(macro_source_files)
digest_file <- function(path) digest::digest(file = path, algo = "sha256")
source_hashes <- as.list(setNames(vapply(inputs, digest_file, character(1)), basename(inputs)))
panel <- targets::tar_read(macro_data)$panel
pred_path <- "data/gold/macro_vol/walk_forward_predictions.parquet"
pred <- read_parquet_sql(pred_path)
assert_current_macro_predictions(pred)
models <- names(macro_predictor_sets(panel))
stopifnot(setequal(pred$model, models),
  setequal(pred$horizon, config$macro_vol$horizons_days),
  !anyDuplicated(pred[, .(horizon, model, forecast_date)]),
  all(is.finite(pred$predicted_variance) & pred$predicted_variance > 0),
  all(is.finite(pred$actual_variance)))
for (h in config$macro_vol$horizons_days) {
  target <- paste0("forward_rv_", h, "d")
  available <- paste0("target_available_date_", h, "d")
  dates <- panel[is.finite(get(target)) & !is.na(get(available)), date]
  expected <- dates[-seq_len(config$macro_vol$initial_window_days)]
  for (name in models) {
    rows <- pred[horizon == h & model == name][order(forecast_date)]
    origins <- match(rows$forecast_date, panel$date)
    train_end <- match(rows$training_end, panel$date)
    stopifnot(identical(as.Date(rows$forecast_date), as.Date(expected)),
      !anyNA(train_end), all(panel[[available]][train_end] < rows$forecast_date),
      all(panel[[available]][origins] == rows$target_available_date),
      all(abs(panel[[target]][origins] - rows$actual_variance) < 1e-10))
  }
}
recomputed <- pred[, .(forecasts = .N,
  QLIKE = mean(log(pmax(predicted_variance, 1e-12)) +
    actual_variance / pmax(predicted_variance, 1e-12)),
  log_MSE = mean((actual - prediction)^2),
  RMSE = sqrt(mean((actual_variance - predicted_variance)^2)),
  MAE = mean(abs(actual_variance - predicted_variance))), by = .(model, horizon)]
recomputed[, rank_QLIKE := frank(QLIKE, ties.method = "min"), by = horizon]
published <- fread("results/model_metrics.csv")
setorder(recomputed, horizon, model)
setorder(published, horizon, model)
stopifnot(isTRUE(all.equal(recomputed, published, check.attributes = FALSE, tolerance = 1e-10)))
headline <- jsonlite::read_json("results/headline_metrics.json", simplifyVector = TRUE)
winners <- recomputed[, .SD[which.min(QLIKE)], by = horizon][order(horizon)]
stopifnot(identical(headline$method_revision, macro_method_revision()),
  identical(headline$reproduction_scope, "raw_source_lake"),
  identical(headline$input_provenance$source_sha256, source_hashes),
  identical(headline$result_status, "current"), headline$model_forecasts == nrow(pred),
  identical(headline$best_qlike_by_horizon$model, winners$model),
  all(abs(headline$best_qlike_by_horizon$qlike - winners$QLIKE) < 1e-9))
runtime <- jsonlite::read_json("demo/output/runtime.json", simplifyVector = TRUE)
stopifnot(identical(runtime$status, "completed"), isTRUE(runtime$within_runtime_contract))
figures <- c("figures/benchmark-relative-qlike.png",
  list.files("figures/macro_gallery", pattern = "[.]png$", full.names = TRUE))
signature <- as.raw(c(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a))
stopifnot(length(figures) == 11L, all(vapply(figures,
  function(path) identical(readBin(path, "raw", n = 8L), signature), logical(1))))
manifest <- list(status = "completed", method_revision = macro_method_revision(),
  reproduction_scope = "raw_source_lake", modeled_rows = nrow(panel), forecasts = nrow(pred),
  source_sha256 = source_hashes,
  prediction_sha256 = digest_file(pred_path),
  R = as.character(getRversion()))
jsonlite::write_json(manifest, "results/raw_run_manifest.json", auto_unbox = TRUE, pretty = TRUE)
print(winners)
cat("Raw-source forecast chronology, metrics, and rankings verified.\n")
