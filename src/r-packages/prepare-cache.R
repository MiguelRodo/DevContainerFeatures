root <- Sys.getenv("RENV_PATHS_CACHE")
if (dir.exists(root) && length(find.package("renv", quiet = TRUE))) {
    path <- renv::paths$cache()
    stopifnot(length(path) == 1L, startsWith(path, paste0(root, "/")))
    if (!dir.exists(path)) stopifnot(dir.create(path, recursive = TRUE))
    ignore <- file.path(path, ".renvignore")
    if (!file.exists(ignore)) writeLines("*", ignore)
    writeLines(ignore, file.path(commandArgs(TRUE)[1L], "baked-cache"))
}
