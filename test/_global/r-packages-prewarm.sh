#!/usr/bin/env bash
set -euo pipefail
# Read-only second cache. Offline loading exercises both the R data and native library.
unset RENV_PATHS_CACHE
export http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9
if [[ -n ${1:-} ]]; then
    [[ $(renv3 --version) == "renv3 $1" ]]
    # shellcheck disable=SC2016
    renv3 doctor --json | Rscript --vanilla -e '
        library(renvvv)
        expected <- commandArgs(TRUE)[1L]
        doctor <- jsonlite::read_json("stdin", simplifyVector = TRUE)
        stopifnot(packageVersion("renvvv") == expected,
                  identical(doctor$versions$renvvv, expected),
                  length(doctor$cache) == 2L,
                  startsWith(doctor$cache[1L], "/r-packages/renv/cache/"),
                  startsWith(doctor$cache[2L], "/renv/cache/"))
    ' "$1"
else
    Rscript -e 'stopifnot(!length(find.package("renvvv", quiet = TRUE)))'
fi
Rscript -e '
    caches <- strsplit(Sys.getenv("RENV_PATHS_CACHE"), ":", fixed = TRUE)[[1L]]
    stopifnot(length(caches) == 2L, startsWith(caches[1L], "/r-packages/renv/cache/"),
              caches[2L] == "/renv/cache", !"renv" %in% loadedNamespaces())
    marker <- readLines("/usr/local/share/r-packages/baked-cache")
    stopifnot(startsWith(marker, "/renv/cache/"), readLines(marker) == "*")
    lib <- list.dirs(file.path(dirname(marker), "digest", "0.6.37"), recursive = FALSE)
    stopifnot(length(lib) == 1L)
    ns <- loadNamespace("digest", lib.loc = lib)
    stopifnot(getNamespaceVersion(ns) == "0.6.37", nchar(digest::digest(42)) == 32L,
              startsWith(getNamespaceInfo(ns, "path"), "/renv/cache/"))
'
RENV_PATHS_CACHE=/explicit:/second Rscript -e 'stopifnot(Sys.getenv("RENV_PATHS_CACHE") == "/explicit:/second")'
