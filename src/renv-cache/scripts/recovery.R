renv_cache_recover <- function(lockfile = renv::paths$lockfile()) {
    lock <- renv::lockfile_read(lockfile)
    repositories <- unlist(lock$R$Repositories)
    if (length(repositories) != 1L || is.null(names(repositories)) || !nzchar(names(repositories)) ||
        !grepl("^(https?://|file:///)", repositories) || grepl("://[^/]*@|[?#]", repositories))
        stop("Pak recovery requires one named repository in the lockfile.", call. = FALSE)
    if (!is.null(lock$Bioconductor) || !is.null(lock$Python))
        stop("Pak recovery does not support Bioconductor or Python lockfile sections.", call. = FALSE)

    tools <- c("renv", "pak")
    records <- lock$Packages[setdiff(names(lock$Packages), tools)]
    packages <- names(records)
    requirements <- lapply(records, function(record) as.character(unlist(record$Requirements)))
    base_packages <- rownames(utils::installed.packages(lib.loc = .Library, priority = c("base", "recommended")))
    for (pkg in packages) {
        record <- records[[pkg]]
        if (!grepl("^[A-Za-z][A-Za-z0-9.]*$", pkg) || !identical(record$Package, pkg) ||
            length(record$Version) != 1L || !grepl("^[0-9]+([.-][0-9]+)+$", record$Version) ||
            !identical(record$Source, "Repository") ||
            !isTRUE(record$Repository %in% c(names(repositories), repositories)) ||
            any(grepl("^Remote", names(record))) ||
            any(!requirements[[pkg]] %in% c(packages, base_packages, "R"))) {
            stop("Pak recovery requires repository records and their locked dependencies: ", pkg,
                 call. = FALSE)
        }
    }
    if (length(packages) == 0L)
        return(invisible(setNames(character(), character())))
    lock$Packages <- records

    libpaths <- .libPaths()
    library <- normalizePath(libpaths[[1L]], mustWork = TRUE)
    if (file.access(library, 2L) != 0L)
        stop("Pak recovery requires a writable project library: ", library, call. = FALSE)
    guard <- file.path(library, ".renv-cache-recovery")
    if (!dir.create(guard, mode = "0700", showWarnings = FALSE))
        stop("Cannot lock the project library for pak recovery: ", guard, call. = FALSE)
    on.exit(unlink(guard, recursive = TRUE), add = TRUE)

    options_old <- options(renv.config.pak.enabled = TRUE, renv.config.ppm.enabled = FALSE)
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

    closure <- function(roots) {
        repeat {
            deps <- intersect(unique(unlist(requirements[roots])), packages)
            next_roots <- union(roots, deps)
            if (identical(next_roots, roots))
                return(roots)
            roots <- next_roots
        }
    }
    component_groups <- function(roots) {
        groups <- list()
        for (pkg in roots) {
            group <- closure(pkg)
            overlap <- vapply(groups, function(other) any(other %in% group), FALSE)
            groups <- c(groups[!overlap], list(unique(c(group, unlist(groups[overlap])))))
        }
        groups
    }
    rscript <- file.path(R.home("bin"), "Rscript")
    checker <- file.path(guard, "check.R")
    writeLines(c("args <- commandArgs(TRUE)", ".libPaths(args[[1L]], include.site = FALSE)",
                 "loadNamespace(args[[2L]], lib.loc = args[[1L]])"), checker)
    absent <- function(path) {
        link <- Sys.readlink(path)
        !file.exists(path) & (is.na(link) | link == "")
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
            if (!identical(field("Version"), records[[pkg]]$Version))
                return(paste0("different@", field("Version")))
            deps <- trimws(gsub("\\s*\\([^)]*\\)", "", unlist(strsplit(
                na.omit(unname(record[c("Depends", "Imports", "LinkingTo")])), ",", fixed = TRUE))))
            if (any(!deps %in% c(closure(pkg), base_packages, "R")) ||
                (!is.na(field("RemoteType")) && !field("RemoteType") %in% c("standard", "cran")) ||
                (!is.na(field("RemoteRepos")) && sub("/+$", "", field("RemoteRepos")) !=
                    sub("/+$", "", unname(repositories)))) {
                return("unverified")
            }
            result <- suppressWarnings(system2(rscript, c("--vanilla", shQuote(checker),
                                                           shQuote(lib), shQuote(pkg)),
                                               stdout = TRUE, stderr = TRUE))
            if (is.null(attr(result, "status"))) "exact" else "unusable"
        }, "", USE.NAMES = TRUE)
    }
    attempt <- function(roots, pak) {
        roots <- closure(roots)
        stage <- tempfile("library-", tmpdir = guard)
        if (!dir.create(stage, mode = "0700"))
            stop("Cannot create a staging library for pak recovery.", call. = FALSE)
        on.exit(unlink(stage, recursive = TRUE), add = TRUE)
        existing <- list.files(library, full.names = TRUE)
        existing <- existing[file.exists(file.path(existing, "DESCRIPTION"))]
        if (!all(file.copy(existing, stage, recursive = TRUE)))
            stop("Cannot copy existing packages into the staging library.", call. = FALSE)

        options(renv.config.pak.enabled = pak)
        Sys.setenv(RENV_CONFIG_PAK_ENABLED = if (pak) "TRUE" else "FALSE")
        message("[INFO] Recovery ", if (pak) "pak" else "native renv", ": ", paste(roots, collapse = ", "))
        tryCatch(
            renv::restore(lockfile = lock, repos = repositories, library = c(stage, libpaths[-1L]),
                          packages = roots, strict = TRUE, retry = FALSE, transactional = FALSE, prompt = FALSE),
            error = function(e) message("[WARN] Restore attempt failed: ", conditionMessage(e))
        )
        staged <- state(roots, stage)
        live <- state(roots)
        for (pkg in names(staged)[staged == "exact" & live == "missing"]) {
            deps <- closure(pkg)
            if (!all(staged[deps] == "exact") || !all(live[deps] %in% c("exact", "missing")))
                next
            from <- file.path(stage, pkg)
            to <- file.path(library, pkg)
            link <- Sys.readlink(from)
            moved <- if (isTRUE(nzchar(link, keepNA = TRUE))) {
                target <- normalizePath(from, mustWork = TRUE)
                caches <- renv::paths$cache()
                caches <- normalizePath(caches[dir.exists(caches)], mustWork = TRUE)
                any(startsWith(target, paste0(caches, "/"))) && file.symlink(target, to)
            } else {
                absent(to) && file.rename(from, to)
            }
            if (!moved)
                stop("Cannot publish staged package without replacing an existing installation: ", pkg,
                     call. = FALSE)
        }
        staged
    }
    missing <- function(roots) {
        if (!length(roots)) return(character())
        roots[absent(file.path(library, roots))]
    }

    if (length(missing(packages)))
        attempt(packages, TRUE)
    groups <- component_groups(missing(packages))
    if (length(groups) > 1L) {
        half <- seq_len(length(groups) %/% 2L)
        for (batch in list(groups[half], groups[-half]))
            attempt(unique(unlist(batch)), TRUE)
    }
    for (group in component_groups(missing(packages))) {
        staged <- attempt(group, FALSE)
        substituted <- names(staged)[startsWith(staged, "different@")]
        leaves <- Filter(function(pkg) length(closure(pkg)) == 1L, intersect(substituted, missing(group)))
        if (length(group) > 1L && length(leaves))
            attempt(leaves, FALSE)
    }
    result <- state(packages)
    unresolved <- result[result != "exact"]
    if (length(unresolved)) {
        detail <- vapply(names(unresolved), function(pkg) {
            blockers <- intersect(setdiff(closure(pkg), pkg), names(unresolved))
            paste0(pkg, "=", result[[pkg]], if (length(blockers))
                paste0(" (blocked by ", paste(blockers, collapse = ", "), ")"))
        }, "")
        message("[WARN] Partial restore; unresolved: ", paste(detail, collapse = "; "))
    } else {
        message("[INFO] All recovery requests are installed and loadable.")
    }
    invisible(result)
}
