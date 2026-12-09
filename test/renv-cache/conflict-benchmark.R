# Run with Rscript --vanilla test/renv-cache/conflict-benchmark.R (Linux, R/renv/pak and a C compiler).
# Use the feature's provisioning renv and renvvv via R_LIBS for a release-relevant comparison.

rscript <- file.path(R.home("bin"), "Rscript")
args <- commandArgs(TRUE)
if (length(args) && args[[1L]] == "load") {
    .libPaths(args[[2L]], include.site = FALSE)
    pkg <- args[[3L]]
    stopifnot(as.character(packageVersion(pkg, lib.loc = args[[2L]])) == args[[4L]])
    stopifnot(identical(getExportedValue(pkg, "fixture")(), args[[4L]]))
    quit()
}

measure <- function(mode, cache) {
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
    proxy <- "http://127.0.0.1:9"
    Sys.setenv(TERM = "dumb", http_proxy = proxy, https_proxy = proxy, HTTP_PROXY = proxy,
               HTTPS_PROXY = proxy, ALL_PROXY = proxy, no_proxy = "", NO_PROXY = "")
    offline <- startsWith(mode, "offline-")
    if (offline)
        mode <- sub("^offline-", "", mode)
    options(Ncpus = 1L, timeout = 5, renv.consent = TRUE)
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
    components <- function(roots) {
        groups <- list()
        for (pkg in roots) {
            closure <- resolve(pkg)
            overlap <- vapply(groups, function(group) any(group %in% closure), FALSE)
            groups <- c(groups[!overlap], list(unique(c(unlist(groups[overlap]), closure))))
        }
        groups
    }
    elapsed <- system.time({
        if (mode == "renvvv") {
            tryCatch(renvvv::renvvv_restore(prefer_binaries = FALSE, ncpus = 1L,
                                             args_restore = list(strict = TRUE, retry = FALSE)), error = report_error)
        } else if (mode == "staged") {
            source(file.path(dirname(script), "..", "..", "src", "renv-cache", "scripts", "recovery.R"))
            recovery <- renv_cache_recover("renv.lock")
        } else if (!restore(mode != "native") && mode == "hybrid") {
            # Test-only oracle: these synthetic lockfiles have complete hard dependency records.
            # Merge overlapping closures and retry each independent component at most once per backend.
            groups <- components(pkgs)
            for (group in groups) {
                if (all(status(group) == "exact"))
                    next
                if (length(groups) > 1L)
                    restore(TRUE, group)
                if (any(status(group) != "exact"))
                    restore(FALSE, group)
            }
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
    if (mode == "staged")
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
if (length(args) && !staged_only) {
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
contrib <- file.path(workspace, "repo", "src", "contrib")
archive <- file.path(contrib, "Archive", "dcDep")
dir.create(archive, recursive = TRUE)
repo <- paste0("file://", file.path(workspace, "repo"))

make_package <- function(name, version = "1.0.0", imports = NULL, c_body = NULL, directory = contrib) {
    dir.create(file.path(name, "R"), recursive = TRUE, showWarnings = FALSE)
    writeLines(c(paste("Package:", name), paste("Version:", version),
                 "Title: Test Fixture", "Description: Synthetic provisioning fixture.",
                 "Author: Fixture Author", "Maintainer: Fixture Author <fixture@example.invalid>",
                 "License: CC0", if (!is.null(imports)) paste("Imports:", imports)),
               file.path(name, "DESCRIPTION"))
    dep <- sub(" .*", "", imports)
    writeLines(c("export(fixture)", if (length(dep)) paste0("import(", dep, ")"),
                 if (!is.null(c_body)) paste0("useDynLib(", name, ")")), file.path(name, "NAMESPACE"))
    body <- if (!is.null(c_body)) '.Call("fixture_version")' else
        if (length(dep)) sprintf('{ %s::fixture(); "%s" }', dep, version) else shQuote(version)
    writeLines(paste("fixture <- function()", body), file.path(name, "R", "fixture.R"))
    if (!is.null(c_body)) {
        dir.create(file.path(name, "src"), showWarnings = FALSE)
        writeLines(c("#include <Rinternals.h>", c_body), file.path(name, "src", "fixture.c"))
    }
    stopifnot(system2(file.path(R.home("bin"), "R"), c("CMD", "build", "--no-build-vignettes", name),
                      stdout = FALSE, stderr = FALSE) == 0L)
    tarball <- paste0(name, "_", version, ".tar.gz")
    stopifnot(file.rename(tarball, file.path(directory, tarball)))
}

for (v in c("1.0.0", "2.0.0"))
    make_package("dcDep", v, c_body = sprintf('SEXP fixture_version(void) { return mkString("%s"); }', v),
                 directory = if (v == "1.0.0") archive else contrib)
make_package("dcABefore")
make_package("dcZAfter")
make_package("dcLeft", imports = "dcDep (== 1.0.0)")
make_package("dcRight", imports = "dcDep (== 2.0.0)")
make_package("dcBlocked", imports = "dcMissing")
make_package("dcBroken", c_body = '#error "intentional fixture compilation failure"')
tools::write_PACKAGES(contrib)

lockfile <- function(pkgs, dep_version = "2.0.0") {
    records <- setNames(lapply(pkgs, function(pkg) {
        requires <- switch(pkg, dcLeft = "dcDep", dcRight = "dcDep", dcBlocked = "dcMissing", "R")
        list(Package = pkg, Version = if (pkg == "dcDep") dep_version else "1.0.0",
             Source = "Repository", Repository = "CRAN", Requirements = requires)
    }), pkgs)
    list(R = list(Version = as.character(getRversion()), Repositories = c(CRAN = repo)), Packages = records)
}
cases <- list(consistent = lockfile(c("dcABefore", "dcDep", "dcRight", "dcZAfter")),
              stale_pin = lockfile(c("dcABefore", "dcDep", "dcRight", "dcZAfter"), "1.0.0"),
              incompatible = lockfile(c("dcABefore", "dcDep", "dcLeft", "dcRight", "dcZAfter")),
              failures = lockfile(c("dcABefore", "dcMissing", "dcBlocked", "dcBroken", "dcZAfter")))
modes <- c("native", "pak", "hybrid", "staged")
has_renvvv <- requireNamespace("renvvv", quietly = TRUE)
if (has_renvvv)
    modes <- c(modes, "renvvv")
if (staged_only)
    modes <- "staged"
cat(R.version.string, "; renv ", as.character(packageVersion("renv")), "; pak ",
    as.character(packageVersion("pak")), "; renvvv ",
    if (has_renvvv) as.character(packageVersion("renvvv")) else "unavailable (skipped)", "\n", sep = "")
source(file.path(dirname(script), "..", "..", "src", "renv-cache", "scripts", "recovery.R"))
unsupported <- cases$consistent
unsupported$Packages$dcRight$Source <- "GitHub"
renv::lockfile_write(unsupported, "unsupported.lock")
error <- tryCatch(renv_cache_recover("unsupported.lock"), error = identity)
stopifnot(inherits(error, "error"), grepl("locked dependencies: dcRight", conditionMessage(error)))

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
    if (mode == "staged")
        stopifnot(pak_calls <= 3L, case != "consistent" || pak_calls == 1L)
    result <- grep("BENCH result:", output, fixed = TRUE, value = TRUE)
    stopifnot(length(result) == 1L)
    result
}

for (case in names(cases))
    for (mode in modes) {
        result <- run(case, cases[[case]], mode)
        if (case == "consistent")
            stopifnot(!grepl("=missing|=unusable|=different@", result))
        if (mode %in% c("hybrid", "staged"))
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
left <- lockfile(c("dcDep", "dcLeft"), "1.0.0")
right <- lockfile(c("dcDep", "dcRight"))
invisible(run("warm-left", left, "native", shared_cache))
invisible(run("warm-right", right, "native", shared_cache))
seed <- file.path(workspace, "warm-left-native", "library")
result <- run("existing-library", cases$incompatible, "staged", shared_cache, seed)
stopifnot(grepl("dcABefore=exact", result), grepl("dcZAfter=exact", result))
stopifnot(file.rename(file.path(workspace, "repo"), file.path(workspace, "disabled-repo")))
invisible(run("left", left, "offline-native", shared_cache))
invisible(run("right", right, "offline-native", shared_cache))
