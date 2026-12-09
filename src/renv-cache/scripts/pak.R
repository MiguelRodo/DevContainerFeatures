renv_cache_pak_reason <- function(config, renv_version, pak_version) {
    if (!is.function(config))
        return("renv has no pak configuration API")
    if (is.na(renv_version) || numeric_version(renv_version) < numeric_version("1.0.3"))
        return("renv is older than the conservative 1.0.3 minimum")
    if (is.na(pak_version))
        return("pak is unavailable in the active library")
    if (numeric_version(pak_version) < numeric_version("0.9.0"))
        return(paste0("pak ", pak_version, " is older than the conservative 0.9.0 minimum"))
    NULL
}

renv_cache_select_backend <- function(use_pak) {
    enabled <- FALSE
    if (isTRUE(use_pak)) {
        renv_version <- tryCatch(as.character(utils::packageVersion("renv")), error = function(e) NA_character_)
        pak_version <- tryCatch(as.character(utils::packageVersion("pak")), error = function(e) NA_character_)
        config <- tryCatch(renv::config$pak.enabled, error = function(e) NULL)
        if (!is.na(pak_version) && !requireNamespace("pak", quietly = TRUE))
            pak_version <- NA_character_
        reason <- renv_cache_pak_reason(config, renv_version, pak_version)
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
