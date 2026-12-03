test_that("inner validation purges overlapping labels at every horizon", {
  dates <- as.Date("2020-01-01") + seq_len(300)
  for (horizon in c(1L, 5L, 10L, 22L)) {
    available <- dates + horizon
    split <- chronological_validation_indices(dates, available)
    expect_true(all(available[split$train] < min(dates[split$validation])))
    expect_equal(length(split$train), 240L - horizon)
    expect_equal(split$validation, 241:300)
  }
  expect_error(chronological_validation_indices(rev(dates), dates), "ordered dates")
  expect_error(chronological_validation_indices(dates, dates + 1000), "after validation purge")
  expect_error(chronological_validation_indices(dates, c(NA, dates[-1])), "availability dates")
})

test_that("inner preprocessing excludes validation and purged predictors", {
  dates <- as.Date("2020-01-01") + seq_len(300)
  train <- data.table::data.table(date = dates, target_available_date = dates + 22,
    x1 = as.numeric(seq_len(300)), x2 = sin(seq_len(300)), response = seq_len(300))
  before <- prepare_validation_data(train, "response", c("x1", "x2"),
    "date", "target_available_date")
  changed <- data.table::copy(train)
  excluded <- setdiff(seq_len(300), before$split$train)
  changed[excluded, `:=`(x1 = 1e12, x2 = NA_real_)]
  after <- prepare_validation_data(changed, "response", c("x1", "x2"),
    "date", "target_available_date")
  expect_equal(before$prep, after$prep)
  expect_equal(before$x[before$split$train, ], after$x[after$split$train, ])
  fitted <- fit_forecast_model(train, "response", c("x1", "x2"), "Ridge")
  expect_equal(fitted$prep, training_preprocessor(train, c("x1", "x2")))
  expect_true(all(is.finite(predict_forecast_model(fitted, train[1:2]))))
  expect_error(fit_forecast_model(train[, .(x1, x2, response)], "response",
    c("x1", "x2"), "Ridge"), "availability dates")
})

test_that("old revisions cannot displace newer macro observations", {
  releases <- data.table::data.table(series_id = "X",
    observation_date = as.Date(c("2020-02-01", "2020-01-01", "2020-02-01")),
    available_date = as.Date(c("2020-03-01", "2020-03-02", "2020-03-04")),
    normalized_value = c(20, 11, 21))
  dates <- as.Date(c("2020-03-03", "2020-02-29", "2020-03-04"))
  got <- asof_macro_series(dates, releases, "X")
  expect_equal(got$date, dates)
  expect_equal(got$value, c(20, NA_real_, 21))
  expect_equal(got$observation_date, as.Date(c("2020-02-01", NA, "2020-02-01")))
  expect_true(all(got$source_available_date <= got$date, na.rm = TRUE))
  duplicated <- data.table::rbindlist(list(releases, releases[1]))
  expect_equal(asof_macro_series(dates, duplicated, "X"), got)
  conflicting <- data.table::copy(releases[1])[, normalized_value := 999]
  expect_error(asof_macro_series(dates, rbind(releases, conflicting), "X"), "Conflicting")
})

test_that("missing regime calibration is reported rather than silently disappearing", {
  panel <- data.table::data.table(date = as.Date("2020-01-01") + 1:300,
    vix = 20 + sin(1:300), credit_spread_change_22d = c(rep(NA_real_, 100), rep(2, 200)),
    equity_drawdown_22d = rep(-0.02, 300), policy_rate_change_63d = rep(0, 300),
    CPIAUCSL = rep(100, 300), INDPRO = rep(100, 300))
  regimes <- define_macro_regimes(panel, 100L)
  coverage <- summarize_macro_regime_coverage(regimes)
  expect_setequal(coverage$regime, macro_regime_columns())
  spread <- coverage[regime == "credit_spread_widening"]
  expect_equal(spread$status, "unavailable_no_calibration_data")
  expect_equal(spread$missing_dates, 300L)
  expect_equal(spread$active_dates, 0L)
  expect_true(is.na(spread$first_observed_date))
  expect_true(all(is.na(regimes$credit_spread_widening)))
  expect_equal(coverage[regime == "rapid_tightening"]$status, "available_no_active_dates")
  panel[1:100, credit_spread_change_22d := seq(-1, 1, length.out = 100)]
  covered <- summarize_macro_regime_coverage(define_macro_regimes(panel, 100L))
  expect_equal(covered[regime == "credit_spread_widening"]$status, "available")
})

test_that("historical predictions cannot be republished as the corrected method", {
  expect_error(assert_current_macro_predictions(data.table::data.table(prediction = 1)), "predate")
  expect_error(assert_current_macro_predictions(data.table::data.table(method_revision = "old")), "predate")
  expect_silent(assert_current_macro_predictions(data.table::data.table(method_revision = macro_method_revision())))
  metrics <- data.table::data.table(model = c("XGBoost", "HAR"), horizon = 1L, QLIKE = c(1, 2))
  expect_match(macro_winner_summary(metrics), "1 days: XGBoost", fixed = TRUE)
})

test_that("walk-forward forwards custom availability columns into tuning", {
  dates <- as.Date("2020-01-01") + 1:160
  panel <- data.table::data.table(origin = dates, available = dates + 5,
    x1 = sin(1:160), x2 = cos(1:160), y = sin(1:160) + cos(1:160))
  predictions <- run_walk_forward(panel, "y", c("x1", "x2"), "Ridge", 5,
    initial_window = 140L, date_col = "origin", target_available_col = "available")
  expect_equal(nrow(predictions), 20L)
  expect_true(all(is.finite(predictions$prediction)))
})

test_that("publication reports computed winners and unavailable regimes", {
  root <- tempfile("publication-")
  dir.create(root)
  on.exit(unlink(root, recursive = TRUE), add = TRUE)
  metrics <- data.table::data.table(model = c("HAR", "HAR_VIX", "XGBoost"),
    horizon = 1L, forecasts = 2L, QLIKE = c(3, 2, 1), RMSE = c(3, 2, 1), rank_QLIKE = 3:1)
  coverage <- data.table::data.table(regime = macro_regime_columns(),
    status = c("available", "available", "unavailable_no_calibration_data", rep("available", 3)))
  evaluation <- list(metrics = metrics,
    dm_tests = data.table::data.table(model = "HAR_VIX", horizon = 1L, statistic = -1, p_value = 0.3),
    regime_metrics = data.table::data.table(horizon = 1L, regime = "high_vix", model = "HAR", QLIKE = 3),
    regime_coverage = coverage)
  vintages <- data.table::data.table(series_id = "X", distinct_visible_releases = 1L,
    median_release_lag_days = 1, revision_provenance_status = "not_independently_verified")
  predictions <- data.table::data.table(forecast_date = as.Date("2020-01-01") + 1:2,
    prediction = c(1, 2), method_revision = macro_method_revision())
  config <- list(project_root = root)
  paths <- write_public_macro_results(evaluation, vintages, predictions, config)
  expect_true(all(file.exists(paths)))
  expect_true("regime_coverage.csv" %in% basename(paths))
  headline <- jsonlite::read_json(file.path(root, "results/headline_metrics.json"))
  expect_equal(headline$result_status, "current")
  expect_equal(headline$best_qlike_by_horizon[[1]]$model, "XGBoost")
  report <- write_macro_report(evaluation, vintages, predictions, config)
  contents <- paste(readLines(report), collapse = "\n")
  expect_match(contents, "1 days: XGBoost", fixed = TRUE)
  expect_match(contents, "unavailable_no_calibration_data", fixed = TRUE)
  expect_false(grepl("Elastic Net leads", contents, fixed = TRUE))
})
