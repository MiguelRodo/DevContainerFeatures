renv_cache_pak_solver_report <- function(error) {
    parent <- error$parent
    if (inherits(error, "callr_status_error") && inherits(parent, "error") &&
        is.null(conditionCall(parent)) && is.character(parent$message) &&
        length(parent$message) == 1L &&
        startsWith(parent$message, "Could not solve package dependencies:"))
        parent$message
}

renv_cache_package_error <- function(error, pak, packages) {
    if (grepl("HTTP (401|403|407|5[0-9]{2})|certificate verification|checksum mismatch|permission denied|no space left",
              conditionMessage(error), ignore.case = TRUE))
        return(FALSE)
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
        identical(message, paste0("failed to install ", paste(dQuote(failed, q = FALSE), collapse = ", ")))
}

renv_cache_version_matches <- function(actual, operator, required) {
    diff <- utils::compareVersion(actual, required)
    switch(operator, ">=" = diff >= 0L, "<=" = diff <= 0L, "==" = diff == 0L,
           "!=" = diff != 0L, ">" = diff > 0L, "<" = diff < 0L)
}

renv_cache_hard_deps <- function(fields) {
    entries <- trimws(unlist(strsplit(as.character(fields[!is.na(fields)]), ",", fixed = TRUE)))
    strcapture("^([[:alnum:].]+)([[:space:]]*\\((>=|<=|==|!=|>|<)[[:space:]]*([0-9.\\-]+)\\))?$",
               entries, list(package = "", condition = "", operator = "", version = ""))
}

# Returns hard-dependency compatibility: TRUE, FALSE (a known version/absence conflict) or NA
# (unknown). Provenance is tracked separately in attr(, "verified"): FALSE if any resolved
# non-base dependency in the closure has an unknown name or unverified origin, even when a
# version conflict is also present. Never load-probe a package unless it is TRUE.
renv_cache_dependencies_ok <- function(pkg, lib, allowed, base_packages, seen = new.env(parent = emptyenv()),
                                       problem = NULL, path = file.path(lib, pkg), origin = NULL) {
    verified <- function(x) structure(x, verified = is.null(seen$.unverified))
    if (exists(pkg, seen, inherits = FALSE))
        return(verified(seen[[pkg]]))
    seen[[pkg]] <- TRUE
    description <- file.path(path, "DESCRIPTION")
    if (!file.exists(description)) return(verified(FALSE))
    fields <- read.dcf(description, fields = c("Version", "Depends", "Imports", "LinkingTo"))
    deps <- renv_cache_hard_deps(fields[, -1L])
    report <- function(...) if (!is.null(problem)) problem(pkg, unname(fields[1L, "Version"]), ...)
    # Package names cannot start with ".", so this flag cannot collide with a visited package.
    unverified <- function() seen$.unverified <- TRUE
    seen[[pkg]] <- all(vapply(seq_len(nrow(deps)), function(i) {
        dep <- deps$package[i]
        if (is.na(dep) || (!is.null(allowed) && !dep %in% c(allowed, base_packages, "R"))) {
            unverified()
            return(NA)
        }
        in_lib <- FALSE
        if (dep == "R") {
            actual <- as.character(getRversion())
        } else {
            where <- file.path(if (dep %in% base_packages) c(lib, .Library) else lib, dep)
            where <- where[file.exists(file.path(where, "DESCRIPTION"))][1L]
            dep_desc <- if (!is.na(where)) read.dcf(file.path(where, "DESCRIPTION"))[1L, ]
            actual <- if (is.na(where)) NA_character_ else unname(dep_desc["Version"])
            in_lib <- !is.na(where) && where == file.path(lib, dep)
        }
        # Provenance is checked whether or not the version matches: a load would still execute it.
        trusted <- !in_lib || is.null(origin) || isTRUE(origin(dep_desc, dep))
        if (!trusted) {
            unverified()
            report(dep, deps$operator[i], deps$version[i], actual, "origin")
        }
        compatible <- !is.na(actual) && (!nzchar(deps$operator[i]) ||
            renv_cache_version_matches(actual, deps$operator[i], deps$version[i]))
        if (!compatible)
            report(dep, deps$operator[i], deps$version[i], actual, if (is.na(actual)) "missing" else "version")
        nested <- if (in_lib && trusted)
            renv_cache_dependencies_ok(dep, lib, allowed, base_packages, seen, problem, origin = origin) else TRUE
        if (!compatible) FALSE else if (!trusted) NA else as.vector(nested)
    }, NA))
    verified(seen[[pkg]])
}

renv_cache_same_origin <- function(desc, pkg, repository) {
    origin <- unname(desc["RemoteRepos"])
    if (is.na(origin)) origin <- unname(desc["Repository"])
    identical(unname(desc["Package"]), pkg) && identical(sub("/+$", "", origin), repository) &&
        (is.na(desc["RemoteType"]) || desc["RemoteType"] %in% c("standard", "cran")) &&
        (is.na(desc["RemoteSha"]) || identical(unname(desc["RemoteSha"]), unname(desc["Version"])))
}

# Same-origin cache entries named by their real versions: candidates, not verified builds.
renv_cache_entries <- function(record, repository) {
    pkg <- record$Package
    caches <- renv::paths$cache()
    caches <- normalizePath(caches[dir.exists(caches)], mustWork = TRUE)
    paths <- unlist(lapply(caches, function(cache) {
        paths <- Sys.glob(file.path(cache, pkg, "*", "*", pkg))
        paths[normalizePath(paths, mustWork = TRUE) == paths & grepl("^[0-9a-f]{32}$", basename(dirname(paths)))]
    }), use.names = FALSE)
    versions <- vapply(paths, function(path) {
        desc <- read.dcf(file.path(path, "DESCRIPTION"))[1L, ]
        v <- unname(desc["Version"])
        if (!renv_cache_same_origin(desc, pkg, repository) || !grepl("^[0-9]+([.-][0-9]+)+$", v) ||
            basename(dirname(dirname(path))) != v ||
            (v == record$Version && !is.null(record$Hash) && basename(dirname(path)) != record$Hash))
            return(NA_character_)
        v
    }, "")
    valid <- !is.na(versions)
    paths <- setNames(as.character(paths[valid]), versions[valid])
    paths[order(names(paths) == record$Version, numeric_version(names(paths)), decreasing = TRUE)]
}

# Final-target evidence to accompany renvvv's package rows: inspect the real library, never a stage.
# Cache entries, dependency compatibility and namespace loadability are measured separately.
# `known` reuses load probes already run by the caller: named "exact", "different@*" or "unusable".
renv_cache_target_report <- function(records, lib, repository, preexisting, skipped, known = character()) {
    base <- rownames(utils::installed.packages(lib.loc = .Library, priority = c("base", "recommended")))
    origin <- function(desc, pkg) renv_cache_same_origin(desc, pkg, repository)
    entries <- lapply(records, renv_cache_entries, repository = repository)
    rows <- lapply(names(records), function(pkg) {
        present <- file.exists(file.path(lib, pkg, "DESCRIPTION"))
        path <- if (present) file.path(lib, pkg) else unname(skipped[pkg])
        assessed <- !is.na(path)
        issues <- list()
        problem <- function(owner, owner_version, dep, op, need, actual, reason) {
            matches <- names(entries[[dep]])
            if (nzchar(op)) matches <- Filter(function(v) renv_cache_version_matches(v, op, need), matches)
            issues[[length(issues) + 1L]] <<- list(package = owner, version = owner_version, dependency = dep,
                operator = op, required_version = need, actual_version = actual, reason = reason,
                matching_cached_versions = unique(matches))
        }
        desc <- if (assessed) read.dcf(file.path(path, "DESCRIPTION"))[1L, ]
        verified <- assessed && origin(desc, pkg)
        ok <- if (assessed) renv_cache_dependencies_ok(pkg, lib, NULL, base, problem = problem, path = path, origin = origin)
        dependencies <- if (!assessed) "missing" else if (is.na(ok)) "unverified" else if (ok) "compatible" else "incompatible"
        dependency_origins <- if (!assessed) "n/a" else if (attr(ok, "verified")) "verified" else "unverified"
        # A load probe executes the closure: only when the root and every resolved dependency are same-origin.
        prior <- if (pkg %in% names(known)) known[[pkg]] else ""
        loadability <- if (!present) "not-installed" else if (!verified || dependency_origins != "verified") "unverified" else
            if (grepl("^(exact|different@)", prior)) "loadable" else if (prior == "unusable" && isTRUE(ok)) "unloadable" else
            if (renv_cache_loadable(pkg, lib)) "loadable" else "unloadable"
        publication <- if (present) { if (pkg %in% preexisting) "retained" else "installed" } else
            if (assessed) "skipped" else "missing"
        list(package = pkg, requested = records[[pkg]]$Version, cached_versions = unique(names(entries[[pkg]])),
             after = if (present) list(version = unname(desc["Version"])),
             candidate = if (!present && assessed) list(version = unname(desc["Version"]), path = path),
             publication = publication, origin = if (assessed) { if (verified) "verified" else "unverified" },
             dependency_origins = dependency_origins,
             usability = list(dependencies = dependencies, loadability = loadability, issues = issues))
    })
    names(rows) <- names(records)
    for (row in rows) {
        version <- if (!is.null(row$after)) row$after$version else row$candidate$version
        if (identical(version, row$requested) && identical(row$usability$dependencies, "compatible") &&
            identical(row$usability$loadability, "loadable"))
            next
        message("[INFO] Target ", row$package, ": publication=", row$publication, "; version=",
                if (is.null(version)) "none" else version, " (locked ", row$requested, "); origin=",
                if (is.null(row$origin)) "n/a" else row$origin, "; dependency-origins=", row$dependency_origins,
                "; dependencies=", row$usability$dependencies,
                "; loadability=", row$usability$loadability, "; cached=",
                if (length(row$cached_versions)) paste(row$cached_versions, collapse = ",") else "none")
        for (issue in row$usability$issues)
            message("[WARN]   ", issue$package, "@", issue$version, " requires ", issue$dependency,
                    if (nzchar(issue$operator)) paste0(" ", issue$operator, " ", issue$required_version), ": ",
                    switch(issue$reason, missing = "absent from the target",
                           origin = paste0("target ", issue$actual_version, " has an unverified origin"),
                           paste0("target has ", issue$actual_version)),
                    "; same-origin cached versions satisfying it: ",
                    if (length(issue$matching_cached_versions)) paste(issue$matching_cached_versions, collapse = ",") else "none")
    }
    count <- function(field, value) sum(vapply(rows, function(r) identical(field(r), value), FALSE))
    dep <- function(r) r$usability$dependencies
    load <- function(r) r$usability$loadability
    pub <- function(r) r$publication
    installed <- Filter(function(r) !is.null(r$after), rows)
    message("[INFO] Cache entries (same origin, not verified builds): ",
            sum(lengths(lapply(rows, `[[`, "cached_versions")) > 0L), "/", length(rows), " identities; ",
            sum(vapply(rows, function(r) r$requested %in% r$cached_versions, FALSE)), " at locked versions.")
    message("[INFO] Target library: ", length(installed), "/", length(rows), " installed (",
            sum(vapply(installed, function(r) identical(r$after$version, r$requested), FALSE)), " at locked versions; ",
            count(pub, "installed"), " newly published; ", count(pub, "retained"), " retained). Dependencies of installed: ",
            sum(vapply(installed, function(r) dep(r) == "compatible", FALSE)), " compatible, ",
            sum(vapply(installed, function(r) dep(r) == "incompatible", FALSE)), " incompatible, ",
            sum(vapply(installed, function(r) dep(r) == "unverified", FALSE)), " unverified; ",
            sum(vapply(installed, function(r) r$dependency_origins != "verified", FALSE)),
            " with unverified dependency origins. Namespaces: ",
            count(load, "loadable"), " loadable, ", count(load, "unloadable"), " unloadable, ",
            count(load, "unverified"), " not probed. Not installed: ", count(pub, "skipped"),
            " cached candidate(s) skipped, ", count(pub, "missing"), " without a candidate.")
    invisible(rows)
}

renv_cache_repository_lock <- function(lock, required = FALSE) {
    unsupported <- function(reason) {
        if (required) stop(reason, call. = FALSE)
        FALSE
    }
    repositories <- unlist(lock$R$Repositories)
    if (length(repositories) != 1L || is.null(names(repositories)) || !nzchar(names(repositories)) ||
        !grepl("^(https?://|file:///)", repositories) || grepl("://[^/]*@|[?#]", repositories))
        return(unsupported("Pak recovery requires one named repository in the lockfile."))
    if (!is.null(lock$Bioconductor) || !is.null(lock$Python))
        return(unsupported("Pak recovery does not support Bioconductor or Python lockfile sections."))
    repository <- sub("/+$", "", unname(repositories))
    packages <- setdiff(names(lock$Packages), "renv")
    base <- rownames(utils::installed.packages(lib.loc = .Library, priority = c("base", "recommended")))
    for (pkg in packages) {
        record <- lock$Packages[[pkg]]
        refs <- unlist(record[intersect(c("RemoteRef", "RemotePkgRef"), names(record))], use.names = FALSE)
        if (!grepl("^[A-Za-z][A-Za-z0-9.]*$", pkg) || !identical(record$Package, pkg) ||
            length(record$Version) != 1L || !grepl("^[0-9]+([.-][0-9]+)+$", record$Version) ||
            !identical(record$Source, "Repository") ||
            !isTRUE(record$Repository %in% c(names(repositories), repositories)) ||
            any(grepl("^Remote", setdiff(names(record), c("RemoteType", "RemoteRef", "RemotePkgRef",
                "RemoteRepos", "RemoteReposName", "RemotePkgPlatform", "RemoteSha")))) ||
            (!is.null(record$RemoteType) && !isTRUE(record$RemoteType %in% c("standard", "cran"))) ||
            any(!refs %in% c(pkg, paste0(pkg, "@", record$Version))) ||
            (!is.null(record$RemoteRepos) && !identical(sub("/+$", "", record$RemoteRepos), repository)) ||
            (!is.null(record$RemoteSha) && !identical(record$RemoteSha, record$Version)) ||
            any(!unlist(record$Requirements, use.names = FALSE) %in% c(packages, base, "R")))
            return(unsupported(paste("Pak recovery requires repository records and their locked dependencies:", pkg)))
    }
    TRUE
}

renv_cache_relaxed_hint <- function(lock) {
    if (renv_cache_repository_lock(lock))
        message("[INFO] For best-effort installation, use an image built with devProvisioningRenv=true ",
                "and compatible pak, then run renv-cache-restore --restore --relaxed.")
}

renv_cache_loadable <- function(pkg, lib) {
    code <- 'a <- commandArgs(TRUE); .libPaths(a[1]); tryCatch(loadNamespace(a[2], lib.loc = a[1]), error = function(e) quit(status = 2L))'
    status <- system2(file.path(R.home("bin"), "Rscript"), c("--vanilla", "-e", shQuote(code), shQuote(lib), shQuote(pkg)),
                      env = c("R_LIBS=/dev/null", "R_LIBS_SITE=/dev/null", "R_LIBS_USER=/dev/null"), stdout = FALSE, stderr = FALSE)
    if (!status %in% c(0L, 2L))
        stop("Cannot verify ", pkg, ": Rscript exited ", status, call. = FALSE)
    status == 0L
}

# Leave independent retries to renvvv, but don't publish its unpinned install
# fallback into an exact target, or equate the legacy TRUE return with success.
renv_cache_runtime_restore <- function(skip, pak) {
    lock <- renv::lockfile_read(renv::paths$lockfile())
    pkgs <- setdiff(names(lock$Packages), skip)
    if (!length(pkgs)) return(TRUE)
    if (any(!grepl("^[A-Za-z][A-Za-z0-9.]*$", pkgs)) ||
        !all(vapply(pkgs, function(p) identical(p, lock$Packages[[p]]$Package), FALSE)))
        stop("Invalid package identity in lockfile.", call. = FALSE)
    if (pak && !length(setdiff(skip, c("", "renv"))) && renv_cache_repository_lock(lock))
        return(all(renv_cache_recover() == "exact"))
    settings <- list()
    if ("strict" %in% names(formals(renv::restore))) settings$strict <- TRUE
    if ("retry" %in% names(formals(renv::restore))) settings$retry <- FALSE
    if (pak && "pak" %in% pkgs) {
        message("[INFO] Using native renv for the locked project pak.")
        pak <- FALSE
        options(renv.config.pak.enabled = FALSE)
        Sys.setenv(RENV_CONFIG_PAK_ENABLED = "FALSE")
    }
    fallback <- tempfile("renv-cache-exact-fallback-")
    if (!dir.create(fallback, mode = "0700")) stop("Cannot isolate the install fallback.")
    on.exit(unlink(fallback, recursive = TRUE), add = TRUE)
    lib <- .libPaths()[1L]
    args <- list(skip = skip, use_pak = pak, prefer_binaries = FALSE,
                 args_restore = settings, args_install = list(library = fallback))
    structured <- "details" %in% names(formals(renvvv::renvvv_restore))
    if (structured) args$details <- TRUE
    report <- do.call(renvvv::renvvv_restore, args)
    if (structured)
        message("[INFO] renvvv ", getNamespaceVersion("renvvv"), ": ", report$status,
                "; backend attempts: ", length(report$attempt_log))
    else report <- NULL
    base <- rownames(utils::installed.packages(lib.loc = .Library, priority = c("base", "recommended")))
    rows <- if (!is.null(report)) setNames(report$packages, vapply(report$packages, `[[`, "", "package"))
    repos <- unlist(lock$R$Repositories)
    url <- function(x) sub("/+$", "", if (isTRUE(x %in% names(repos))) unname(repos[x]) else x)
    # The locked source, applied to roots and to every resolved dependency before a load probe.
    same_source <- function(description, pkg) {
        record <- lock$Packages[[pkg]]
        if (is.null(record) || !identical(unname(description["Package"]), pkg) ||
            (!is.null(record$RemoteSha) && !identical(unname(description["RemoteSha"]), record$RemoteSha)))
            return(FALSE)
        if (!identical(record$Source, "Repository")) return(TRUE)
        wanted <- url(record$Repository)
        origin <- unname(description["RemoteRepos"])
        label <- unname(description["Repository"])
        if (!is.na(origin)) identical(sub("/+$", "", origin), wanted) else !is.na(label) && label %in% c(record$Repository, wanted)
    }
    failures <- Filter(function(pkg) {
        record <- lock$Packages[[pkg]]
        path <- file.path(lib, pkg, "DESCRIPTION")
        if (!file.exists(path)) return(TRUE)
        description <- read.dcf(path)[1L, ]
        row <- rows[[pkg]]
        report_ok <- is.null(report) || identical(row$lockfile_match, "match")
        if (!report_ok && identical(record$Source, "Repository")) {
            wanted <- url(record$Repository)
            origin <- unname(description["RemoteRepos"])
            # 0.7.0 compares the lock's repository name to the installed URL literally.
            actual <- if (is.na(origin)) unname(description["Repository"]) else origin
            if (identical(row$after$version, record$Version) &&
                isTRUE(grepl("^(https?://|file:///)", wanted)) && identical(sub("/+$", "", actual), wanted)) {
                report_ok <- identical(row$lockfile_match, "unverified") ||
                    (identical(url(row$lockfile$source), wanted) && identical(url(row$after$source), wanted) &&
                     (is.na(row$lockfile$commit) || identical(row$lockfile$commit, row$after$commit)))
            }
        }
        !same_source(description, pkg) || !identical(unname(description["Version"]), record$Version) || !report_ok ||
            !isTRUE(ok <- renv_cache_dependencies_ok(pkg, lib, names(lock$Packages), base, origin = same_source)) ||
            !attr(ok, "verified") || !renv_cache_loadable(pkg, lib)
    }, pkgs)
    if (length(failures)) {
        message("[WARN] Not verified at the locked records: ", paste(failures, collapse = ", "))
        renv_cache_relaxed_hint(lock)
    }
    !length(failures)
}

# With no pak solver, try one same-repository candidate set per root. Native
# renv does the install; do not search combinations or admit new dependencies.
renv_cache_native_plan <- function(pkg, roots, lock, index, base_packages, substitute_root) {
    if (!all(roots %in% rownames(index))) return(NULL)
    rows <- index[roots, , drop = FALSE]
    if (any(!is.na(rows[, c("Remotes", "Additional_repositories")]))) return(NULL)
    versions <- setNames(rows[, "Version"], roots)
    if (!substitute_root) versions[pkg] <- lock$Packages[[pkg]]$Version
    required <- lapply(roots, function(p) renv_cache_hard_deps(rows[p, c("Depends", "Imports", "LinkingTo")]))
    edges <- do.call(rbind, required)
    if (anyNA(edges$package) || any(!edges$package %in% c(roots, base_packages, "R"))) return(NULL)
    eq <- unique(edges[edges$operator %in% "==" & edges$package %in% roots, c("package", "version")])
    if (anyDuplicated(eq$package)) return(NULL)
    versions[eq$package] <- eq$version
    lock$Packages <- lock$Packages[roots]
    for (p in roots) if (versions[p] != lock$Packages[[p]]$Version) {
        lock$Packages[[p]]$Version <- unname(versions[p])
        lock$Packages[[p]]$Hash <- NULL
    }
    lock
}

renv_cache_pak_conflicts <- function(records, requirements, repository, metadata) {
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

# Ask pak for one root's hard dependencies, not a solution for the entire lock.
# pak does not enumerate historical versions on ordinary file/CRAN mirrors. An
# explicit equality in same-origin metadata can nominate that repository's archive.
renv_cache_relaxed_plan <- function(pkg, roots, lock, metadata, repository, base_packages, substitute_root) {
    if (!all(c("package", "version", "mirror", "status", "deps") %in% names(metadata)))
        return(NULL)
    rows <- metadata[which(metadata$package %in% roots & metadata$status == "OK" &
                           sub("/+$", "", metadata$mirror) == repository), , drop = FALSE]
    if (!pkg %in% rows$package || anyDuplicated(rows$package))
        return(NULL)
    archive <- character()
    archive_url <- function(p, v) sprintf("%s/src/contrib/Archive/%s/%s_%s.tar.gz", repository, p, p, v)
    if (!substitute_root && rows$version[rows$package == pkg] != lock$Packages[[pkg]]$Version)
        archive[pkg] <- archive_url(pkg, lock$Packages[[pkg]]$Version)
    for (i in seq_len(nrow(rows))) {
        edges <- rows$deps[[i]]
        edges <- edges[tolower(edges$type) %in% c("imports", "depends", "linkingto"), , drop = FALSE]
        if (any(!edges$package %in% c(roots, base_packages, "R")) || any(edges$ref != edges$package))
            return(NULL)
        for (j in which(edges$op %in% "==" & edges$package %in% rows$package)) {
            dep <- edges$package[j]
            version <- edges$version[j]
            if (!grepl("^[0-9]+([.-][0-9]+)+$", version) || rows$version[rows$package == dep] == version)
                next
            url <- archive_url(dep, version)
            if (dep %in% names(archive) && archive[[dep]] != url)
                return(NULL)
            archive[dep] <- url
        }
    }
    refs <- c(paste0(pkg, "@", lock$Packages[[pkg]]$Version),
              if (length(archive)) paste0(names(archive), "=url::", archive))
    if (pkg %in% names(archive))
        refs <- refs[-1L]
    plan <- tryCatch(pak::pkg_deps(refs, dependencies = NA), error = function(e) {
        if (!renv_cache_package_error(e, TRUE, roots) || is.null(renv_cache_pak_solver_report(e))) stop(e)
        message("[WARN] No relaxed pak solution for ", pkg, ": ", conditionMessage(e))
        NULL
    })
    if (is.null(plan))
        return(NULL)
    arch <- plan$type == "url" & plan$package %in% names(archive)
    standard <- plan$type == "standard" & !is.na(plan$mirror) & sub("/+$", "", plan$mirror) == repository
    if (!pkg %in% plan$package || anyDuplicated(plan$package) || any(!plan$package %in% roots) ||
        !all(plan$status == "OK" & (standard | arch)) ||
        !all(grepl("^[0-9]+([.-][0-9]+)+$", plan$version)) ||
        (any(arch) && !all(plan$ref[arch] == paste0(plan$package[arch], "=url::", archive[plan$package[arch]]))))
        return(NULL)
    lock$Packages <- lock$Packages[plan$package]
    for (i in seq_len(nrow(plan))) {
        p <- plan$package[i]
        deps <- plan$deps[[i]]
        hard <- tolower(deps$type) %in% c("imports", "depends", "linkingto")
        if (any(!deps$package[hard] %in% c(plan$package, base_packages, "R")))
            return(NULL)
        if (lock$Packages[[p]]$Version != plan$version[i]) {
            lock$Packages[[p]]$Version <- plan$version[i]
            lock$Packages[[p]]$Hash <- NULL
        }
        lock$Packages[[p]]$Requirements <- deps$package[hard]
    }
    lock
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

renv_cache_prewarm <- function(lockfile = renv::paths$lockfile(), split_depth = 3L, use_pak = TRUE) {
    renv_cache_recover(lockfile, prewarm = TRUE, split_depth = split_depth, use_pak = use_pak)
}

renv_cache_recover <- function(lockfile = renv::paths$lockfile(), prewarm = FALSE, split_depth = 3L,
                               relaxed = FALSE, use_pak = TRUE, skip_incompatible = FALSE) {
    if (length(split_depth) != 1L || !is.numeric(split_depth) || !split_depth %in% 0:3)
        stop("The pak recovery split depth must be an integer from 0 to 3.", call. = FALSE)
    if (!isFALSE(skip_incompatible) && !(isTRUE(skip_incompatible) && relaxed && !prewarm))
        stop("skip_incompatible applies only to a relaxed runtime restore.", call. = FALSE)
    lock <- renv::lockfile_read(lockfile)
    renv_cache_repository_lock(lock, required = TRUE)
    repositories <- unlist(lock$R$Repositories)
    normalize_repo <- function(url) sub("/+$", "", url)
    repository <- normalize_repo(unname(repositories))

    records <- lock$Packages[setdiff(names(lock$Packages), "renv")]
    packages <- names(records)
    tools <- c("renv", if (use_pak) "pak")
    requirements <- lapply(records, function(record) as.character(unlist(record$Requirements)))
    base_packages <- rownames(utils::installed.packages(lib.loc = .Library, priority = c("base", "recommended")))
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
    tool_paths <- vapply(tools, function(p) getNamespaceInfo(asNamespace(p), "path"), "")
    if (!dir.create(bootstrap) || !all(file.symlink(tool_paths, file.path(bootstrap, tools))))
        stop("Cannot isolate the pak recovery tools.", call. = FALSE)

    options_old <- options(repos = repositories, renv.config.repos.override = repositories, renv.config.crandb.enabled = FALSE,
                           renv.config.pak.enabled = TRUE, renv.config.ppm.enabled = FALSE,
                           useFancyQuotes = FALSE, renv.cache.linkable = TRUE)
    variables <- c("RENV_CONFIG_PAK_ENABLED", "RENV_CONFIG_PPM_ENABLED",
                   "PKG_USE_BIOCONDUCTOR", "PKG_CRAN_MIRROR")
    environment_old <- Sys.getenv(variables, unset = NA)
    on.exit({
        options(options_old)
        Sys.unsetenv(names(environment_old)[is.na(environment_old)])
        if (any(!is.na(environment_old)))
            do.call(Sys.setenv, as.list(environment_old[!is.na(environment_old)]))
    }, add = TRUE)
    Sys.setenv(RENV_CONFIG_PPM_ENABLED = "FALSE", PKG_USE_BIOCONDUCTOR = "false",
               PKG_CRAN_MIRROR = unname(repositories))

    observed <- setNames(rep("missing", length(packages)), packages)
    variants <- character()
    attempted <- list()
    metadata <- function() {
        value <- tryCatch(pak::meta_list(packages), error = function(e) {
            message("[INFO] No pak metadata hint available; using bounded bisection.")
            NULL
        })
        metadata <<- function() value
        value
    }
    incompatible <- NULL
    closure <- function(roots, edges = requirements) {
        repeat {
            deps <- intersect(unique(unlist(edges[roots])), names(edges))
            next_roots <- union(roots, deps)
            if (identical(next_roots, roots))
                return(roots)
            roots <- next_roots
        }
    }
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
    same_origin <- function(description, pkg) renv_cache_same_origin(description, pkg, repository)
    state <- function(roots, lib = library, expected = records) {
        vapply(roots, function(pkg) {
            path <- file.path(lib, pkg, "DESCRIPTION")
            if (!file.exists(path))
                return(if (absent(dirname(path))) "missing" else "unusable")
            record <- tryCatch(read.dcf(path)[1L, ], error = function(e) NULL)
            if (is.null(record))
                return("unusable")
            field <- function(key) unname(record[key])
            if (!same_origin(record, pkg))
                return("unverified")
            compatible <- renv_cache_dependencies_ok(pkg, lib, closure(pkg), base_packages, origin = same_origin)
            if (is.na(compatible) || !attr(compatible, "verified")) return("unverified")
            if (!compatible)
                return("dependency-mismatch")
            if (!renv_cache_loadable(pkg, lib)) return("unusable")
            if (identical(field("Version"), expected[[pkg]]$Version)) "exact" else paste0("different@", field("Version"))
        }, "", USE.NAMES = TRUE)
    }
    attempt <- function(roots, pak, plan = NULL) {
        alternative <- !is.null(plan)
        warming <- prewarm || alternative
        if (is.null(plan)) {
            roots <- closure(roots)
            plan <- lock
        } else {
            roots <- names(plan$Packages)
        }
        if ("pak" %in% roots) {
            pak <- FALSE
        } else if (pak) {
            # renv otherwise bootstraps its backend from this unrelated project pin.
            plan$Packages$pak <- NULL
        }
        versions <- vapply(plan$Packages[roots], `[[`, "", "Version")
        pins <- sort(paste(roots, versions, sep = "@"))
        cached_pins <- if (alternative) intersect(pins, variants)
        key <- paste(pak, paste(pins, collapse = ","), paste(cached_pins, collapse = ","))
        if (key %in% names(attempted))
            return(attempted[[key]])
        stage <- tempfile("library-", tmpdir = guard)
        if (!dir.create(stage, mode = "0700"))
            stop("Cannot create a staging library for pak recovery.", call. = FALSE)
        on.exit(unlink(stage, recursive = TRUE), add = TRUE)
        if (!warming) {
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
        if (alternative)
            message("[INFO] Relaxed ", backend, ": ", paste(pins, collapse = ", "), "; verified cache: ",
                    paste(cached_pins, collapse = ", "))
        else
            message("[INFO] Recovery ", backend, ": ", paste(roots, collapse = ", "))
        conflicts <- tryCatch({
            renv::restore(lockfile = plan, repos = repositories, library = c(stage, if (!"pak" %in% roots) bootstrap),
                          packages = roots, strict = TRUE, retry = FALSE, transactional = FALSE, prompt = FALSE)
            character()
        }, error = function(e) {
            if (!renv_cache_package_error(e, pak, roots))
                stop(e)
            message("[WARN] Package restore attempt failed: ", conditionMessage(e))
            if (!pak || !split_depth || is.null(renv_cache_pak_solver_report(e)))
                return(character())
            if (is.null(incompatible))
                incompatible <<- renv_cache_pak_conflicts(records, requirements, repository, metadata())
            intersect(roots, incompatible)
        })
        attempted[[key]] <<- conflicts
        staged <- state(roots, stage, plan$Packages)
        if (warming) {
            exact <- names(staged)[staged == "exact"]
            cached <- Filter(function(pkg) !is.null(cache_target(file.path(stage, pkg))), exact)
            if (length(setdiff(exact, cached)))
                stop("Prewarming did not link verified packages to the configured cache: ",
                     paste(setdiff(exact, cached), collapse = ", "), call. = FALSE)
            edges <- lapply(plan$Packages, `[[`, "Requirements")
            verified <- Filter(function(pkg) all(closure(pkg, edges) %in% cached), cached)
            new <- verified[observed[verified] != "exact"]
            if (length(new))
                message("[INFO] Verified in cache after ", backend, ": ", paste(new, collapse = ", "))
            for (pkg in verified) {
                variants <<- union(variants, paste0(pkg, "@", versions[[pkg]]))
                if (versions[[pkg]] == records[[pkg]]$Version)
                    observed[[pkg]] <<- "exact"
                else {
                    message("[INFO] Cached alternative ", pkg, "@", versions[[pkg]], " (locked ", records[[pkg]]$Version, ").")
                    if (observed[[pkg]] != "exact")
                        observed[[pkg]] <<- paste0("substituted@", versions[[pkg]])
                }
            }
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
    # Link absent packages from same-origin cache entries; never replace an existing entry.
    # Returns the cached candidates it rejected, for the final report.
    publish_cached <- function(include_incompatible) {
        pending <- missing(packages)
        if (!length(pending)) return(character())
        preview <- tempfile("preview-", tmpdir = guard)
        stopifnot(dir.create(preview))
        on.exit(unlink(preview, recursive = TRUE))
        present <- setdiff(packages, pending)
        if (length(present))
            stopifnot(all(file.symlink(file.path(library, present), file.path(preview, present))))
        candidates <- lapply(records[pending], renv_cache_entries, repository = repository)
        chosen <- rejected <- character()
        for (pass in c("exact", "usable", if (include_incompatible) "incompatible")) repeat {
            count <- length(chosen)
            for (pkg in setdiff(pending, names(chosen))) for (path in candidates[[pkg]]) {
                dest <- file.path(preview, pkg)
                stopifnot(file.symlink(path, dest))
                outcome <- state(pkg, preview)[[1L]]
                if (outcome == "exact" || (pass != "exact" && startsWith(outcome, "different@")) ||
                    (pass == "incompatible" && outcome == "dependency-mismatch")) {
                    chosen[pkg] <- path
                    break
                }
                if (is.na(rejected[pkg])) rejected[pkg] <- path
                stopifnot(file.remove(dest))
            }
            if (length(chosen) == count) break
        }
        if (length(chosen)) {
            renv_cache_publish(unname(chosen), file.path(library, names(chosen)), file.symlink)
            message("[INFO] Published from verified repository cache entries: ", paste(names(chosen), collapse = ", "))
        }
        rejected[setdiff(names(rejected), names(chosen))]
    }
    preexisting <- if (!prewarm) packages[!absent(file.path(library, packages))]
    if (relaxed) publish_cached(FALSE)
    pending <- missing(packages)
    if (use_pak && "pak" %in% packages) {
        # The upstream pak backend ignores pak itself. Keep these closures in
        # a native stage where the provisioning pak cannot satisfy the request.
        project_pak <- Filter(function(p) "pak" %in% closure(p), pending)
        if (length(project_pak)) attempt(project_pak, FALSE)
        pending <- setdiff(missing(packages), project_pak)
    }
    if (length(pending)) {
        conflicts <- attempt(pending, use_pak)
        if (use_pak) split_pak(pending, split_depth, conflicts)
    }
    for (pkg in missing(packages))
        if (length(missing(pkg)))
            attempt(pkg, FALSE)
    if (prewarm || relaxed) {
        index <- NULL
        if (!use_pak && length(missing(packages)))
            index <- utils::available.packages(repos = repositories, type = "source",
                                               fields = c("Remotes", "Additional_repositories"))
        for (pkg in missing(packages)) {
            if (observed[[pkg]] == "exact") next
            indexed <- if (use_pak) metadata() else index
            current <- if (use_pak) unique(indexed$version[indexed$package == pkg]) else indexed[rownames(indexed) %in% pkg, "Version"]
            for (substitute in c(FALSE, if (length(current) == 1L && current != records[[pkg]]$Version) TRUE)) {
                plan <- if (use_pak) renv_cache_relaxed_plan(pkg, closure(pkg), lock, indexed, repository, base_packages, substitute) else
                    renv_cache_native_plan(pkg, closure(pkg), lock, index, base_packages, substitute)
                if (is.null(plan)) next
                changed <- Filter(function(p) plan$Packages[[p]]$Version != records[[p]]$Version, names(plan$Packages))
                if (!length(changed)) next
                message("[INFO] Relaxing for ", pkg, " in a disposable library: ",
                        paste(vapply(changed, function(p) paste0(p, "@", records[[p]]$Version, " -> ",
                                                                 plan$Packages[[p]]$Version), ""), collapse = ", "))
                attempt(pkg, use_pak, plan)
                if (use_pak && observed[[pkg]] == "missing") {
                    before <- variants
                    attempt(pkg, FALSE, plan)
                    pins <- paste(names(plan$Packages), vapply(plan$Packages, `[[`, "", "Version"), sep = "@")
                    if (observed[[pkg]] == "missing" && length(intersect(pins, setdiff(variants, before))))
                        attempt(pkg, TRUE, plan)
                }
                if (observed[[pkg]] != "missing") break
            }
        }
    }
    skipped <- if (relaxed) publish_cached(!skip_incompatible) else character()
    if (length(skipped))
        message("[INFO] Not linked (cached candidates failed verification", if (skip_incompatible)
            "; --skip-incompatible" , "): ", paste(names(skipped), collapse = ", "))
    result <- if (prewarm) observed else state(packages)
    if (prewarm) {
        locked <- paste(packages, vapply(records, `[[`, "", "Version"), sep = "@")
        message("[INFO] Cache coverage: ", sum(result != "missing"), "/", length(result),
                " identities; ", sum(result == "exact"), " at locked versions. Additional records: ",
                paste(setdiff(variants, locked), collapse = ", "))
    } else {
        renv_cache_target_report(records, library, repository, preexisting, skipped, result)
    }
    unresolved <- result[result != "exact"]
    if (length(unresolved)) {
        detail <- vapply(names(unresolved), function(pkg) {
            blockers <- intersect(setdiff(closure(pkg), pkg), names(unresolved))
            paste0(pkg, "=", result[[pkg]], if (length(blockers))
                paste0(" (blocked by ", paste(blockers, collapse = ", "), ")"))
        }, "")
        message("[WARN] ", if (prewarm) "Cache deviations: " else "Partial restore; unresolved: ",
                paste(detail, collapse = "; "))
        if (!prewarm && !relaxed)
            renv_cache_relaxed_hint(lock)
    } else {
        message("[INFO] All recovery requests are ", if (prewarm) "cached and loadable." else "installed and loadable.")
    }
    invisible(result)
}
