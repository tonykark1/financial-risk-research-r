test_that("committed metrics support the headline result", {
  path <- testthat::test_path("..", "..", "results", "model_metrics.csv")
  skip_if_not(file.exists(path), "committed result snapshot not present")
  metrics <- data.table::fread(path)
  expect_equal(nrow(metrics), 28L)
  expect_equal(data.table::uniqueN(metrics$model), 7L)
  expect_equal(sort(unique(metrics$horizon)), c(1L, 5L, 10L, 22L))
  expect_equal(sum(metrics$forecasts), 127218L)
  best <- metrics[, .SD[which.min(QLIKE)], by = horizon]
  headline_path <- testthat::test_path("..", "..", "results",
    "headline_metrics.json")
  headline <- jsonlite::read_json(headline_path, simplifyVector = TRUE)
  expect_true(headline$result_status %in% c("current", "historical_rebuild_required"))
  if (headline$result_status == "current") {
    expect_identical(headline$method_revision, macro_method_revision())
  } else {
    expect_identical(headline$current_code_method_revision, macro_method_revision())
  }
  saved_best <- data.table::as.data.table(headline$best_qlike_by_horizon)
  expect_equal(best$model, saved_best$model[match(best$horizon, saved_best$horizon_days)])
  expect_equal(headline$failed_forecast_rows, 0L)
})
