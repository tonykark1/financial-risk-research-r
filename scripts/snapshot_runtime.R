# Optional isolated snapshot library; --vanilla avoids the legacy source-lake autoloader.
if (dir.exists(".r-lib-snapshot")) {
  .libPaths(c(normalizePath(".r-lib-snapshot", winslash="/"), .libPaths()))
}
