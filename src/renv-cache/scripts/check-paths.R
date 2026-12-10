can_write <- function(path) {
    path <- path.expand(path)
    while (!file.exists(path) && dirname(path) != path)
        path <- dirname(path)
    dir.exists(path) && file.access(path, 3L) == 0L
}

source("/usr/local/share/renv-cache/pak.R")
project <- getwd()
renv_cache_set_profile(project)
lockfile <- renv::paths$lockfile(project = project)
args <- commandArgs(TRUE)
if (identical(args, "lockfile")) {
    cat(lockfile)
    quit(save = "no")
}
if (identical(args, "init") && (file.exists(lockfile) || isTRUE(nzchar(Sys.readlink(lockfile), keepNA = TRUE))))
    stop("Lockfile already exists: ", lockfile, ". Use renv-cache-restore for this profile.", call. = FALSE)

restore <- identical(args, "restore")
if (restore && !file.exists(lockfile))
    quit(save = "no")

paths <- c(root = renv::paths$root(), library = renv::paths$library(project = project))
sandbox <- if (renv::config$sandbox.enabled()) renv::paths$sandbox(project = project)
cache <- if (renv::config$cache.enabled() && renv::settings$use.cache(project = project))
    renv::paths$cache()
effective <- c(lockfile = lockfile, paths, sandbox = sandbox,
               cache = if (length(cache)) paste(cache, collapse = ":"))
message("[INFO] renv paths: ", paste(names(effective), effective, sep = "=", collapse = "; "))

bad <- paths[!vapply(paths, can_write, logical(1))]
if (length(sandbox)) {
    # renv locks the sandbox directory but needs its parent for the lockfile.
    usable <- can_write(dirname(sandbox)) &&
        (can_write(sandbox) || (dir.exists(sandbox) && file.access(sandbox, 5L) == 0L &&
            identical(file.info(sandbox)$uid, file.info(tempdir())$uid)))
    if (!usable)
        bad <- c(bad, sandbox = sandbox)
}
if (length(bad))
    stop("Unwritable renv state/library: ", paste(names(bad), bad, sep = "=", collapse = ", "),
         ". Mount writable storage at /renv/runtime or set the corresponding RENV_PATHS_* variables.",
         call. = FALSE)

if (length(cache) && !can_write(cache[[1L]]))
    warning("The first renv cache is not writable: ", cache[[1L]],
            ". Existing cache entries may still be used; configure a writable first cache for new entries.",
            call. = FALSE)

if (restore)
    cat(normalizePath(lockfile, mustWork = TRUE))
