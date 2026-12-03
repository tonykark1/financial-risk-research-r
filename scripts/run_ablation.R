source("scripts/snapshot_runtime.R")
for (f in list.files("R", pattern="\\.R$", recursive=TRUE, full.names=TRUE)) source(f)
config <- yaml::read_yaml("config.yml")$default
config$project_root <- normalizePath(getwd(),winslash="/")
macro_data <- load_macro_snapshot(config$project_root)
rows <- list(); k <- 0L
for (h in config$macro_vol$horizons_days) {
  target <- paste0("log_forward_rv_",h,"d")
  available <- paste0("target_available_date_",h,"d")
  panel <- macro_data$panel[!is.na(get(target)) & !is.na(get(available))]
  for (model in c("Ridge","Elastic_Net")) {
    message("Matched HAR+VIX ablation: ",model," ",h,"d")
    k <- k+1L
    rows[[k]] <- run_walk_forward(panel,target,
      c("log_har_daily","log_har_weekly","log_har_monthly","log_vix"),model,h,
      config$macro_vol$initial_window_days,config$macro_vol$retrain_frequency_days,
      target_available_col=available,seed=config$seed)
  }
}
p <- data.table::rbindlist(rows)
if(any(!is.finite(p$prediction))) stop("Ablation fitting failed")
p[,`:=`(actual_variance=exp(actual),predicted_variance=exp(prediction),
  feature_set="HAR_plus_VIX_only",method_revision=macro_method_revision())]
write_parquet_duckdb(p,"data/gold/macro_vol/ablation_predictions.parquet")
cat("Matched-feature ablation fits completed.\n")
