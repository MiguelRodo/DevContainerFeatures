local({
    if (Sys.getenv("R_PACKAGES_MODE") == "off") return(invisible(NULL))
    root <- "/r-packages"
    abi <- readLines("/usr/local/share/r-packages/abi", n = 1L)
    unset <- function(key) is.na(Sys.getenv(key, unset = NA_character_))
    if (unset("RENVVV_RESTORE_POLICY")) Sys.setenv(RENVVV_RESTORE_POLICY = "exact_or_newer")
    path <- function(kind) file.path(root, "renv", kind, abi)
    if (file.access(root, 3L) != 0L) {
        warning("Bind writable storage to /r-packages or set R_PACKAGES_MODE=off.")
        return(invisible(NULL))
    }
    if (Sys.getenv("R_PACKAGES_INITIAL") == "__automatic__" &&
        Sys.getenv("R_LIBS_USER") == base:::.expand_R_libs_env_var("%U")) {
        lib <- file.path(root, "library", abi)
        if (!dir.exists(lib)) dir.create(lib, recursive = TRUE, mode = "0700", showWarnings = FALSE)
        if (file.access(lib, 3L) != 0L) stop("Cannot write R package library ", lib)
        Sys.setenv(R_LIBS_USER = lib)
        .libPaths(c(lib, .libPaths()))
    }
    if (unset("RENV_PATHS_CACHE")) {
        cache <- path("cache")
        baked <- "/renv/cache"
        marker <- "/usr/local/share/r-packages/baked-cache"
        if (file.exists(marker) && file.exists(readLines(marker, n = 1L)) &&
            file.access(baked, 5L) == 0L &&
            normalizePath(cache, mustWork = FALSE) != normalizePath(baked))
            cache <- paste(cache, baked, sep = .Platform$path.sep)
        Sys.setenv(RENV_PATHS_CACHE = cache)
    }
    if (unset("RENV_PATHS_ROOT")) Sys.setenv(RENV_PATHS_ROOT = path("state"))
    if (unset("RENV_PATHS_LIBRARY_ROOT") && unset("RENV_PATHS_LIBRARY"))
        Sys.setenv(RENV_PATHS_LIBRARY_ROOT = path("library"))
    if (unset("RENV_PATHS_SANDBOX")) Sys.setenv(RENV_PATHS_SANDBOX = path("sandbox"))
})
