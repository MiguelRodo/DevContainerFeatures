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

renv_cache_load_dev <- function() {
    tools_library <- "/usr/local/share/renv-cache/provisioning"
    loadNamespace("renv", lib.loc = tools_library)
    if (as.character(getNamespaceVersion("renv")) != "1.3.1.9000" ||
        !renv_cache_pak_cache_supported())
        stop("The pinned development renv is not available; rebuild with devProvisioningRenv enabled.")
    options(renv.config.user.profile = FALSE)
    renv::load(project = getwd(), quiet = TRUE)
    .libPaths(append(.libPaths(), tools_library, after = 1L))
    message("[INFO] Isolated provisioning renv ", getNamespaceVersion("renv"),
            " (f7cc5022e8d17558d9f4fa4840365e8339a11964)")
}

renv_cache_select_backend <- function(use_pak) {
    enabled <- FALSE
    if (isTRUE(use_pak)) {
        config <- tryCatch(renv::config$pak.enabled, error = function(e) NULL)
        renv_version <- tryCatch(as.character(getNamespaceVersion("renv")), error = function(e) NA_character_)
        pak_version <- if (requireNamespace("pak", quietly = TRUE))
            as.character(getNamespaceVersion("pak")) else NA_character_
        reason <- renv_cache_pak_reason(config, renv_version, pak_version,
                                        renv_cache_pak_cache_supported())
        if (!is.null(reason)) {
            message("[WARN] pak requested, but ", reason, " (renv ", renv_version, "); using native renv.")
        } else {
            enabled <- TRUE
            message("[INFO] pak requested with renv ", renv_version, " and pak ", pak_version, "; actual invocation depends on the operation and cache hits.")
        }
    }
    options(renv.config.pak.enabled = enabled)
    Sys.setenv(RENV_CONFIG_PAK_ENABLED = if (enabled) "TRUE" else "FALSE")
    invisible(enabled)
}
