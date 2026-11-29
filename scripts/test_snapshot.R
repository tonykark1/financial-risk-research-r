source("scripts/snapshot_runtime.R")
testthat::test_dir("tests/testthat", reporter="summary", stop_on_failure=TRUE)
