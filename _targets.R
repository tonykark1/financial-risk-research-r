library(targets)

tar_option_set(
  packages = c(
    "data.table", "DBI", "duckdb", "jsonlite", "yaml", "checkmate",
    "digest", "ggplot2", "slider", "sandwich", "lmtest", "glmnet",
    "ranger", "xgboost", "htmltools", "knitr"
  ),
  format = "rds",
  seed = 20260813,
  error = "stop"
)

tar_source("R")

list(
  tar_target(config_file, "config.yml", format = "file"),
  tar_target(upstream_override, Sys.getenv("FINANCIAL_RESEARCH_UPSTREAM_ROOT"),
    cue = tar_cue(mode = "always")),
  tar_target(config, { upstream_override; project_config(config_file) }),
  tar_target(macro_source_files, upstream_path(config, c(config$upstream_duckdb,
    file.path("data/gold/macro_forecasting",
      paste0(c("realized_volatility", "market_daily", "macro_vintages_long"), ".parquet")))),
    format = "file"),
  tar_target(macro_publication_config, {
    paths <- macro_source_files
    hashes <- vapply(paths, function(path) digest::digest(file = path, algo = "sha256"),
      character(1))
    modifyList(config, list(reproduction_scope = "raw_source_lake",
      input_provenance = list(
        source_sha256 = as.list(setNames(hashes, basename(paths))),
        provider_revision_history_independently_verified = FALSE)))
  }),
  tar_target(project_directories, ensure_project_directories(config$project_root)),
  tar_target(macro_data, { macro_source_files; build_macro_forecast_panel(config) }),
  tar_target(macro_vintage_coverage, build_macro_vintage_coverage(macro_data, config)),
  tar_target(macro_model_suite, run_macro_model_suite(macro_data, config)),
  tar_target(macro_evaluation, evaluate_macro_models(macro_model_suite, config)),
  tar_target(macro_importance, run_macro_feature_stability(macro_data, config)),
  tar_target(
    public_results,
    write_public_macro_results(macro_evaluation, macro_vintage_coverage,
      macro_model_suite$predictions, macro_publication_config),
    format = "file"
  ),
  tar_target(
    macro_figures,
    build_macro_gallery(macro_model_suite, macro_evaluation,
      macro_vintage_coverage, config),
    format = "file"
  ),
  tar_target(
    macro_report,
    {
      public_results
      macro_figures
      write_macro_report(macro_evaluation, macro_vintage_coverage,
        macro_model_suite$predictions, macro_publication_config)
    },
    format = "file"
  ),
  tar_target(
    test_files,
    list.files("tests/testthat", pattern = "\\.R$", full.names = TRUE),
    format = "file"
  ),
  tar_target(test_results, { test_files; run_test_suite() }, format = "file")
)
