# Run with Rscript --vanilla test/renv-cache/conflict-benchmark.R (Linux, R/renv/pak and a C compiler).
# Use the feature's provisioning renv and renvvv via R_LIBS for a release-relevant comparison.

rscript <- file.path(R.home("bin"), "Rscript")
args <- commandArgs(TRUE)
if (length(args) && args[[1L]] == "load") {
    .libPaths(args[[2L]], include.site = FALSE)
    pkg <- args[[3L]]
    stopifnot(as.character(packageVersion(pkg, lib.loc = args[[2L]])) == args[[4L]])
    loadNamespace(pkg, lib.loc = args[[2L]])
    if (startsWith(pkg, "dc"))
        stopifnot(identical(getExportedValue(pkg, "fixture")(), args[[4L]]))
    quit()
}

measure <- function(mode, cache) {
    online <- identical(mode, "cran-prewarm")
    split_depth <- if (mode == "prewarm-no-split") 0L else 3L
    if (online || mode == "prewarm-no-split")
        mode <- "prewarm"
    tools_library <- .libPaths()
    loadNamespace("renv")
    loadNamespace("pak")
    if (mode == "renvvv")
        loadNamespace("renvvv")
    Sys.setenv(RENV_PATHS_ROOT = file.path(getwd(), "state"), RENV_PATHS_CACHE = cache,
               RENV_PATHS_LIBRARY = file.path(getwd(), "library"), RENV_CONFIG_PPM_ENABLED = "FALSE",
               RENV_CONFIG_SANDBOX_ENABLED = "FALSE", RENV_CONFIG_SYNCHRONIZED_CHECK = "FALSE",
               RENV_CONFIG_SYSREQS_CHECK = "FALSE", RENV_CONFIG_PAK_ENABLED = "FALSE",
               PKG_METADATA_CACHE_DIR = file.path(getwd(), "pak-metadata"),
               PKG_PACKAGE_CACHE_DIR = file.path(getwd(), "pak-downloads"),
               PKG_PLATFORMS = "source", PKG_USE_BIOCONDUCTOR = "false",
               PKG_SYSREQS = "false", PKG_SYSREQS_DB_UPDATE = "false", PKG_HTTP_RETRY = "false")
    Sys.setenv(TERM = "dumb")
    if (!online) {
        proxy <- "http://127.0.0.1:9"
        Sys.setenv(http_proxy = proxy, https_proxy = proxy, HTTP_PROXY = proxy,
                   HTTPS_PROXY = proxy, ALL_PROXY = proxy, no_proxy = "", NO_PROXY = "")
    }
    offline <- startsWith(mode, "offline-")
    if (offline)
        mode <- sub("^offline-", "", mode)
    options(Ncpus = 1L, timeout = if (online) 120L else 5L, renv.consent = TRUE)
    renv::load(project = getwd(), quiet = TRUE)
    .libPaths(c(.libPaths(), tools_library))
    lock <- renv::lockfile_read("renv.lock")
    pkgs <- names(lock$Packages)
    versions <- vapply(lock$Packages, `[[`, "", "Version")
    library <- .libPaths()[1L]
    before <- tools::md5sum("renv.lock")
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
            if (!identical(actual, versions[[pkg]]))
                return(paste0("different@", actual))
            output <- suppressWarnings(system2(rscript, c("--vanilla", shQuote(script), "load",
                                                           shQuote(lib), pkg, versions[[pkg]]),
                                               stdout = TRUE, stderr = TRUE))
            if (is.null(attr(output, "status"))) "exact" else "unusable"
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
            tryCatch(renvvv::renvvv_restore(prefer_binaries = FALSE, ncpus = 1L,
                                             args_restore = list(strict = TRUE, retry = FALSE)), error = report_error)
        } else if (mode %in% c("staged", "bisect", "prewarm")) {
            source(file.path(dirname(script), "..", "..", "src", "renv-cache", "scripts", "recovery.R"), local = TRUE)
            # Control arm: same staging, split limit, cache and fallback; change only the hint.
            if (mode == "bisect")
                renv_cache_pak_conflicts <- function(...) character()
            recovery <- if (mode == "prewarm") renv_cache_prewarm("renv.lock", split_depth = split_depth) else
                renv_cache_recover("renv.lock")
        } else {
            restore(mode != "native")
        }
    })[["elapsed"]]
    if (mode == "pak" && !offline) {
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
    if (mode %in% c("staged", "bisect"))
        stopifnot(identical(result, recovery), !file.exists(file.path(library, ".renv-cache-recovery")),
                  identical(Sys.getenv("RENV_CONFIG_PAK_ENABLED"), "FALSE"))
    if (file.exists("seeded")) {
        for (package in c("dcDep", "dcLeft"))
            stopifnot(system2(rscript, c("--vanilla", shQuote(script), "load",
                                         shQuote(library), package, "1.0.0")) == 0L)
        stopifnot(result[["dcDep"]] == "different@1.0.0", result[["dcRight"]] == "missing")
    }
    if (offline) {
        stopifnot(all(result == "exact"))
        installed <- normalizePath(file.path(library, pkgs), mustWork = TRUE)
        stopifnot(all(startsWith(installed, paste0(normalizePath(cache, mustWork = TRUE), "/"))))
        if ("ggplot2" %in% pkgs) {
            .libPaths(library, include.site = FALSE)
            plot <- ggplot2::ggplot(mtcars, ggplot2::aes(mpg, disp)) + ggplot2::geom_point()
            stopifnot(nrow(ggplot2::ggplot_build(plot)$data[[1L]]) == nrow(mtcars),
                      length(digest::digest(mtcars)) == 1L,
                      identical(jsonlite::fromJSON('{"fixture":true}')$fixture, TRUE),
                      R.utils::isAbsolutePath("/tmp"))
        }
    }
    cache_dir <- renv::paths$cache()
    files <- list.files(cache_dir, recursive = TRUE, full.names = TRUE)
    descriptions <- files[basename(files) == "DESCRIPTION"]
    cached <- sort(unique(vapply(descriptions, function(path) {
        paste(read.dcf(path, fields = c("Package", "Version"))[1L, ], collapse = "@")
    }, "")))
    cat("BENCH result: ", paste(names(result), result, sep = "=", collapse = ","),
        "; cached=", paste(cached, collapse = ","), "; cache_bytes=", sum(file.size(files), na.rm = TRUE),
        "; seconds=", elapsed, "\n", sep = "")
}

staged_only <- identical(args, "--staged-only")
cran_warm <- identical(args, "--cran-warm")
if (length(args) && !staged_only && !cran_warm) {
    script <- args[[3L]]
    measure(args[[1L]], args[[2L]])
    quit()
}

stopifnot(.Platform$OS.type == "unix", requireNamespace("renv", quietly = TRUE),
          requireNamespace("pak", quietly = TRUE))
script <- normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(), value = TRUE)))
workspace <- tempfile("renv-conflicts-")
dir.create(workspace, mode = "0700")
setwd(workspace)
source(file.path(dirname(script), "..", "_global", "renv-cache-recovery", "fixture.R"))
if (!cran_warm)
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
                seed = NULL) {
    name <- paste(case, mode, sep = "-")
    project <- file.path(workspace, name)
    stopifnot(dir.create(project))
    setwd(project)
    renv::lockfile_write(lock, "renv.lock")
    if (!is.null(seed))
        stopifnot(file.copy(seed, ".", recursive = TRUE), file.create("seeded"))
    cat("\n== ", name, " ==\n", sep = "")
    output <- suppressWarnings(system2(rscript, c("--vanilla", shQuote(script), mode, shQuote(cache),
                                                 shQuote(script)), stdout = TRUE, stderr = TRUE))
    exit_status <- attr(output, "status")
    output <- strsplit(paste(output, collapse = "\n"), "[\r\n]+")[[1L]]
    cat(output, sep = "\n")
    stopifnot(is.null(exit_status))
    pak_calls <- sum(startsWith(output, "BENCH pak:"))
    cat("BENCH call counts: restore=", sum(startsWith(output, "BENCH restore:")),
        "; pak=", pak_calls, "\n", sep = "")
    batches <- grep("^\\[INFO\\] Recovery pak: ", output, value = TRUE)
    requests <- strsplit(sub("^\\[INFO\\] Recovery pak: ", "", batches), ", ", fixed = TRUE)
    stopifnot(!anyDuplicated(vapply(requests, function(pkgs) paste(sort(pkgs), collapse = ","), "")))
    if (mode %in% c("staged", "prewarm"))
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
    if (case == "shared" && mode %in% c("staged", "prewarm")) {
        native <- grep("^\\[INFO\\] Recovery native renv: ", output, value = TRUE)
        stopifnot(identical(native, "[INFO] Recovery native renv: dcLeft, dcDep"),
                  "[INFO] Pak reported locked dependency conflicts for: dcLeft" %in% output,
                  length(batches) == 2L, !"dcLeft" %in% requests[[2L]],
                  all(sprintf("dcShare%02d", seq_len(8L)) %in% requests[[2L]]),
                  all(grepl("dcDep", batches, fixed = TRUE)))
    }
    if (mode == "offline-staged")
        stopifnot(pak_calls == 0L)
    result <- grep("BENCH result:", output, fixed = TRUE, value = TRUE)
    stopifnot(length(result) == 1L)
    result
}

if (cran_warm) {
    stopifnot(renv_cache_pak_cache_supported())
    repository <- "https://packagemanager.posit.co/cran/2026-11-24"
    db <- utils::available.packages(repos = repository, type = "source")
    roots <- c("ggplot2", "R.utils", "digest", "jsonlite")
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
    stopifnot(length(packages) >= 16L, all(packages %in% rownames(db)))
    records <- setNames(lapply(packages, function(pkg)
        list(Package = pkg, Version = db[pkg, "Version"], Source = "Repository",
             Repository = "CRAN", Requirements = deps[[pkg]])), packages)
    lock <- list(R = list(Version = as.character(getRversion()), Repositories = c(CRAN = repository)),
                 Packages = records)
    cache <- file.path(workspace, "cran-cache")
    warmed <- run("cran", lock, "cran-prewarm", cache)
    stopifnot(!grepl("=missing|=unusable|=different@|=unverified", warmed))
    invisible(run("cran", lock, "offline-staged", cache))
    quit()
}

unsupported <- cases$consistent
unsupported$Packages$dcRight$Source <- "GitHub"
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
        stopifnot(grepl("dcLeft=missing", result, fixed = TRUE),
                  lengths(regmatches(result, gregexpr("=exact", result, fixed = TRUE))) == 9L)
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
