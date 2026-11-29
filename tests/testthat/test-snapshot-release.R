
test_that("snapshot replay validates inputs and reconstructs forward targets", {
  root <- normalizePath(testthat::test_path("..", ".."), winslash = "/")
  skip_if_not(dir.exists(file.path(root, "data", "research_snapshot")),
    "Private research snapshot is not distributed with the public repository.")
  x <- load_macro_snapshot(root)
  expect_equal(nrow(x$panel), 5309L)
  expect_false(x$provenance$raw_source_lake_available)
  expect_true(all(x$macro_asof$source_available_date <= x$macro_asof$date, na.rm = TRUE))
  expect_equal(x$panel$forward_rv_1d[-nrow(x$panel)], x$panel$rv_1d[-1L])
})

test_that("XGBoost matrix interface is finite and reproducible", {
  dates <- as.Date("2020-01-01") + 1:160
  x <- data.table::data.table(date = dates, target_available_date = dates + 5,
    x1 = sin(1:160), x2 = cos(1:160), response = sin(1:160))
  a <- fit_forecast_model(x, "response", c("x1", "x2"), "XGBoost", seed = 42L)
  b <- fit_forecast_model(x, "response", c("x1", "x2"), "XGBoost", seed = 42L)
  expect_true(all(is.finite(predict_forecast_model(a, x[1:5]))))
  expect_equal(predict_forecast_model(a, x[1:5]), predict_forecast_model(b, x[1:5]))
})
