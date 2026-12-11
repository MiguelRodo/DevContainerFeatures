args <- commandArgs(trailingOnly = TRUE)
r_version <- args[[1L]]
mode <- args[[2L]]

stopifnot(
  Sys.info()[["effective_user"]] == "rstudio",
  as.character(getRversion()) == r_version,
  as.character(getNamespaceVersion("renv")) == "1.0.3",
  Sys.getenv("DCF_RETAINED_USER_SETTING") == "true"
)

library_path <- .libPaths()[1L]
cache <- renv::paths$cache()[1L]
r_minor <- paste0("/R-", sub("\\.[^.]+$", "", r_version), "/")
stopifnot(
  startsWith(library_path, "/renv/runtime/library/"),
  startsWith(cache, "/renv/runtime/cache/"),
  grepl(r_minor, library_path, fixed = TRUE),
  grepl(r_minor, cache, fixed = TRUE),
  file.access("/renv/runtime", 2L) == 0L
)

if (identical(mode, "absent")) {
  stopifnot(!length(find.package("dcRetained", quiet = TRUE)))
  cat("Paths:", library_path, cache, "\n")
} else {
  package_path <- find.package("dcRetained", lib.loc = library_path)
  target <- normalizePath(package_path)
  ns <- loadNamespace("dcRetained", lib.loc = library_path)
  dll <- normalizePath(getLoadedDLLs()[["dcRetained"]][["path"]])
  stopifnot(
    packageVersion("dcRetained", lib.loc = library_path) == "1.0.0",
    getExportedValue(ns, "compiled_for")() == r_version,
    file.access(cache, 2L) == 0L,
    nzchar(Sys.readlink(package_path)),
    startsWith(target, paste0(cache, "/dcRetained/1.0.0/")),
    startsWith(dll, paste0(target, "/"))
  )
  cat("Paths:", library_path, cache, target, dll, "\n")
}
