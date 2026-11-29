load_macro_snapshot <- function(root) {
  folder <- file.path(root, "data/research_snapshot")
  provenance <- jsonlite::read_json(file.path(folder, "provenance.json"), simplifyVector = TRUE)
  for (entry in c(forecast_inputs = "forecast_inputs.parquet", retained_macro_releases = "retained_macro_releases.parquet")) {
    key <- if (entry == "forecast_inputs.parquet") "forecast_inputs_sha256" else "retained_macro_releases_sha256"
    if (!identical(digest::digest(file = file.path(folder, entry), algo = "sha256"), provenance[[key]]))
      stop("Snapshot checksum mismatch: ", entry)
  }
  panel <- data.table::as.data.table(arrow::read_parquet(file.path(folder, "forecast_inputs.parquet")))
  releases <- data.table::as.data.table(arrow::read_parquet(file.path(folder, "retained_macro_releases.parquet")))
  if (anyNA(panel$date) || anyDuplicated(panel$date) || is.unsorted(panel$date))
    stop("Snapshot dates must be complete, unique and ordered")
  if (any(!is.finite(panel$rv_1d)) || any(panel$rv_1d < 0) ||
      max(abs(panel$rv_1d - panel$log_return^2)) > 1e-12) stop("Snapshot return variance mismatch")
  series <- sort(unique(releases$series_id))
  macro_long <- data.table::rbindlist(lapply(series, function(s) asof_macro_series(panel$date, releases, s)))
  if (any(macro_long$source_available_date > macro_long$date, na.rm = TRUE)) stop("Future release in snapshot replay")
  # Reapply corrected selection to the retained records, without claiming that
  # the original provider's complete release history has been recovered.
  for (s in series) {
    values <- macro_long[series_id == s]$value
    if (s %in% names(panel) && !isTRUE(all.equal(panel[[s]], values, check.attributes = FALSE)))
      stop("Retained release reconstruction differs from saved panel for ", s)
    data.table::set(panel, j = s, value = values)
  }
  rebuilt <- build_forward_variance_targets(panel)
  for (h in c(1, 5, 10, 22)) {
    name <- paste0("forward_rv_", h, "d")
    if (!isTRUE(all.equal(panel[[name]], rebuilt[[name]], check.attributes = FALSE)))
      stop("Snapshot forward-target mismatch at horizon ", h)
  }
  list(panel = rebuilt, macro_asof = macro_long, selected_series = series, provenance = provenance)
}
