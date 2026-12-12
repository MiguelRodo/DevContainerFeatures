#!/usr/bin/env bash
set -euo pipefail
test "$(id -u)" -ne 0
test ! -w /renv/cache
test ! -e /opt/native/repo/src/contrib/PACKAGES
cd "$(mktemp -d)"
cp /usr/local/share/renv-cache/lockfiles/remote_fixture_public_term_course/renv.lock .
Rscript --vanilla -e '
    expected <- renv::lockfile_read("/opt/native/expected.lock")
    actual <- renv::lockfile_read("renv.lock")
    stopifnot(setequal(names(expected[["Packages"]]), names(actual[["Packages"]])))'
sha256sum renv.lock > original.sha256

status=0
RENV_CONFIG_CONNECT_RETRY=0 renv-cache-restore > restore.log 2>&1 || status=$?
cat restore.log
test "$status" -eq 2
grep -Fq 'restore: partial; backend native' restore.log
grep -Fq 'dcBlocked=missing (blocked by dcMissing)' restore.log
for package in dcBroken dcMissing dcBlocked; do
    grep -Eq "Partial restore; unresolved: .*$package=missing" restore.log
done
sha256sum -c original.sha256
Rscript -e '
    for (package in c("dcABefore", "dcZAfter")) {
        path <- file.path(.libPaths()[1L], package)
        stopifnot(startsWith(normalizePath(path, mustWork = TRUE), "/renv/cache/"),
                  as.character(packageVersion(package)) == "1.0.0",
                  getExportedValue(package, "fixture")() == "1.0.0")
    }
    stopifnot(!any(file.exists(file.path(.libPaths()[1L], c("dcMissing", "dcBlocked", "dcBroken")))))'
echo "Native restore reused both independent packages offline and preserved the partial lockfile."
