renv_cache_exclude_packages <- function(lock_data, skip_list) {
  if (is.null(lock_data$Packages)) {
    return(list(lockfile = lock_data, skipped = skip_list, write_lockfile = FALSE))
  }

  changed <- TRUE
  while (changed) {
    changed <- FALSE
    for (pkg_name in names(lock_data$Packages)) {
      reqs <- lock_data$Packages[[pkg_name]]$Requirements
      if (!is.null(reqs) && any(reqs %in% skip_list) && !(pkg_name %in% skip_list)) {
        skip_list <- c(skip_list, pkg_name)
        changed <- TRUE
      }
    }
  }

  for (pkg in skip_list) {
    lock_data$Packages[[pkg]] <- NULL
  }

  list(lockfile = lock_data, skipped = skip_list, write_lockfile = TRUE)
}

renv_cache_force_cached_versions <- function(lock_data, cache_path) {
  if (is.null(lock_data$Packages)) {
    return(list(lockfile = lock_data, changed = FALSE))
  }

  cache_paths <- cache_path[nzchar(cache_path) & dir.exists(cache_path)]
  if (length(cache_paths) == 0L) {
    return(list(lockfile = lock_data, changed = FALSE))
  }

  changed <- FALSE

  for (pkg in setdiff(names(lock_data$Packages), "renv")) {
    pkg_info <- lock_data$Packages[[pkg]]

    # Only apply to standard CRAN/Bioc packages (ignore GitHub/Git/Local).
    is_standard <- is.null(pkg_info$Source) || pkg_info$Source %in% c("Repository", "CRAN", "Bioconductor")
    if (!is_standard) {
      next
    }

    req_ver <- pkg_info$Version
    best_ver <- NULL
    best_hash <- NULL
    exact_found <- FALSE

    for (cp in cache_paths) {
      pkg_dir <- file.path(cp, pkg)
      if (!dir.exists(pkg_dir)) next

      versions <- list.files(pkg_dir)
      if (length(versions) == 0L) next

      if (!is.null(req_ver) && req_ver %in% versions) {
        exact_found <- TRUE
        break
      }

      valid_vers <- versions[grepl("^[0-9]+(\\.[0-9]+)*$", versions)]
      if (length(valid_vers) == 0L) next

      parsed_vers <- tryCatch(base::package_version(valid_vers), error = function(e) NULL)
      if (is.null(parsed_vers)) next

      cand_ver <- max(parsed_vers)
      cand_ver_str <- as.character(cand_ver)
      hashes <- list.files(file.path(pkg_dir, cand_ver_str))
      if (length(hashes) == 0L) next

      if (is.null(best_ver) || cand_ver > best_ver) {
        best_ver <- cand_ver
        best_hash <- hashes[1L]
      }
    }

    if (exact_found || is.null(best_ver)) {
      next
    }

    latest_ver <- as.character(best_ver)
    message("  - Exact v", req_ver, " missing. Retargeting ", pkg, " to cached v", latest_ver)
    lock_data$Packages[[pkg]]$Version <- latest_ver
    lock_data$Packages[[pkg]]$Hash <- best_hash
    changed <- TRUE
  }

  list(lockfile = lock_data, changed = changed)
}
