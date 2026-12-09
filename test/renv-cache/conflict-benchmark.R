# Run with Rscript --vanilla test/renv-cache/conflict-benchmark.R (Linux, R/renv/pak and a C compiler).
# Use the feature's provisioning renv and renvvv via R_LIBS for a release-relevant comparison.

rscript <- file.path(R.home("bin"), "Rscript")
args <- commandArgs(TRUE)
if (length(args) && args[[1L]] == "load") {
    .libPaths(args[[2L]], include.site = FALSE)
    pkg <- args[[3L]]
    stopifnot(packageVersion(pkg, lib.loc = args[[2L]]) == numeric_version(args[[4L]]))
    loadNamespace(pkg, lib.loc = args[[2L]])
    if (startsWith(pkg, "dc"))
        stopifnot(identical(getExportedValue(pkg, "fixture")(), args[[4L]]))
    quit()
}

measure <- function(mode, cache, workers) {
    mostly <- startsWith(mode, "mostly-")
    cold <- startsWith(mode, "cold-")
    mode <- sub("^(mostly|cold)-", "", mode)
    source_only <- !mostly || mode == "source-only"
    if (mode == "source-only") mode <- "staged"
    online <- identical(mode, "cran-prewarm") || mostly || cold
    split_depth <- if (mode == "prewarm-no-split") 0L else 3L
    native_warm <- mode == "native-prewarm"
    bisect_policy <- mode %in% c("bisect-prewarm", "bisect-relaxed")
    skip_incompatible <- mode == "relaxed-skip"
    if (skip_incompatible) mode <- "relaxed"
    if (bisect_policy) mode <- sub("^bisect-", "", mode)
    if (mode %in% c("cran-prewarm", "prewarm-no-split", "native-prewarm"))
        mode <- "prewarm"
    loadNamespace("renv")
    loadNamespace("pak")
    if (mode == "renvvv") {
        # Use the provisioner's cli without exposing it to restore as an installed lock record.
        loadNamespace("cli")
        loadNamespace("renvvv")
    }
    tools_library <- file.path(getwd(), "tools")
    tools <- c("renv", "pak", if (mode == "renvvv") "renvvv")
    stopifnot(dir.create(tools_library),
              all(file.symlink(find.package(tools), file.path(tools_library, tools))))
    shared <- if (mostly) Sys.getenv("RENV_BENCH_SHARED_CACHE") else ""
    if (cold)
        stopifnot(!any(file.exists(c(cache, "state", "library", "pak-metadata", "pak-downloads"))))
    caches <- c(cache, if (nzchar(shared)) shared)
    Sys.setenv(RENV_PATHS_ROOT = file.path(getwd(), "state"), RENV_PATHS_CACHE = paste(caches, collapse = ":"),
               RENV_PATHS_LIBRARY = file.path(getwd(), "library"), RENV_CONFIG_PPM_ENABLED = "FALSE",
               RENV_CONFIG_SANDBOX_ENABLED = "FALSE", RENV_CONFIG_SYNCHRONIZED_CHECK = "FALSE",
               RENV_CONFIG_SYSREQS_CHECK = "FALSE", RENV_CONFIG_PAK_ENABLED = "FALSE",
               RENV_CONFIG_INSTALL_JOBS = workers,
               PKG_METADATA_CACHE_DIR = file.path(getwd(), "pak-metadata"),
               PKG_PACKAGE_CACHE_DIR = file.path(getwd(), "pak-downloads"),
               PKG_USE_BIOCONDUCTOR = "false",
               PKG_SYSREQS = "false", PKG_SYSREQS_DB_UPDATE = "false", PKG_HTTP_RETRY = "false")
    if (source_only) Sys.setenv(PKG_PLATFORMS = "source") else Sys.unsetenv("PKG_PLATFORMS")
    Sys.setenv(TERM = "dumb")
    if (!online) {
        proxy <- "http://127.0.0.1:9"
        Sys.setenv(http_proxy = proxy, https_proxy = proxy, HTTP_PROXY = proxy,
                   HTTPS_PROXY = proxy, ALL_PROXY = proxy, no_proxy = "", NO_PROXY = "")
    }
    offline <- startsWith(mode, "offline-")
    if (offline)
        mode <- sub("^offline-", "", mode)
    options(Ncpus = workers, timeout = if (online) 120L else 5L, renv.consent = TRUE,
            renv.cache.linkable = TRUE)
    renv::load(project = getwd(), quiet = TRUE)
    .libPaths(c(.libPaths()[1L], tools_library), include.site = FALSE)
    lock <- renv::lockfile_read("renv.lock")
    options(repos = unlist(lock$R$Repositories))
    pkgs <- names(lock$Packages)
    versions <- vapply(lock$Packages, `[[`, "", "Version")
    library <- .libPaths()[1L]
    before <- tools::md5sum("renv.lock")
    source(file.path(dirname(script), "..", "..", "src", "renv-cache", "scripts", "recovery.R"), local = TRUE)
    # Disable just the partition hint; allow the same version proposals in both arms.
    if (bisect_policy) renv_cache_pak_conflicts <- function(...) character()
    resolve <- function(roots) {
        repeat {
            deps <- unique(unlist(lapply(lock$Packages[roots], `[[`, "Requirements")))
            closure <- union(roots, intersect(deps, pkgs))
            if (identical(closure, roots))
                return(roots)
            roots <- closure
        }
    }
    status <- function(roots, lib = library) {
        vapply(roots, function(pkg) {
            path <- file.path(lib, pkg, "DESCRIPTION")
            if (!file.exists(path))
                return("missing")
            actual <- unname(read.dcf(path, fields = "Version")[1L, 1L])
            output <- suppressWarnings(system2(rscript, c("--vanilla", shQuote(script), "load",
                                                           shQuote(lib), pkg, actual),
                                               stdout = TRUE, stderr = TRUE))
            if (!is.null(attr(output, "status"))) return("unusable")
            if (identical(actual, versions[[pkg]])) "exact" else paste0("different@", actual)
        }, "", USE.NAMES = TRUE)
    }

    # Trace public entry points only; a pak install call is not a count of its internal solver work.
    invisible(trace("restore", where = asNamespace("renv"),
                    tracer = quote(message("BENCH restore: ", paste(packages, collapse = ","))), print = FALSE))
    invisible(trace("pkg_install", where = asNamespace("pak"),
                    tracer = quote(message("BENCH pak: ", paste(pkg, collapse = ","))), print = FALSE))
    report_error <- function(e) {
        message("BENCH failure: ", paste(class(e), collapse = "/"), ": ", conditionMessage(e))
        FALSE
    }
    restore <- function(pak, roots = pkgs) {
        options(renv.config.pak.enabled = pak)
        Sys.setenv(RENV_CONFIG_PAK_ENABLED = if (pak) "TRUE" else "FALSE")
        tryCatch({
            renv::restore(packages = resolve(roots), transactional = FALSE, strict = TRUE,
                          retry = FALSE, prompt = FALSE)
            TRUE
        }, error = report_error)
    }
    elapsed <- system.time({
        if (mode == "renvvv") {
            arguments <- list(prefer_binaries = FALSE, ncpus = workers, args_restore = list(strict = TRUE, retry = FALSE))
            structured <- "details" %in% names(formals(renvvv::renvvv_restore))
            if (structured) arguments$details <- TRUE
            report <- tryCatch(do.call(renvvv::renvvv_restore, arguments), error = report_error)
            if (structured && is.list(report)) {
                saveRDS(report, "renvvv-result.rds")
                reported <- vapply(report$packages, `[[`, "", "package")
                stopifnot(length(report$attempt_log) == report$attempts, all(pkgs %in% reported))
                if (length(setdiff(reported, pkgs)))
                    message("BENCH extra upstream rows: ", paste(setdiff(reported, pkgs), collapse = ","))
                message("BENCH renvvv report: ", report$status, "; attempts=", report$attempts)
            }
        } else if (mode %in% c("staged", "bisect", "prewarm", "relaxed")) {
            # An unavailable metadata lookup exercises the actual bisection fallback.
            if (mode == "bisect")
                invisible(trace("meta_list", where = asNamespace("pak"),
                                tracer = quote(stop("no diagnostic metadata")), print = FALSE))
            recovery <- if (mode == "prewarm") renv_cache_prewarm("renv.lock", split_depth = split_depth, use_pak = !native_warm) else
                renv_cache_recover("renv.lock", relaxed = mode == "relaxed", skip_incompatible = skip_incompatible)
        } else {
            restore(mode != "native")
        }
    })[["elapsed"]]
    if (mode == "pak" && !offline && !cold) {
        options(repos = unlist(lock$R$Repositories))
        tryCatch({
            dep <- pak::pkg_deps(paste(pkgs, versions, sep = "@"))
            message("BENCH pkg_deps: ", paste(dep$package, dep$status, sep = "=", collapse = ","))
        }, error = function(e) {
            message("BENCH pkg_deps error: ", paste(class(e$parent), collapse = "/"), ": ", conditionMessage(e))
        })
    }
    stopifnot(identical(before, tools::md5sum("renv.lock")))
    result <- status(pkgs)
    if (mode == "prewarm") {
        stopifnot(all(result == "missing"))
        result <- recovery
    }
    if (mode %in% c("staged", "bisect", "relaxed"))
        stopifnot(all(result[recovery == "exact"] == "exact"), identical(names(result), names(recovery)),
                  !file.exists(file.path(library, ".renv-cache-recovery")),
                  identical(Sys.getenv("RENV_CONFIG_PAK_ENABLED"), "FALSE"))
    if (file.exists("seeded")) {
        for (package in c("dcDep", "dcLeft"))
            stopifnot(system2(rscript, c("--vanilla", shQuote(script), "load",
                                         shQuote(library), package, "1.0.0")) == 0L)
        stopifnot(result[["dcDep"]] == "different@1.0.0", result[["dcRight"]] == "missing")
    }
    if (offline || mostly || cold) {
        if (any(result != "exact"))
            stop("Unverified benchmark packages: ",
                 paste(names(result)[result != "exact"], result[result != "exact"], sep = "=", collapse = ", "))
        installed <- normalizePath(file.path(library, pkgs), mustWork = TRUE)
        if (mostly) {
            hits <- startsWith(installed, paste0(normalizePath(shared, mustWork = TRUE), "/"))
            stopifnot(all(hits | startsWith(installed, paste0(normalizePath(cache, mustWork = TRUE), "/"))))
            cat("BENCH baseline links: ", sum(hits), "/", length(pkgs), "; other=",
                paste(pkgs[!hits], collapse = ","), "\n", sep = "")
            if ("testthat" %in% pkgs)
                stopifnot(setequal(pkgs[!hits], c("R.utils", "testthat")))
        } else {
            stopifnot(all(startsWith(installed, paste0(normalizePath(cache, mustWork = TRUE), "/"))))
        }
        if ("ggplot2" %in% pkgs) {
            .libPaths(library, include.site = FALSE)
            plot <- ggplot2::ggplot(mtcars, ggplot2::aes(mpg, disp)) + ggplot2::geom_point()
            stopifnot(nrow(ggplot2::ggplot_build(plot)$data[[1L]]) == nrow(mtcars),
                      length(digest::digest(mtcars)) == 1L,
                      identical(jsonlite::fromJSON('{"fixture":true}')$fixture, TRUE),
                      nrow(dplyr::filter(mtcars, cyl == 4)) == sum(mtcars$cyl == 4))
            if ("R.utils" %in% pkgs)
                stopifnot(R.utils::isAbsolutePath("/tmp"))
        }
    }
    cache_dir <- renv::paths$cache()
    files <- list.files(cache_dir, recursive = TRUE, full.names = TRUE)
    descriptions <- files[basename(files) == "DESCRIPTION"]
    cached <- sort(unique(vapply(descriptions, function(path) {
        paste(read.dcf(path, fields = c("Package", "Version"))[1L, ], collapse = "@")
    }, "")))
    installed <- vapply(pkgs, function(p) {
        path <- file.path(library, p, "DESCRIPTION")
        if (file.exists(path)) read.dcf(path, fields = "Version")[1L, 1L] else NA_character_
    }, "")
    ids <- sub("@.*$", "", cached)
    base_packages <- rownames(utils::installed.packages(lib.loc = .Library, priority = c("base", "recommended")))
    compatible <- vapply(pkgs[!is.na(installed)], renv_cache_dependencies_ok, FALSE,
                         lib = library, allowed = pkgs, base_packages = base_packages)
    if (mode == "relaxed" && "dcBlockedBoth" %in% names(compatible))
        stopifnot(sum(!compatible) == if (skip_incompatible) 0L else 4L, sum(result == "exact") == 11L)
    exact_cached <- paste(pkgs, versions, sep = "@") %in% cached
    cat("BENCH inventory: cache_ids=", length(intersect(ids, pkgs)), "; cache_exact=",
        sum(exact_cached), "; cache_substituted=", sum(!exact_cached & pkgs %in% ids),
        "; cache_missing=", sum(!pkgs %in% ids), "; extra_variants=",
        paste(setdiff(cached[ids %in% pkgs[exact_cached]], paste(pkgs, versions, sep = "@")), collapse = ","),
        "; installed=", sum(!is.na(installed)), "; installed_exact=", sum(installed == versions, na.rm = TRUE),
        "; loadable=", if (mode == "prewarm") 0L else sum(result == "exact" | startsWith(result, "different@")),
        "; incompatible=", sum(!compatible, na.rm = TRUE), "; unverified_dependencies=", sum(is.na(compatible)),
        "; substituted=", sum(installed != versions, na.rm = TRUE), "; missing=", sum(is.na(installed)), "\n", sep = "")
    cat("BENCH result: ", paste(names(result), result, sep = "=", collapse = ","),
        "; cached=", paste(cached, collapse = ","), "; cache_bytes=", sum(file.size(files), na.rm = TRUE),
        "; workers=", workers, "; seconds=", elapsed, "\n", sep = "")
}

staged_only <- identical(args, "--staged-only")
cran_warm <- identical(args, "--cran-warm")
cran_cold <- identical(args, "--cran-cold")
objectives <- identical(args, "--objectives")
if (length(args) && !staged_only && !cran_warm && !cran_cold && !objectives) {
    script <- args[[3L]]
    measure(args[[1L]], args[[2L]], as.integer(args[[4L]]))
    quit()
}

stopifnot(.Platform$OS.type == "unix", requireNamespace("renv", quietly = TRUE),
          requireNamespace("pak", quietly = TRUE))
script <- normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(), value = TRUE)))
workspace <- tempfile("renv-conflicts-", tmpdir = Sys.getenv("RENV_BENCH_WORKDIR", tempdir()))
stopifnot(dir.create(workspace, mode = "0700"))
setwd(workspace)
source(file.path(dirname(script), "..", "_global", "renv-cache-recovery", "fixture.R"))
if (!cran_warm && !cran_cold)
    cases <- conflict_fixture(workspace, wide = !staged_only)
modes <- c("native", "pak", "bisect", "staged")
has_renvvv <- requireNamespace("renvvv", quietly = TRUE)
if (has_renvvv)
    modes <- c(modes, "renvvv")
if (staged_only)
    modes <- "staged"
cat(R.version.string, "; renv ", as.character(packageVersion("renv")), "; pak ",
    as.character(packageVersion("pak")), "; renvvv ",
    if (has_renvvv) as.character(packageVersion("renvvv")) else "unavailable (skipped)", "\n", sep = "")
source(file.path(dirname(script), "..", "..", "src", "renv-cache", "scripts", "recovery.R"))
source(file.path(dirname(script), "..", "..", "src", "renv-cache", "scripts", "pak.R"))

run <- function(case, lock, mode, cache = file.path(workspace, paste(case, mode, "cache", sep = "-")),
                seed = NULL, workers = 1L) {
    name <- paste(case, mode, sep = "-")
    project <- file.path(workspace, name)
    stopifnot(dir.create(project))
    setwd(project)
    renv::lockfile_write(lock, "renv.lock")
    if (!is.null(seed))
        stopifnot(file.copy(seed, ".", recursive = TRUE), file.create("seeded"))
    cat("\n== ", name, " ==\n", sep = "")
    output <- suppressWarnings(system2(rscript, c("--vanilla", shQuote(script), mode, shQuote(cache),
                                                 shQuote(script), workers), stdout = TRUE, stderr = TRUE))
    exit_status <- attr(output, "status")
    output <- strsplit(paste(output, collapse = "\n"), "[\r\n]+")[[1L]]
    cat(output, sep = "\n")
    stopifnot(is.null(exit_status))
    pak_calls <- sum(startsWith(output, "BENCH pak:"))
    cat("BENCH call counts: restore=", sum(startsWith(output, "BENCH restore:")),
        "; pak=", pak_calls, "\n", sep = "")
    downloads <- grep("Successfully downloaded [0-9]+ package", output, value = TRUE)
    acquired <- sum(grepl("✔ Got ", output, fixed = TRUE)) +
        sum(as.integer(sub(".*Successfully downloaded ([0-9]+) package.*", "\\1", downloads)))
    built <- sum(grepl("✔ Built |\\[built from source in", output))
    cat("BENCH reported payloads: downloads=", acquired, "; successful_source_builds=", built, "\n", sep = "")
    if (case == "cran" && mode == "mostly-staged") {
        events <- grep("✔ (Got|Built) ", output, value = TRUE)
        touched <- sub(".*✔ (Got|Built) ([^ ]+) .*", "\\2", events)
        stopifnot(pak_calls == 1L, acquired == 2L, built <= 2L,
                  setequal(touched, c("R.utils", "testthat")))
    }
    batches <- grep("^\\[INFO\\] Recovery pak: ", output, value = TRUE)
    requests <- strsplit(sub("^\\[INFO\\] Recovery pak: ", "", batches), ", ", fixed = TRUE)
    stopifnot(!anyDuplicated(vapply(requests, function(pkgs) paste(sort(pkgs), collapse = ","), "")))
    stopifnot(!anyDuplicated(grep("^\\[INFO\\] Relaxed (pak|native renv): ", output, value = TRUE)))
    if (mode == "staged")
        stopifnot(pak_calls <= 15L, case != "consistent" || pak_calls == 1L)
    if (case == "split") {
        if (mode == "prewarm-no-split") {
            stopifnot(length(batches) == 1L)
        } else {
            stopifnot(length(batches) == 11L,
                      all(paste0("[INFO] Recovery pak: ", c("dcAMissing", "dcNMissing")) %in% batches),
                      all(grepl("dcDep", batches[grepl("dcRight", batches, fixed = TRUE)], fixed = TRUE)))
        }
    }
    if (case == "shared" && mode == "staged") {
        native <- grep("^\\[INFO\\] Recovery native renv: ", output, value = TRUE)
        stopifnot(identical(native, "[INFO] Recovery native renv: dcLeft, dcDep"),
                  "[INFO] Pak metadata contradicts locked dependencies for: dcLeft" %in% output,
                  length(batches) == 2L, !"dcLeft" %in% requests[[2L]],
                  all(sprintf("dcShare%02d", seq_len(8L)) %in% requests[[2L]]),
                  all(grepl("dcDep", batches, fixed = TRUE)))
    }
    if (case == "multiple" && mode == "staged") {
        published <- grep("^\\[INFO\\] Published after pak: ", output, value = TRUE)
        accepted <- c("dcDep", "dcOther", "dcGoodBoth", sprintf("dcShare%02d", seq_len(8L)))
        stopifnot(length(requests) == 2L,
                  setequal(requests[[2L]], accepted), length(published) == 1L,
                  setequal(strsplit(sub("^\\[INFO\\] Published after pak: ", "", published), ", ")[[1L]], accepted),
                  !any(startsWith(output, "[INFO] Published after native renv:")))
    }
    if (case == "multiple" && mode == "bisect")
        stopifnot(sum(output == "[INFO] No pak metadata hint available; using bounded bisection.") == 1L)
    if (mode == "offline-staged")
        stopifnot(pak_calls == 0L)
    result <- grep("BENCH result:", output, fixed = TRUE, value = TRUE)
    stopifnot(length(result) == 1L)
    attr(result, "attempts") <- grep("^\\[INFO\\] (Recovery|Relaxed) (pak|native renv): ", output, value = TRUE)
    result
}

if (objectives) {
    for (case in c("multiple", "variants", "unavailable")) {
        warm <- run(case, cases[[case]], "prewarm")
        native_warm <- run(case, cases[[case]], "native-prewarm")
        runtime <- run(case, cases[[case]], "relaxed")
        if (case == "unavailable") {
            stopifnot(all(grepl("dcABefore=substituted@1.0.0", c(warm, native_warm), fixed = TRUE)),
                      grepl("dcABefore=different@1.0.0", runtime, fixed = TRUE))
        } else {
            identities <- if (case == "multiple") 12L else 15L
            stopifnot(all(lengths(regmatches(c(warm, native_warm), gregexpr("=exact", c(warm, native_warm), fixed = TRUE))) == identities),
                      lengths(regmatches(runtime, gregexpr("=missing", runtime, fixed = TRUE))) == 15L - identities,
                      grepl("dcDep@1.0.0,dcDep@2.0.0", warm, fixed = TRUE))
            for (policy in c("prewarm", "relaxed")) {
                comparison <- run(case, cases[[case]], paste0("bisect-", policy))
                reference <- if (policy == "prewarm") warm else runtime
                stopifnot(identical(sub("; cached=.*", "", as.character(comparison)), sub("; cached=.*", "", as.character(reference))))
            }
            # The publication policy must not change what is attempted or cached when work remains.
            skip <- run(case, cases[[case]], "relaxed-skip")
            inventory <- function(x) sub("^.*; cached=([^;]*);.*$", "\\1", as.character(x))
            stopifnot(identical(inventory(skip), inventory(runtime)),
                      identical(attr(skip, "attempts"), attr(runtime, "attempts")),
                      lengths(regmatches(skip, gregexpr("=exact", skip, fixed = TRUE))) == 11L)
            cat("BENCH skip-incompatible: same cache inventory and ", length(attr(skip, "attempts")),
                " attempts as permissive relaxed\n", sep = "")
            if (case == "variants") {
                exact <- run(case, cases[[case]], "staged")
                stopifnot(lengths(regmatches(exact, gregexpr("=exact", exact, fixed = TRUE))) == 11L)
            }
        }
    }
    quit()
}

if (cran_warm || cran_cold) {
    stopifnot(renv_cache_pak_cache_supported())
    repository <- "https://packagemanager.posit.co/cran/2026-11-24"
    db <- utils::available.packages(repos = repository, type = "source")
    roots <- c("ggplot2", "R.utils", "digest", "jsonlite", "dplyr", "knitr", "htmltools", "testthat")
    hard <- c("Depends", "Imports", "LinkingTo")
    base <- rownames(utils::installed.packages(lib.loc = .Library, priority = c("base", "recommended")))
    packages <- roots
    repeat {
        deps <- tools::package_dependencies(packages, db = db, which = hard)
        needed <- union(packages, setdiff(unlist(deps), base))
        if (identical(packages, needed))
            break
        packages <- needed
    }
    stopifnot(length(packages) >= 50L, all(packages %in% rownames(db)), cran_cold || has_renvvv)
    records <- setNames(lapply(packages, function(pkg)
        list(Package = pkg, Version = db[pkg, "Version"], Source = "Repository",
             Repository = "CRAN", Requirements = deps[[pkg]])), packages)
    lock <- list(R = list(Version = as.character(getRversion()), Repositories = c(CRAN = repository)),
                 Packages = records)
    if (cran_cold) {
        for (workers in c(1L, 4L))
            for (mode in c("native", "pak"))
                invisible(run(paste0("cran-", workers), lock, paste0("cold-", mode), workers = workers))
        quit()
    }
    cache <- file.path(workspace, "cran-cache")
    cold <- c("R.utils", "testthat")
    stopifnot(!any(unlist(deps[setdiff(packages, cold)]) %in% cold))
    partial <- lock
    partial$Packages <- records[setdiff(packages, cold)]
    warmed <- run("cran", partial, "cran-prewarm", cache)
    stopifnot(!grepl("=missing|=unusable|=different@|=unverified", warmed))
    invisible(run("cran", partial, "offline-staged", cache))
    before <- tools::md5sum(list.files(cache, recursive = TRUE, full.names = TRUE))
    Sys.setenv(RENV_BENCH_SHARED_CACHE = cache)
    for (mode in c("staged", "source-only", "bisect", "native", "renvvv", "relaxed"))
        invisible(run("cran", lock, paste0("mostly-", mode)))
    stopifnot(identical(before, tools::md5sum(list.files(cache, recursive = TRUE, full.names = TRUE))))
    quit()
}

unsupported <- cases$consistent
unsupported$Packages$dcRight$Source <- "GitHub"
stopifnot(!renv_cache_repository_lock(unsupported), !renv_cache_repository_lock(cases$legacy_build),
          renv_cache_repository_lock(cases$project_pak))
renv::lockfile_write(unsupported, "unsupported.lock")
error <- tryCatch(renv_cache_recover("unsupported.lock"), error = identity)
stopifnot(inherits(error, "error"), grepl("locked dependencies: dcRight", conditionMessage(error)))
unsupported <- cases$consistent
unsupported$Packages$dcRight$RemotePkgRef <- "dcRight@9.0.0"
stopifnot(!renv_cache_repository_lock(unsupported))
renv::lockfile_write(unsupported, "unsupported.lock")
error <- tryCatch(renv_cache_recover("unsupported.lock"), error = identity)
stopifnot(inherits(error, "error"), grepl("locked dependencies: dcRight", conditionMessage(error)))
stopifnot(!renv_cache_package_error(simpleError("failed to create project lock"), FALSE, "dcRight"),
          !renv_cache_package_error(simpleError("cannot start pak subprocess"), TRUE, "dcRight"))
publication <- file.path(workspace, "publication")
stopifnot(dir.create(publication))
paths <- file.path(publication, c("stage-dependency", "stage-dependent", "preexisting"))
stopifnot(all(file.create(paths)))
dest <- file.path(publication, c("dependency", "dependent"))
error <- tryCatch(renv_cache_publish(paths[1:2], dest, function(from, to) {
    if (to == dest[[2L]])
        return(FALSE)
    file.rename(from, to)
}), error = identity)
stopifnot(inherits(error, "error"), !any(file.exists(dest)), all(file.exists(paths[2:3])))

cache_aware <- renv_cache_pak_cache_supported()
if (cache_aware && !staged_only) {
    for (mode in c("staged", "bisect", "native", "prewarm")) {
        result <- run("shared", cases$shared, mode)
        stopifnot(lengths(regmatches(result, gregexpr("=exact", result, fixed = TRUE))) ==
                  if (mode == "prewarm") 10L else 9L)
    }
    for (mode in intersect(c("staged", "bisect", "native", "renvvv"), modes)) {
        result <- run("multiple", cases$multiple, mode)
        stopifnot(lengths(regmatches(result, gregexpr("=exact", result, fixed = TRUE))) == 11L,
                  all(vapply(c("dcLeft", "dcOverlap", "dcOtherBad", "dcBlockedBoth"), function(pkg)
                      !grepl(paste0(pkg, "=exact"), result, fixed = TRUE), FALSE)))
    }
    for (mode in c("prewarm", "prewarm-no-split")) {
        result <- run("split", cases$split, mode)
        stopifnot(lengths(regmatches(result, gregexpr("=missing", result, fixed = TRUE))) == 2L,
                  lengths(regmatches(result, gregexpr("=exact", result, fixed = TRUE))) == 7L,
                  all(vapply(c("dcAMissing", "dcNMissing"), function(pkg)
                      grepl(paste0(pkg, "=missing"), result, fixed = TRUE), FALSE)))
    }
}

for (case in c("consistent", "stale_pin", "incompatible", "failures"))
    for (mode in modes) {
        result <- run(case, cases[[case]], mode)
        if (case == "consistent")
            stopifnot(!grepl("=missing|=unusable|=different@", result))
        if (mode %in% c("bisect", "staged"))
            stopifnot(grepl("dcABefore=exact", result), grepl("dcZAfter=exact", result))
        if (mode == "staged") {
            if (case == "stale_pin")
                stopifnot(grepl("dcDep=exact", result), grepl("dcRight=missing", result))
            if (case == "incompatible")
                stopifnot(grepl("dcDep=exact", result), grepl("dcRight=exact", result),
                          grepl("dcLeft=missing", result))
            if (case == "failures")
                stopifnot(all(vapply(c("dcBlocked", "dcBroken", "dcMissing"), function(pkg)
                    grepl(paste0(pkg, "=missing"), result), FALSE)))
        }
    }

shared_cache <- file.path(workspace, "shared-cache")
left <- cases$left
right <- cases$right
if (cache_aware) {
    for (pkg in c("dcLeft", "dcRight")) {
        warm <- if (pkg == "dcLeft") cases$build_left else cases$build_right
        result <- run(paste("warm", pkg, sep = "-"), warm, "prewarm", shared_cache)
        stopifnot(grepl("dcDep=exact", result), grepl(paste0(pkg, "=exact"), result),
                  grepl("dcMissing=missing", result))
    }
    stopifnot(grepl("dcDep@1.0.0,dcDep@2.0.0", result, fixed = TRUE))
    if (!staged_only) {
        result <- run("wide", cases$wide, "prewarm", shared_cache)
        stopifnot(grepl("dcTree12=exact", result), !grepl("=missing", result))
    }
} else {
    invisible(run("warm-left", left, "native", shared_cache))
    invisible(run("warm-right", right, "native", shared_cache))
}
stopifnot(file.rename(file.path(workspace, "repo"), file.path(workspace, "disabled-repo")))
offline <- if (cache_aware) "offline-staged" else "offline-native"
invisible(run("left", left, offline, shared_cache))
invisible(run("right", right, offline, shared_cache))
seed <- file.path(workspace, paste("left", offline, sep = "-"), "library")
result <- run("existing-library", cases$incompatible, "staged", shared_cache, seed)
stopifnot(grepl("dcABefore=exact", result), grepl("dcZAfter=exact", result))
if (cache_aware && !staged_only)
    invisible(run("wide", cases$wide, "offline-staged", shared_cache))
