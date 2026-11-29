# Run with the R version recorded in renv.snapshot.lock.
dir.create(".r-lib-snapshot", showWarnings=FALSE)
source("scripts/snapshot_runtime.R")
if (!requireNamespace("renv", quietly=TRUE))
  install.packages("renv", lib=".r-lib-snapshot", repos="https://cloud.r-project.org")
renv::restore(lockfile="renv.snapshot.lock", library=".r-lib-snapshot", prompt=FALSE)
