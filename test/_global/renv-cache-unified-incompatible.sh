#!/bin/bash
set -e
source dev-container-features-test-lib

check "input lockfile hashes match" sha256sum -c /opt/unification-auto/input.sha256
check "the source repository is masked" test ! -e /opt/unification-auto/repo/src/contrib/PACKAGES
check "auto skips the incompatible unified snapshot" test ! -e /usr/local/share/renv-cache/lockfiles/_unified
check "both inputs, the extra and the existing entry load from the baked cache" Rscript -e '
    cache <- grep("^/renv/cache/", renv::paths$cache(), value = TRUE)
    for (package in c("dcAutoFirst", "dcAutoSecond", "dcAutoExtra", "dcAutoOrphan")) {
        path <- Sys.glob(file.path(cache, package, "1.0.0", "*", package))
        stopifnot(length(path) == 1L)
        ns <- loadNamespace(package, lib.loc = dirname(path))
        stopifnot(as.character(getNamespaceVersion(ns)) == "1.0.0",
                  getExportedValue(ns, "fixture_value")() == package)
    }
'

reportResults
