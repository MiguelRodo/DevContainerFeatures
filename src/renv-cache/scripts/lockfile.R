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
