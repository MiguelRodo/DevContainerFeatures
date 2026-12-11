#!/bin/bash
set -e
source dev-container-features-test-lib

work="$(mktemp -d /tmp/renv-unified-build.XXXXXX)"
trap 'cd /; rm -rf -- "$work"' EXIT
cd "$work"

# CI covers keep-one with update. The same fixture also supports local policy comparisons.
purge=${RENV_CACHE_FIXTURE_PURGE:-keep-one}
update=${RENV_CACHE_FIXTURE_UPDATE:-true}
unified=/usr/local/share/renv-cache/lockfiles/_unified

check "input lockfile bytes are unchanged" sha256sum -c /opt/unified-fixture/input.sha256
check "the source repository is masked at runtime" bash -c 'test ! -e /opt/unified-fixture/repo/src/contrib/PACKAGES'
check "export the pre-update unified lockfile" renv-cache-copy-lockfile restore.lock
check "the default export is the pre-update snapshot" cmp restore.lock "$unified/restore/renv.lock"

selected=restore
version=1.0.0
if [[ "$update" == true ]]; then
    check "export the updated unified lockfile" renv-cache-copy-lockfile --update update.lock
    check "the updated export is the update snapshot" cmp update.lock "$unified/update/renv.lock"
    selected=update
    version=2.0.0
else
    check "restore-only build produces no update lockfile" bash -c 'test ! -e "$1"' _ "$unified/update/renv.lock"
fi

check "both inputs and the extra retain their old pins in the pre-update snapshot" Rscript --vanilla -e '
    records <- renv::lockfile_read("restore.lock")$Packages
    stopifnot(setequal(names(records), c("dcUnifiedFirst", "dcUnifiedLast", "dcUnifiedExtra")),
              all(vapply(records, function(record) identical(record$Version, "1.0.0"), FALSE)))
'
if [[ "$update" == true ]]; then
    check "the unified update upgrades packages from both inputs and the extra" Rscript --vanilla -e '
        records <- renv::lockfile_read("update.lock")$Packages
        stopifnot(setequal(names(records), c("dcUnifiedFirst", "dcUnifiedLast", "dcUnifiedExtra")),
                  all(vapply(records, function(record) identical(record$Version, "2.0.0"), FALSE)))
    '
fi
check "the selected purge policy retains only the expected baked entries" Rscript -e '
    args <- commandArgs(TRUE)
    stopifnot(args[1L] %in% c("none", "keep-one", "keep-both"), args[2L] %in% c("true", "false"))
    updating <- args[2L] == "true"
    entries <- function(package, version) {
        cache <- grep("^/renv/cache/", renv::paths$cache(), value = TRUE)
        Sys.glob(file.path(cache, package, version, "*", package, "DESCRIPTION"))
    }
    for (package in c("dcUnifiedFirst", "dcUnifiedLast", "dcUnifiedExtra")) {
        stopifnot((length(entries(package, "1.0.0")) > 0L) == (!updating || args[1L] != "keep-one"),
                  (length(entries(package, "2.0.0")) > 0L) == updating)
    }
    stopifnot((length(entries("dcUnifiedOrphan", "1.0.0")) > 0L) == (args[1L] == "none"))
' "$purge" "$update"

cp "$selected.lock" renv.lock
check "restore the selected snapshot offline" renv-cache-restore --restore
check "all three packages load at their selected versions from the baked cache" Rscript -e '
    version <- commandArgs(TRUE)[1L]
    library <- .libPaths()[1L]
    for (package in c("dcUnifiedFirst", "dcUnifiedLast", "dcUnifiedExtra")) {
        pkg_path <- file.path(library, package)
        namespace <- loadNamespace(package, lib.loc = library)
        stopifnot(nzchar(Sys.readlink(pkg_path)),
                  startsWith(normalizePath(pkg_path, mustWork = TRUE), "/renv/cache/"),
                  as.character(getNamespaceVersion(namespace)) == version,
                  getExportedValue(namespace, "fixture_version")() == version)
    }
' "$version"
check "offline restore preserves the selected snapshot bytes" cmp renv.lock "$selected.lock"

reportResults
