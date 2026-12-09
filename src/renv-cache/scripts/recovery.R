renv_cache_pak_solver_report <- function(error) {
    parent <- error$parent
    if (inherits(error, "callr_status_error") && inherits(parent, "error") &&
        is.null(conditionCall(parent)) && is.character(parent$message) &&
        length(parent$message) == 1L &&
        startsWith(parent$message, "Could not solve package dependencies:"))
        parent$message
}

renv_cache_package_error <- function(error, pak, packages) {
    if (pak) {
        # pak 0.9+ has typed build failures, but still wraps solver diagnostics as plain conditions.
        return(inherits(error, "callr_status_error") &&
               (inherits(error$parent, "package_build_error") || !is.null(renv_cache_pak_solver_report(error))))
    }
    # Pinned renv reports failed packages with an untyped condition. Accept only its exact list format.
    message <- conditionMessage(error)
    if (!startsWith(message, 'failed to install "'))
        return(FALSE)
    failed <- strsplit(sub('^failed to install "', "", sub('"$', "", message)), '", "', fixed = TRUE)[[1L]]
    length(failed) > 0L && all(failed %in% packages) &&
        identical(message, paste0("failed to install ", paste(dQuote(failed), collapse = ", ")))
}

renv_cache_version_matches <- function(actual, operator, required) {
    diff <- utils::compareVersion(actual, required)
    switch(operator, ">=" = diff >= 0L, "<=" = diff <= 0L, "==" = diff == 0L,
           "!=" = diff != 0L, ">" = diff > 0L, "<" = diff < 0L)
}

renv_cache_pak_conflicts <- function(records, requirements, repository) {
    metadata <- tryCatch(pak::meta_list(names(records)), error = function(e) {
        message("[INFO] No pak metadata hint available; using bounded bisection.")
        NULL
    })
    if (!all(c("package", "version", "mirror", "status", "deps") %in% names(metadata)))
        return(character())
    Filter(function(pkg) {
        rows <- which(metadata$package == pkg & metadata$version == records[[pkg]]$Version &
                      sub("/+$", "", metadata$mirror) == repository & metadata$status == "OK")
        if (length(rows) != 1L)
            return(FALSE)
        deps <- metadata$deps[[rows]]
        if (!all(c("type", "package", "op", "version") %in% names(deps)))
            return(FALSE)
        edges <- which(tolower(deps$type) %in% c("imports", "depends", "linkingto") &
                       deps$package %in% intersect(requirements[[pkg]], names(records)) &
                       deps$op %in% c("==", ">=", "<=", ">", "<", "!=") &
                       grepl("^[0-9]+([.-][0-9]+)*$", deps$version))
        any(vapply(edges, function(i)
            !renv_cache_version_matches(records[[deps$package[i]]]$Version, deps$op[i], deps$version[i]), FALSE))
    }, names(records))
}

renv_cache_publish <- function(source, destination, move) {
    added <- character()
    committed <- FALSE
    on.exit({
        if (!committed && length(added) && unlink(rev(added), recursive = TRUE) != 0L)
            stop("Recovery publication failed and rollback could not remove all newly added packages.",
                 call. = FALSE)
    })
    for (i in seq_along(source)) {
        if (!move(source[[i]], destination[[i]]))
            stop("Could not publish staged package: ", basename(destination[[i]]), call. = FALSE)
        added <- c(added, destination[[i]])
    }
    committed <- TRUE
}

renv_cache_prewarm <- function(lockfile = renv::paths$lockfile(), split_depth = 3L) {
    renv_cache_recover(lockfile, prewarm = TRUE, split_depth = split_depth)
}

renv_cache_recover <- function(lockfile = renv::paths$lockfile(), prewarm = FALSE, split_depth = 3L) {
    if (length(split_depth) != 1L || !is.numeric(split_depth) || !split_depth %in% 0:3)
        stop("The pak recovery split depth must be an integer from 0 to 3.", call. = FALSE)
    lock <- renv::lockfile_read(lockfile)
    repositories <- unlist(lock$R$Repositories)
    if (length(repositories) != 1L || is.null(names(repositories)) || !nzchar(names(repositories)) ||
        !grepl("^(https?://|file:///)", repositories) || grepl("://[^/]*@|[?#]", repositories))
        stop("Pak recovery requires one named repository in the lockfile.", call. = FALSE)
    if (!is.null(lock$Bioconductor) || !is.null(lock$Python))
        stop("Pak recovery does not support Bioconductor or Python lockfile sections.", call. = FALSE)
    normalize_repo <- function(url) sub("/+$", "", url)
    repository <- normalize_repo(unname(repositories))

    tools <- c("renv", "pak")
    records <- lock$Packages[setdiff(names(lock$Packages), tools)]
    packages <- names(records)
    requirements <- lapply(records, function(record) as.character(unlist(record$Requirements)))
    base_packages <- rownames(utils::installed.packages(lib.loc = .Library, priority = c("base", "recommended")))
    for (pkg in packages) {
        record <- records[[pkg]]
        refs <- unlist(record[intersect(c("RemoteRef", "RemotePkgRef"), names(record))], use.names = FALSE)
        if (!grepl("^[A-Za-z][A-Za-z0-9.]*$", pkg) || !identical(record$Package, pkg) ||
            length(record$Version) != 1L || !grepl("^[0-9]+([.-][0-9]+)+$", record$Version) ||
            !identical(record$Source, "Repository") ||
            !isTRUE(record$Repository %in% c(names(repositories), repositories)) ||
            any(grepl("^Remote", setdiff(names(record), c("RemoteType", "RemoteRef", "RemotePkgRef",
                "RemoteRepos", "RemoteReposName", "RemotePkgPlatform", "RemoteSha")))) ||
            (!is.null(record$RemoteType) && !record$RemoteType %in% c("standard", "cran")) ||
            any(!refs %in% c(pkg, paste0(pkg, "@", record$Version))) ||
            (!is.null(record$RemoteRepos) && normalize_repo(record$RemoteRepos) != repository) ||
            (!is.null(record$RemoteSha) && !identical(record$RemoteSha, record$Version)) ||
            any(!requirements[[pkg]] %in% c(packages, base_packages, "R"))) {
            stop("Pak recovery requires repository records and their locked dependencies: ", pkg,
                 call. = FALSE)
        }
    }
    if (length(packages) == 0L)
        return(invisible(setNames(character(), character())))
    # Use a URL, not a label, so strict native lookup cannot select another repository.
    records <- lapply(records, function(record) {
        record$Repository <- repository
        record[grepl("^Remote", names(record))] <- NULL
        record
    })
    lock$Packages <- records

    if (prewarm && !(renv::config$cache.enabled() && renv::settings$use.cache()))
        stop("Image prewarming requires the renv installed-package cache.", call. = FALSE)
    library <- normalizePath(.libPaths()[[1L]], mustWork = TRUE)
    if (!prewarm && file.access(library, 2L) != 0L)
        stop("Pak recovery requires a writable project library: ", library, call. = FALSE)
    guard <- if (prewarm) tempfile("renv-cache-prewarm-") else file.path(library, ".renv-cache-recovery")
    if (!dir.create(guard, mode = "0700", showWarnings = FALSE))
        stop("Cannot lock the project library for pak recovery: ", guard, call. = FALSE)
    on.exit(unlink(guard, recursive = TRUE), add = TRUE)
    # renv snapshots every supplied library. Expose the provisioning tools, not unrelated host packages.
    bootstrap <- file.path(guard, "tools")
    if (!dir.create(bootstrap) || !all(file.symlink(find.package(tools), file.path(bootstrap, tools))))
        stop("Cannot isolate the pak recovery tools.", call. = FALSE)

    options_old <- options(repos = repositories, renv.config.pak.enabled = TRUE, renv.config.ppm.enabled = FALSE,
                           useFancyQuotes = FALSE, renv.cache.linkable = TRUE)
    variables <- c("RENV_CONFIG_PAK_ENABLED", "RENV_CONFIG_PPM_ENABLED",
                   "PKG_USE_BIOCONDUCTOR", "PKG_CRAN_MIRROR")
    environment_old <- Sys.getenv(variables, unset = NA)
    on.exit({
        options(options_old)
        Sys.unsetenv(names(environment_old)[is.na(environment_old)])
        do.call(Sys.setenv, as.list(environment_old[!is.na(environment_old)]))
    }, add = TRUE)
    Sys.setenv(RENV_CONFIG_PPM_ENABLED = "FALSE", PKG_USE_BIOCONDUCTOR = "false",
               PKG_CRAN_MIRROR = unname(repositories))

    observed <- setNames(rep("missing", length(packages)), packages)
    attempted <- list()
    incompatible <- NULL
    closure <- function(roots) {
        repeat {
            deps <- intersect(unique(unlist(requirements[roots])), packages)
            next_roots <- union(roots, deps)
            if (identical(next_roots, roots))
                return(roots)
            roots <- next_roots
        }
    }
    rscript <- file.path(R.home("bin"), "Rscript")
    checker <- file.path(guard, "check.R")
    writeLines(c("args <- commandArgs(TRUE)", ".libPaths(args[[1L]], include.site = FALSE)",
                 "loadNamespace(args[[2L]], lib.loc = args[[1L]])"), checker)
    absent <- function(path) {
        link <- Sys.readlink(path)
        !file.exists(path) & (is.na(link) | link == "")
    }
    cache_target <- function(path) {
        link <- Sys.readlink(path)
        if (is.na(link) || !nzchar(link))
            return(NULL)
        target <- normalizePath(path, mustWork = TRUE)
        caches <- renv::paths$cache()
        caches <- normalizePath(caches[dir.exists(caches)], mustWork = TRUE)
        if (length(caches) && any(startsWith(target, paste0(caches, "/"))))
            target
        else
            NULL
    }
    dependency_status <- function(fields, lib, allowed) {
        entries <- trimws(unlist(strsplit(na.omit(fields), ",", fixed = TRUE)))
        if (!length(entries))
            return(TRUE)
        deps <- strcapture(
            "^([[:alnum:].]+)([[:space:]]*\\((>=|<=|==|!=|>|<)[[:space:]]*([0-9.\\-]+)\\))?$",
            entries, list(package = "", condition = "", operator = "", version = ""))
        if (anyNA(deps$package) || any(!deps$package %in% allowed))
            return(FALSE)
        all(vapply(seq_len(nrow(deps)), function(i) {
            pkg <- deps$package[[i]]
            actual <- if (pkg == "R") as.character(getRversion()) else
                tryCatch(as.character(utils::packageVersion(pkg, lib.loc = c(lib, .Library))),
                         error = function(e) NA_character_)
            if (is.na(actual))
                return(FALSE)
            op <- deps$operator[[i]]
            if (!nzchar(op))
                return(TRUE)
            renv_cache_version_matches(actual, op, deps$version[[i]])
        }, FALSE))
    }
    state <- function(roots, lib = library) {
        vapply(roots, function(pkg) {
            path <- file.path(lib, pkg, "DESCRIPTION")
            if (!file.exists(path))
                return(if (absent(dirname(path))) "missing" else "unusable")
            record <- tryCatch(read.dcf(path)[1L, ], error = function(e) NULL)
            if (is.null(record))
                return("unusable")
            field <- function(key) unname(record[key])
            if (!identical(field("Package"), pkg))
                return("unverified")
            if (!identical(field("Version"), records[[pkg]]$Version))
                return(paste0("different@", field("Version")))
            source <- field("RemoteRepos")
            if (is.na(source))
                source <- field("Repository")
            if (!identical(normalize_repo(source), repository) ||
                (!is.na(field("RemoteType")) && !field("RemoteType") %in% c("standard", "cran")) ||
                (!is.na(field("RemoteSha")) && !identical(field("RemoteSha"), records[[pkg]]$Version))) {
                return("unverified")
            }
            if (!dependency_status(unname(record[c("Depends", "Imports", "LinkingTo")]), lib,
                                   c(closure(pkg), base_packages, "R")))
                return("dependency-mismatch")
            result <- suppressWarnings(system2(rscript, c("--vanilla", shQuote(checker),
                                                           shQuote(lib), shQuote(pkg)),
                                               stdout = TRUE, stderr = TRUE))
            if (is.null(attr(result, "status"))) "exact" else "unusable"
        }, "", USE.NAMES = TRUE)
    }
    attempt <- function(roots, pak) {
        roots <- closure(roots)
        key <- paste(pak, paste(sort(roots), collapse = ","))
        if (key %in% names(attempted))
            return(attempted[[key]])
        stage <- tempfile("library-", tmpdir = guard)
        if (!dir.create(stage, mode = "0700"))
            stop("Cannot create a staging library for pak recovery.", call. = FALSE)
        on.exit(unlink(stage, recursive = TRUE), add = TRUE)
        if (!prewarm) {
            existing <- file.path(library, roots)
            existing <- existing[file.exists(file.path(existing, "DESCRIPTION"))]
            existing <- Filter(function(path) is.null(cache_target(path)), existing)
            if (length(existing)) {
                message("[INFO] Copying ", length(existing), " non-cache package(s) into staging.")
                if (!all(file.copy(existing, stage, recursive = TRUE)))
                    stop("Cannot copy existing packages into the staging library.", call. = FALSE)
            }
        }

        options(renv.config.pak.enabled = pak)
        Sys.setenv(RENV_CONFIG_PAK_ENABLED = if (pak) "TRUE" else "FALSE")
        backend <- if (pak) "pak" else "native renv"
        message("[INFO] Recovery ", backend, ": ", paste(roots, collapse = ", "))
        conflicts <- tryCatch({
            renv::restore(lockfile = lock, repos = repositories, library = c(stage, bootstrap),
                          packages = roots, strict = TRUE, retry = FALSE, transactional = FALSE, prompt = FALSE)
            character()
        }, error = function(e) {
            if (!renv_cache_package_error(e, pak, roots))
                stop(e)
            message("[WARN] Package restore attempt failed: ", conditionMessage(e))
            if (!pak || !split_depth || is.null(renv_cache_pak_solver_report(e)))
                return(character())
            if (is.null(incompatible))
                incompatible <<- renv_cache_pak_conflicts(records, requirements, repository)
            intersect(roots, incompatible)
        })
        attempted[[key]] <<- conflicts
        staged <- state(roots, stage)
        if (prewarm) {
            exact <- names(staged)[staged == "exact"]
            cached <- Filter(function(pkg) !is.null(cache_target(file.path(stage, pkg))), exact)
            if (length(setdiff(exact, cached)))
                stop("Prewarming did not link verified packages to the configured cache: ",
                     paste(setdiff(exact, cached), collapse = ", "), call. = FALSE)
            verified <- Filter(function(pkg) all(closure(pkg) %in% cached), cached)
            new <- verified[observed[verified] != "exact"]
            if (length(new))
                message("[INFO] Verified in cache after ", backend, ": ", paste(new, collapse = ", "))
            observed[verified] <<- "exact"
            return(conflicts)
        }
        live <- state(roots)
        candidates <- Filter(function(pkg) {
            deps <- closure(pkg)
            all(staged[deps] == "exact") && all(live[deps] %in% c("exact", "missing"))
        }, names(staged)[staged == "exact" & live == "missing"])
        ordered <- character()
        ready <- names(live)[live == "exact"]
        while (length(candidates)) {
            next_packages <- Filter(function(pkg) all(intersect(requirements[[pkg]], packages) %in% ready),
                                    candidates)
            if (!length(next_packages))
                stop("Cannot order staged package dependencies for publication.", call. = FALSE)
            ordered <- c(ordered, next_packages)
            ready <- union(ready, next_packages)
            candidates <- setdiff(candidates, next_packages)
        }
        if (length(ordered)) {
            renv_cache_publish(file.path(stage, ordered), file.path(library, ordered), function(from, to) {
                if (!absent(to))
                    return(FALSE)
                link <- Sys.readlink(from)
                if (is.na(link) || !nzchar(link))
                    return(file.rename(from, to))
                target <- cache_target(from)
                !is.null(target) && file.symlink(target, to)
            })
            message("[INFO] Published after ", backend, ": ", paste(ordered, collapse = ", "))
        }
        conflicts
    }
    missing <- function(roots) {
        if (!length(roots)) return(character())
        if (prewarm) return(roots[observed[roots] != "exact"])
        roots[absent(file.path(library, roots))]
    }

    split_pak <- function(roots, remaining, conflicts) {
        if (remaining == 0L)
            return(invisible())
        roots <- missing(roots)
        if (length(roots) < 2L)
            return(invisible())
        blocked <- if (length(conflicts))
            Filter(function(pkg) any(closure(pkg) %in% conflicts), roots) else character()
        if (length(blocked)) {
            message("[INFO] Pak metadata contradicts locked dependencies for: ", paste(conflicts, collapse = ", "))
            batches <- list(setdiff(roots, blocked))
        } else {
            half <- seq_len(length(roots) %/% 2L)
            batches <- list(roots[half], roots[-half])
        }
        for (batch in batches) {
            pending <- missing(batch)
            if (length(pending)) {
                hints <- attempt(pending, TRUE)
                split_pak(pending, remaining - 1L, hints)
            }
        }
    }
    pending <- missing(packages)
    if (length(pending)) {
        conflicts <- attempt(pending, TRUE)
        split_pak(pending, split_depth, conflicts)
    }
    for (pkg in missing(packages))
        if (length(missing(pkg)))
            attempt(pkg, FALSE)
    result <- if (prewarm) observed else state(packages)
    unresolved <- result[result != "exact"]
    if (length(unresolved)) {
        detail <- vapply(names(unresolved), function(pkg) {
            blockers <- intersect(setdiff(closure(pkg), pkg), names(unresolved))
            paste0(pkg, "=", result[[pkg]], if (length(blockers))
                paste0(" (blocked by ", paste(blockers, collapse = ", "), ")"))
        }, "")
        message("[WARN] Partial restore; unresolved: ", paste(detail, collapse = "; "))
    } else {
        message("[INFO] All recovery requests are ", if (prewarm) "cached and loadable." else "installed and loadable.")
    }
    invisible(result)
}
