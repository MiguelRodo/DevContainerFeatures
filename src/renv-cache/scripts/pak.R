renv_cache_install_renvvv <- function(keep_existing = FALSE) {
    installed <- find.package("renvvv", quiet = TRUE)
    if (length(installed) && (keep_existing || utils::packageVersion("renvvv") == "0.7.0") &&
        requireNamespace("renvvv", quietly = TRUE))
        return(invisible())
    if (!requireNamespace("cli", quietly = TRUE))
        utils::install.packages("cli", repos = "https://cloud.r-project.org")
    utils::install.packages("https://github.com/MiguelRodo/renvvv/releases/download/v0.7.0/renvvv_0.7.0.tar.gz",
                            repos = NULL, type = "source")
    if (!requireNamespace("renvvv", quietly = TRUE) || getNamespaceVersion("renvvv") != "0.7.0")
        stop("Unable to load the released renvvv 0.7.0 provisioner.")
}

renv_cache_pak_reason <- function(config, renv_version, pak_version, cache_support) {
    if (!is.function(config))
        return("renv has no pak configuration API")
    if (is.na(renv_version) || numeric_version(renv_version) < numeric_version("1.0.3"))
        return("renv is older than the conservative 1.0.3 minimum")
    if (!cache_support)
        return("this renv version lacks pak cache population and cache-first restore")
    if (is.na(pak_version))
        return("pak is unavailable in the active library")
    if (numeric_version(pak_version) < numeric_version("0.9.0"))
        return(paste0("pak ", pak_version, " is older than the conservative 0.9.0 minimum"))
    NULL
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
    loadNamespace("renvvv")
    loadNamespace("cli")
    if (use_pak && dir.exists(file.path(tools_library, "pak")))
        loadNamespace("pak", lib.loc = tools_library)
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

renv_cache_select_backend <- function(use_pak) {
    enabled <- FALSE
    if (isTRUE(use_pak)) {
        config <- tryCatch(renv::config$pak.enabled, error = function(e) NULL)
        renv_version <- tryCatch(as.character(getNamespaceVersion("renv")), error = function(e) NA_character_)
        engine_library <- dirname(getNamespaceInfo(asNamespace("renv"), "path"))
        isolated <- identical(engine_library, "/usr/local/share/renv-cache/provisioning")
        available <- requireNamespace("pak", quietly = TRUE, lib.loc = if (isolated) engine_library)
        if (isolated && available)
            available <- identical(normalizePath(getNamespaceInfo(asNamespace("pak"), "path")),
                                   normalizePath(file.path(engine_library, "pak"), mustWork = FALSE))
        pak_version <- if (available) as.character(getNamespaceVersion("pak")) else NA_character_
        reason <- renv_cache_pak_reason(config, renv_version, pak_version,
                                        renv_cache_pak_cache_supported())
        if (!is.null(reason)) {
            message("[WARN] pak requested, but ", reason, " (renv ", renv_version, "); using native renv.")
        } else {
            enabled <- TRUE
            if (is.na(Sys.getenv("PKG_CACHE_DIR", unset = NA)) && nzchar(Sys.getenv("RENV_PATHS_ROOT")))
                Sys.setenv(PKG_CACHE_DIR = renv::paths$root("pak"))
            message("[INFO] pak requested with renv ", renv_version, " and pak ", pak_version, "; actual invocation depends on the operation and cache hits.")
        }
    }
    options(renv.config.pak.enabled = enabled)
    Sys.setenv(RENV_CONFIG_PAK_ENABLED = if (enabled) "TRUE" else "FALSE")
    invisible(enabled)
}
