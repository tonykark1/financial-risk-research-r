source("scripts/snapshot_runtime.R")
# Run from the repository root with Rscript --vanilla scripts/rebuild_snapshot.R.
# SNAPSHOT_WORKERS controls process parallelism (default: 2).
started <- proc.time()[["elapsed"]]
root <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
for (file in list.files("R", pattern = "\\.R$", recursive = TRUE, full.names = TRUE)) source(file)
required <- c("arrow", "data.table", "digest", "jsonlite", "yaml", "glmnet", "ranger",
  "xgboost", "sandwich", "lmtest", "ggplot2", "knitr", "htmltools", "testthat", "targets")
for (package in required) if (!requireNamespace(package, quietly = TRUE)) stop("Missing package: ", package)
config <- yaml::read_yaml("config.yml")$default
config$project_root <- root
config$reproduction_scope <- "retained_input_replay"
macro_data <- load_macro_snapshot(root)
config$input_provenance <- macro_data$provenance
key_files <- c("R/macro_vol/walk_forward.R", "R/macro_vol/models.R", "R/macro_vol/data.R",
  "R/macro_vol/snapshot.R", "R/io.R", "config.yml")
versions <- vapply(required, function(p) as.character(utils::packageVersion(p)), character(1))
key <- digest::digest(list(config, macro_data$provenance, versions,
  vapply(key_files, function(f) digest::digest(file=f, algo="sha256"), character(1))), algo="sha256")
checkpoint <- file.path(root, "work/snapshot-rebuild", key)
dir.create(checkpoint, recursive=TRUE, showWarnings=FALSE)
workers <- as.integer(Sys.getenv("SNAPSHOT_WORKERS", "2"))
if (!is.finite(workers) || workers < 1 || workers > 4) stop("SNAPSHOT_WORKERS must be between 1 and 4")
run_horizon <- function(h) {
  cfg <- config
  cfg$macro_vol$horizons_days <- h
  cfg$project_root <- file.path(checkpoint, paste0("h", h))
  dir.create(cfg$project_root, recursive=TRUE, showWarnings=FALSE)
  saved <- file.path(cfg$project_root, "suite.rds")
  if (file.exists(saved)) return(readRDS(saved))
  suite <- run_macro_model_suite(macro_data, cfg)
  if (any(!is.finite(suite$predictions$prediction))) stop("Non-finite predictions at horizon ", h)
  saveRDS(suite, saved)
  message("Completed horizon ", h)
  suite
}
cached_horizons <- config$macro_vol$horizons_days[file.exists(file.path(checkpoint,
  paste0("h",config$macro_vol$horizons_days),"suite.rds"))]
if (workers == 1L) {
  suites <- lapply(config$macro_vol$horizons_days, run_horizon)
} else {
  cluster <- parallel::makePSOCKcluster(workers, outfile = file.path(checkpoint, "workers.log"), rscript_args = "--vanilla")
  suites <- tryCatch({
    parallel::clusterExport(cluster, c("root", "config", "macro_data", "checkpoint", "run_horizon"), envir=environment())
    parallel::clusterEvalQ(cluster, {
      setwd(root)
      source("scripts/snapshot_runtime.R")
      for (f in list.files("R", pattern="\\.R$", recursive=TRUE, full.names=TRUE)) source(f)
      NULL
    })
    parallel::parLapplyLB(cluster, config$macro_vol$horizons_days, run_horizon)
  }, finally = parallel::stopCluster(cluster))
}
suite <- suites[[1L]]
suite$predictions <- data.table::rbindlist(lapply(suites, `[[`, "predictions"))
write_parquet_duckdb(suite$predictions, "data/gold/macro_vol/walk_forward_predictions.parquet")
write_parquet_duckdb(suite$panel, "data/gold/macro_vol/forecast_panel.parquet")
evaluation <- evaluate_macro_models(suite, config)
coverage <- build_macro_vintage_coverage(macro_data, config)
importance <- run_macro_feature_stability(macro_data, config)
write_public_macro_results(evaluation, coverage, suite$predictions, config)
build_macro_gallery(suite, evaluation, coverage, config)
write_macro_report(evaluation, coverage, suite$predictions, config)
manifest <- list(status="completed", method_revision=macro_method_revision(),
  reproduction_scope=config$reproduction_scope, input_provenance=config$input_provenance,
  run_key=key, R=as.character(getRversion()), packages=as.list(versions),
  workers=workers, cached_horizons=as.integer(cached_horizons), elapsed_seconds=unname(proc.time()[["elapsed"]]-started),
  prediction_sha256=digest::digest(file="data/gold/macro_vol/walk_forward_predictions.parquet",algo="sha256"),
  completed_utc=format(Sys.time(),tz="UTC",usetz=TRUE))
jsonlite::write_json(manifest,"results/run_manifest.json",auto_unbox=TRUE,pretty=TRUE,digits=12)
writeLines(capture.output(sessionInfo()), "results/session_info.txt")
cat("Snapshot rebuild complete.\n")
