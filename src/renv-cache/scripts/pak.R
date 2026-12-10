# The renvvv provisioner baked into the image (released archive). `minimum` is the
# oldest renvvv with every API the feature calls; older installs are upgraded (or
# the run fails), never used.
renv_cache_renvvv <- c(version = "0.8.0", minimum = "0.8.0",
                       url = "https://github.com/MiguelRodo/renvvv/releases/download/v0.8.0/renvvv_0.8.0.tar.gz")

# Version of the renvvv that would load first, or NULL.
renv_cache_renvvv_version <- function() {
    if (isNamespaceLoaded("renvvv"))
        return(package_version(getNamespaceVersion("renvvv")))
    path <- find.package("renvvv", quiet = TRUE)
    if (length(path)) package_version(read.dcf(file.path(path[[1L]], "DESCRIPTION"), "Version")[[1L]])
}

# Load renvvv, failing clearly if it is missing or older than the feature needs.
renv_cache_require_renvvv <- function() {
    minimum <- renv_cache_renvvv[["minimum"]]
    version <- renv_cache_renvvv_version()
    if (is.null(version))
        stop("renvvv is not installed; rerun renv-cache-restore or rebuild the image with the renv-cache feature.", call. = FALSE)
    if (version < minimum)
        stop(sprintf("renvvv %s (%s) is older than %s, which renv-cache requires; rerun renv-cache-restore or rebuild the image to upgrade it.",
                     version, find.package("renvvv"), minimum), call. = FALSE)
    loadNamespace("renvvv")
    invisible(version)
}

renv_cache_install_renvvv <- function(keep_existing = FALSE) {
    pin <- renv_cache_renvvv
    version <- renv_cache_renvvv_version()
    if (!is.null(version) && (if (keep_existing) version >= pin[["minimum"]] else version == pin[["version"]]))
        return(invisible(renv_cache_require_renvvv()))
    if (!is.null(version) && version < pin[["minimum"]])
        message(sprintf("[INFO] Upgrading renvvv %s (older than %s) to %s.", version, pin[["minimum"]], pin[["version"]]))
    if (isNamespaceLoaded("renvvv"))
        stop("renvvv ", version, " is already loaded; restart R to install renvvv ", pin[["version"]], ".", call. = FALSE)
    if (!requireNamespace("cli", quietly = TRUE))
        utils::install.packages("cli", repos = "https://cloud.r-project.org")
    utils::install.packages(pin[["url"]], repos = NULL, type = "source")
    if (!identical(renv_cache_renvvv_version(), package_version(pin[["version"]])))
        stop("Unable to install the released renvvv ", pin[["version"]], " provisioner.", call. = FALSE)
    invisible(renv_cache_require_renvvv())
}

renv_cache_pak_cache_supported <- function() {
    ns <- asNamespace("renv")
    # No released capability flag yet; check for both upstream implementations without calling them.
    all(vapply(c("renv_pak_cache_synchronize", "renv_pak_restore_cache"), exists,
               logical(1), envir = ns, mode = "function", inherits = FALSE))
}

renv_cache_set_profile <- function(project) {
    profile <- Sys.getenv("RENV_PROFILE")
    if (!nzchar(profile)) {
        path <- file.path(dirname(renv::paths$settings(project = project)), "profile")
        if (file.exists(path)) {
            value <- readLines(path, n = 1L, warn = FALSE)
            if (length(value))
                profile <- value
        }
    }
    if (!profile %in% c("", "default"))
        Sys.setenv(RENV_PROFILE = profile)
}

# renv can refresh activate.R as part of a successful restore. Give that
# operation private metadata while keeping the project's lockfile and settings.
renv_cache_preserve_activation <- function() {
    project <- getwd()
    metadata <- path.expand(Sys.getenv("RENV_PATHS_RENV", unset = "renv"))
    if (!startsWith(metadata, "/")) metadata <- file.path(project, metadata)
    if (!file.exists(file.path(metadata, "activate.R"))) return(invisible())

    lockfile <- renv::paths$lockfile(project = project)
    library <- normalizePath(renv::paths$library(project = project), mustWork = TRUE)
    scratch <- tempfile("renv-cache-metadata-")
    if (!dir.create(scratch, mode = "0700"))
        stop("Cannot create private renv metadata for restore.", call. = FALSE)
    paths <- list.files(metadata, all.files = TRUE, no.. = TRUE, full.names = TRUE)
    paths <- paths[basename(paths) != "activate.R"]
    if (!all(file.symlink(paths, file.path(scratch, basename(paths)))))
        stop("Cannot make the project metadata available for restore.", call. = FALSE)
    Sys.setenv(RENV_PATHS_RENV = scratch, RENV_PATHS_LOCKFILE = lockfile)
    if (!identical(normalizePath(renv::paths$library(project = project), mustWork = TRUE), library))
        stop("Private renv metadata changed the project library.", call. = FALSE)
}

renv_cache_load_dev <- function(isolate = FALSE, recover = FALSE, use_pak = FALSE) {
    tools_library <- "/usr/local/share/renv-cache/provisioning"
    revision <- "f7cc5022e8d17558d9f4fa4840365e8339a11964"
    stamp <- file.path(tools_library, "renv", "REVISION")
    if (!file.exists(stamp) || !identical(readLines(stamp), revision))
        stop("The pinned development renv is not available; rebuild with devProvisioningRenv enabled.")
    loadNamespace("renv", lib.loc = tools_library)
    if (!identical(normalizePath(getNamespaceInfo("renv", "path")),
                   normalizePath(file.path(tools_library, "renv"))) ||
        !renv_cache_pak_cache_supported())
        stop("The loaded renv does not match the pinned provisioning installation.")
    renv_cache_require_renvvv()
    loadNamespace("cli")
    if (use_pak && dir.exists(file.path(tools_library, "pak"))) {
        renv_cache_pak_dir()
        loadNamespace("pak", lib.loc = tools_library)
    }
    options(renv.config.user.profile = FALSE)
    if (isolate) {
        project <- getwd()
        renv_cache_set_profile(project)
        if (!grepl("^[A-Za-z0-9_-]*$", Sys.getenv("RENV_PROFILE")))
            stop("Unsupported renv profile name for isolated provisioning.")
        lock <- renv::lockfile_read(renv::paths$lockfile(project = project))
        if (recover && !is.null(lock$Python))
            stop("Pak recovery does not support Python lockfile sections.", call. = FALSE)
        pin <- lock$Packages$renv$Version
        if (getRversion() >= "4.4.0" && length(pin) && numeric_version(pin) < "1.1.0" &&
            all(is.na(Sys.getenv(c("RENV_PATHS_PREFIX", "RENV_PATHS_PREFIX_AUTO"), unset = NA)))) {
            stop("Set RENV_PATHS_PREFIX or RENV_PATHS_PREFIX_AUTO to match the library layout of the project pin (renv ", pin, ").")
        }
        library <- renv::paths$library(project = project)
        settings <- renv::paths$settings(project = project)
        sandbox <- tempfile("renv-provisioning-")
        stopifnot(dir.create(sandbox, mode = "0700"))
        # Keep upstream activation writes in the scratch project, not the analysis project.
        lock$Python <- NULL
        Sys.setenv(RENV_PATHS_LIBRARY = file.path(sandbox, "library"),
                   RENV_PATHS_RENV = "renv", RENV_PATHS_LOCKFILE = file.path(sandbox, "renv.lock"))
        link <- renv::paths$library(project = sandbox)
        dir.create(library, recursive = TRUE, showWarnings = FALSE)
        stopifnot(dir.create(dirname(link), recursive = TRUE), file.symlink(library, link))
        # R normalizes .libPaths() through the link; keep renv's normal Linux cache linking.
        options(renv.cache.linkable = TRUE)
        renv::lockfile_write(lock, Sys.getenv("RENV_PATHS_LOCKFILE"))
        if (file.exists(settings)) {
            destination <- renv::paths$settings(project = sandbox)
            dir.create(dirname(destination), recursive = TRUE, showWarnings = FALSE)
            stopifnot(file.copy(settings, destination))
        }
        setwd(sandbox)
    }
    renv::load(project = getwd(), quiet = TRUE)
    .libPaths(append(.libPaths(), tools_library, after = 1L))
    message("[INFO] Isolated provisioning renv ", getNamespaceVersion("renv"), " (", revision, ")")
}

# Keep package downloads and pak's persistent cache with the runtime state.
renv_cache_pak_dir <- function() {
    if (!nzchar(Sys.getenv("RENV_PATHS_ROOT"))) return(invisible())
    cache <- Sys.getenv("PKG_CACHE_DIR", unset = NA)
    if (is.na(cache)) {
        cache <- renv::paths$root("pak")
        Sys.setenv(PKG_CACHE_DIR = cache)
    }
    if (all(is.na(Sys.getenv(c("R_PKG_CACHE_DIR", "R_USER_CACHE_DIR", "XDG_CACHE_HOME"), unset = NA))))
        Sys.setenv(R_PKG_CACHE_DIR = cache)
}

# Report a renvvv details result in the feature's CLI format; TRUE only when complete.
# `substitutions`: requested cache substitutions (--force-cache-version) count as success.
renv_cache_summary <- function(result, hint = FALSE, substitutions = FALSE) {
    if (!is.list(result))
        stop("renvvv returned no provisioning details.", call. = FALSE)
    rows <- result$packages
    rows <- Filter(function(row) !identical(row$outcome, "skipped"), rows)
    # Updates and init installs: renvvv's successful outcomes (see its provisioning results) are resolved.
    by_outcome <- !result$operation %in% c("restore", "prewarm")
    states <- vapply(rows, function(row) {
        if (by_outcome)
            return(if (row$outcome %in% c("installed", "updated", "already_satisfied", "already_current",
                                          "update_unavailable", "cache_hit_exact", "cache_hit_alternative", "cache_hit_unverified")) "exact"
                   else paste0(row$outcome, if (length(row$reason)) paste0(" (", row$reason, ")")))
        if (!is.null(row$recovery$state)) return(row$recovery$state)
        if (!is.null(row$state)) return(row$state)
        # Standard (non-staged) restore rows: renvvv requires compatible dependencies in the
        # final library as well as the version, so an exact but unusable package is unresolved.
        dependencies <- row$usability$dependencies
        if (!is.null(row$after) && length(dependencies) && !identical(dependencies, "compatible"))
            return(paste0("dependencies-", dependencies))
        if (identical(row$usability$loadability, "unloadable")) return("unloadable")
        if (identical(row$lockfile_match, "match")) return("exact")
        if (row$outcome %in% c("cache_hit_alternative", "cache_hit_unverified") && length(row$after$version))
            return(paste0("cached@", row$after$version))
        paste0(row$outcome, "/", row$lockfile_match)
    }, "")
    names(states) <- vapply(rows, function(row) row$package, "")
    selected <- result$selected_backend
    reason <- result$backend_reason
    message("[INFO] renvvv ", getNamespaceVersion("renvvv"), " ", result$operation, ": ", result$status,
            "; backend ", if (length(selected)) selected else "inherited",
            if (length(reason)) paste0(" (", reason, ")"),
            "; renv ", result$versions$renv,
            if (length(result$versions$pak)) paste0(" and pak ", result$versions$pak), ";")
    recovery <- result$recovery
    counts <- function(x) paste(names(x), unlist(x), sep = "=", collapse = ", ")
    if (length(recovery$cache))
        message("[INFO] Cache entries (same origin, not verified builds): ", recovery$cache$identities, "/",
                recovery$cache$total, " identities; ", recovery$cache$locked, " at locked versions.")
    if (length(recovery$publication))
        message("[INFO] Target library: ", counts(recovery$publication), "; namespaces: ", counts(recovery$loadability))
    unresolved <- states[states != "exact"]
    complete <- identical(result$status, "complete") ||
        (substitutions && identical(result$status, "partial") && length(unresolved) &&
         all(startsWith(unresolved, "cached@")))
    if (length(unresolved) || !complete) {
        message("[WARN] ", if (identical(result$operation, "prewarm")) "Cache deviations: "
                else if (complete) "Cached substitutions (lockfile unchanged): "
                else paste0("Partial ", result$operation, "; unresolved: "),
                paste(names(unresolved), unresolved, sep = "=", collapse = "; "))
        if (hint && !complete)
            message("[INFO] For best-effort installation, use an image built with devProvisioningRenv=true ",
                    "and compatible pak, then run renv-cache-restore --restore --relaxed.")
    }
    complete
}

