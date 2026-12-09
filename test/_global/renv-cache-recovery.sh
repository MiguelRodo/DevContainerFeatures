#!/usr/bin/env bash
set -euo pipefail
source dev-container-features-test-lib

root="$(mktemp -d /tmp/renv-cache-recovery.XXXXXX)"
cleanup() {
    cd /
    find -P "$root" -type d ! -perm -u+w -exec chmod u+w -- {} +
    rm -rf -- "$root"
}
trap cleanup EXIT
fixture=/opt/recovery-fixture
check "recovery runs as a non-root user" test "$(id -u)" -ne 0
check "the build repository is unavailable at runtime" test ! -e "$fixture/repo/src/contrib/PACKAGES"

project() {
    mkdir -p "$root/$1"
    cd "$root/$1"
    cp "$fixture/$1.lock" renv.lock
    printf 'RENV_PATHS_ROOT=%s/state\nRENV_PATHS_LIBRARY=%s/library\nRENV_PATHS_CACHE=%s/cache:/renv/cache\n' \
        "$PWD" "$PWD" "$root" > .Renviron
    printf 'RENV_PATHS_SANDBOX=%s/sandbox\n' "$PWD" >> .Renviron
    cp renv.lock original.lock
}

recover() {
    renv-cache-restore --restore --pak --dev-renv --recover "$@"
}

project project_pak
recover
check "the locked project pak and its dependent work offline" Rscript --no-init-file -e '
    lib <- renv::paths$library()
    .libPaths(lib)
    stopifnot(pak::fixture() == "1.0.0", dcPakClient::fixture() == "1.0.0", dcPakIndependent::fixture() == "1.0.0",
              startsWith(normalizePath(file.path(lib, "pak")), "/renv/cache/"))'
tool_version="$(Rscript --vanilla -e 'cat(as.character(packageVersion("pak", lib.loc="/usr/local/share/renv-cache/provisioning")))')"
recover > again.log 2>&1
check "repeat restore still selects the separate provisioning pak" grep -Fq "and pak $tool_version;" again.log
check "project pak restore keeps its lockfile" cmp -s renv.lock original.lock

project legacy
recover
check "legacy prewarming handled a valid non-closed build lock" Rscript --no-init-file -e '
    lib <- renv::paths$library()
    .libPaths(lib)
    stopifnot(dcLegacy::fixture() == "1.0.0", dcDep::fixture() == "2.0.0",
              startsWith(normalizePath(file.path(lib, "dcLegacy")), "/renv/cache/"))'

for variant in left right; do
    project "$variant"
    recover
    check "the lockfile is unchanged for $variant" cmp -s renv.lock original.lock
    check "$variant loads its compiled pinned dependency from the image cache" Rscript --no-init-file -e '
        lock <- renv::lockfile_read("renv.lock")
        lib <- renv::paths$library()
        .libPaths(lib)
        expected <- lock$Packages$dcDep$Version
        root <- setdiff(names(lock$Packages), "dcDep")
        stopifnot(dcDep::fixture() == expected, getExportedValue(root, "fixture")() == "1.0.0",
                  startsWith(normalizePath(file.path(lib, "dcDep")), "/renv/cache/"),
                  startsWith(normalizePath(file.path(lib, root)), "/renv/cache/"))'
done

cd "$root/left"
cp "$fixture/incompatible.lock" renv.lock
cp renv.lock original.lock
status=0
recover --recover-split-depth 0 > seeded.log 2>&1 || status=$?
cat seeded.log
check "the inconsistent lockfile is partial with an existing library" test "$status" -eq 2
check "depth zero uses only the first pak batch" test "$(grep -c '^\[INFO\] Recovery pak:' seeded.log)" -eq 1
check "recovery preserves the conflicting lockfile in the seeded project" cmp -s renv.lock original.lock
check "recovery retains the working dependency and installs unrelated packages" Rscript --no-init-file -e '
    lib <- renv::paths$library()
    .libPaths(lib)
    stopifnot(dcABefore::fixture() == "1.0.0", dcZAfter::fixture() == "1.0.0",
              dcDep::fixture() == "1.0.0", dcLeft::fixture() == "1.0.0",
              !file.exists(file.path(lib, "dcRight")))'

cd "$root/right"
Rscript --no-init-file -e '
    lock <- renv::lockfile_read("renv.lock")
    lock$R$Repositories <- c(CRAN = "file:///different-recovery-origin")
    renv::lockfile_write(lock, "renv.lock")'
status=0
recover > wrong-source.log 2>&1 || status=$?
check "a matching version from another repository is not exact" test "$status" -eq 2
check "the wrong origin is identified as unverified" grep -Fq 'dcDep=unverified' wrong-source.log
check "source verification does not replace a working installed package" Rscript --no-init-file -e '
    .libPaths(renv::paths$library())
    stopifnot(dcDep::fixture() == "2.0.0", dcRight::fixture() == "1.0.0")'
status=0
renv-cache-restore --restore --relaxed > wrong-relaxed.log 2>&1 || status=$?
check "relaxing versions does not accept another repository" test "$status" -eq 2
check "the wrong origin is still unverified in relaxed mode" grep -Fq 'dcDep=unverified' wrong-relaxed.log

project incompatible
status=0
recover > recovery.log 2>&1 || status=$?
cat recovery.log
check "the inconsistent lockfile returns partial status" test "$status" -eq 2
check "the inconsistent lockfile is unchanged" cmp -s renv.lock original.lock
check "partial exact restore explains how to relax" grep -Fq 'renv-cache-restore --restore --relaxed' recovery.log
check "the relaxed hint names the required image option" grep -Fq 'devProvisioningRenv=true' recovery.log
check "independent packages and the compatible side load offline" Rscript --no-init-file -e '
    lib <- renv::paths$library()
    .libPaths(lib)
    stopifnot(dcABefore::fixture() == "1.0.0", dcZAfter::fixture() == "1.0.0",
              dcDep::fixture() == "2.0.0", dcRight::fixture() == "1.0.0",
              !file.exists(file.path(lib, "dcLeft")))'
status=0
renv-cache-restore --restore --relaxed > relaxed.log 2>&1 || status=$?
cat relaxed.log
check "installed but incompatible is not exact success" test "$status" -eq 2
check "the incompatible consumer is identified" grep -Fq 'dcLeft=dependency-mismatch' relaxed.log
check "relaxed mode keeps the working side and links the other identity offline" Rscript --no-init-file -e '
    lib <- renv::paths$library()
    .libPaths(lib)
    stopifnot(dcDep::fixture() == "2.0.0", dcRight::fixture() == "1.0.0",
              startsWith(normalizePath(file.path(lib, "dcLeft"), mustWork = TRUE), "/renv/cache/"),
              !requireNamespace("dcLeft", quietly = TRUE))'
check "relaxed restore preserves the original pins" cmp -s renv.lock original.lock
Rscript --no-init-file -e '
    lock <- renv::lockfile_read("renv.lock")
    lock$R$Repositories <- c(CRAN = "relative-path")
    renv::lockfile_write(lock, "renv.lock")'
status=0
recover > invalid-config.log 2>&1 || status=$?
check "an invalid repository is fatal, not a partial restore" test "$status" -eq 1
check "invalid configuration fails before attempting installation" \
    grep -Fq 'requires one named repository' invalid-config.log

status=0
recover --recover-split-depth 4 > invalid-depth.log 2>&1 || status=$?
check "a depth above the per-branch cap is rejected" test "$status" -eq 1
check "the CLI reports the supported split depth range" grep -Fq 'integer from 0 to 3' invalid-depth.log

cp original.lock renv.lock
guard="$(Rscript --no-init-file -e 'cat(file.path(renv::paths$library(), ".renv-cache-recovery"))')"
mkdir -- "$guard"
status=0
recover > locked.log 2>&1 || status=$?
check "an unavailable publication lock is fatal" test "$status" -eq 1
check "recovery reports the library lock failure" grep -Fq 'Cannot lock the project library' locked.log
rmdir -- "$guard"

Rscript --no-init-file -e '
    lock <- renv::lockfile_read("renv.lock")
    lock$Python <- list(Version = "3.12.0")
    renv::lockfile_write(lock, "renv.lock")'
status=0
recover > python.log 2>&1 || status=$?
check "an unsupported Python section fails before isolated provisioning" test "$status" -eq 1
check "the Python section is reported rather than silently dropped" grep -Fq 'does not support' python.log
project unavailable
status=0
renv-cache-restore --restore --dev-renv > exact-native.log 2>&1 || status=$?
check "ordinary native restore reports an unavailable pin" test "$status" -eq 2
check "ordinary native restore does not install a cached substitute" Rscript --no-init-file -e '
    stopifnot(!file.exists(file.path(renv::paths$library(), "dcABefore")))'
status=0
renv-cache-restore --restore --relaxed > substituted.log 2>&1 || status=$?
check "a cached substitute is not exact success" test "$status" -eq 2
check "the CLI identifies the substituted version" grep -Fq 'dcABefore=different@1.0.0' substituted.log
check "a usable same-source substitute needs no repository attempt" bash -c \
    '! grep -Eq "^\[INFO\] (Recovery|Relaxed) (pak|native renv):" "$1"' _ substituted.log
check "the substitute actually runs offline without changing the lock" Rscript --no-init-file -e '
    .libPaths(renv::paths$library())
    stopifnot(dcABefore::fixture() == "1.0.0", renv::lockfile_read("renv.lock")$Packages$dcABefore$Version == "9.0.0")'
reportResults
