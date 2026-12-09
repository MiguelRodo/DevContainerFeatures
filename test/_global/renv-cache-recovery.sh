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
    cp "$fixture/${2:-$1}.lock" renv.lock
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
# Paired runtime publication policies: same lock, same shared prewarmed cache, offline.
# Each project starts with a retained incompatible dcLeft, a same-version wrong-origin dcProbe,
# and a retained dcMixed whose LinkingTo conflict must not mask that wrong-origin import.
for policy in permissive skip; do
    project "policy-$policy" policy
    Rscript --no-init-file -e '
        lib <- renv::paths$library()
        dir.create(lib, recursive = TRUE, showWarnings = FALSE)
        entry <- function(pkg) Sys.glob(file.path(renv::paths$cache(), pkg, "1.0.0", "*", pkg))[1L]
        stopifnot(file.symlink(entry("dcLeft"), file.path(lib, "dcLeft")),
                  file.symlink(entry("dcMixed"), file.path(lib, "dcMixed")),
                  file.copy(entry("dcProbe"), lib, recursive = TRUE))
        path <- file.path(lib, "dcProbe", "DESCRIPTION")
        desc <- as.data.frame(read.dcf(path))
        desc$Repository <- desc$RemoteRepos <- "file:///wrong-probe-origin"
        write.dcf(desc, path)'
done
cache_state() {
    # Contents, not just names: every file hash plus every symlink target.
    {
        find -P "$root/cache" /renv/cache -type f -print0 2>/dev/null | sort -z | xargs -0 -r sha256sum
        find -P "$root/cache" /renv/cache -type l -printf '%p -> %l\n' 2>/dev/null | sort
    } | sha256sum
}
cache_before="$(cache_state)"
probe_marker="$root/probe-origins.log"
export DC_PROBE_MARKER="$probe_marker"
for policy in permissive skip; do
    cd "$root/policy-$policy"
    flags=(--restore --relaxed)
    [ "$policy" = permissive ] || flags+=(--skip-incompatible)
    status=0
    renv-cache-restore "${flags[@]}" > policy.log 2>&1 || status=$?
    cat policy.log
    check "$policy relaxed restore is partial" test "$status" -eq 2
    check "$policy relaxed restore keeps the lockfile" cmp -s renv.lock original.lock
done
unset DC_PROBE_MARKER
check "neither policy changes the shared cache" test "$(cache_state)" = "$cache_before"
check "both policies see the same cache entries" test \
    "$(grep '^\[INFO\] Cache entries' "$root/policy-permissive/policy.log")" = \
    "$(grep '^\[INFO\] Cache entries' "$root/policy-skip/policy.log")"
check "cache entries are reported without counting them as usable builds" grep -Fxq \
    '[INFO] Cache entries (same origin, not verified builds): 9/10 identities; 8 at locked versions.' \
    "$root/policy-skip/policy.log"
check "no namespace probe executed the wrong-origin dependency" \
    bash -c '! grep -Fq wrong-probe-origin "$1" 2>/dev/null' _ "$probe_marker"
both() { grep -Fq "$1" "$root/policy-permissive/policy.log" && grep -Fq "$1" "$root/policy-skip/policy.log"; }
check "a compatible substitution is linked under both policies" both \
    '[INFO] Target dcABefore: publication=installed; version=1.0.0 (locked 9.0.0); origin=verified; dependency-origins=verified; dependencies=compatible; loadability=loadable; cached=1.0.0'
check "a missing identity is distinct from a skipped candidate" both \
    '[INFO] Target dcMissing: publication=missing; version=none (locked 1.0.0); origin=n/a; dependency-origins=n/a; dependencies=missing; loadability=not-installed; cached=none'
check "the pre-existing incompatible entry is retained" both \
    '[INFO] Target dcLeft: publication=retained; version=1.0.0 (locked 1.0.0); origin=verified; dependency-origins=verified; dependencies=incompatible; loadability=unloadable'
check "the incompatibility names the dependency, constraint, target and cached variant" both \
    '[WARN]   dcLeft@1.0.0 requires dcDep == 1.0.0: target has 2.0.0; same-origin cached versions satisfying it: 1.0.0'
check "the wrong-origin dependency is retained but never probed" both \
    '[INFO] Target dcProbe: publication=retained; version=1.0.0 (locked 1.0.0); origin=unverified; dependency-origins=verified; dependencies=compatible; loadability=unverified'
check "a root over a wrong-origin dependency is not published as compatible" both \
    '[INFO] Target dcProbeUser: publication=skipped; version=1.0.0 (locked 1.0.0); origin=verified; dependency-origins=unverified; dependencies=unverified; loadability=not-installed'
check "the unverified dependency origin is named" both \
    '[WARN]   dcProbeUser@1.0.0 requires dcProbe >= 1.0.0: target 1.0.0 has an unverified origin'
check "a LinkingTo conflict does not mask an unverified imported origin" both \
    '[INFO] Target dcMixed: publication=retained; version=1.0.0 (locked 1.0.0); origin=verified; dependency-origins=unverified; dependencies=incompatible; loadability=unverified'
check "the masked case names both the version conflict and the origin" bash -c \
    'for f in "$@"; do grep -Fq "[WARN]   dcMixed@1.0.0 requires dcDep == 1.0.0: target has 2.0.0" "$f" &&
     grep -Fq "[WARN]   dcMixed@1.0.0 requires dcProbe >= 1.0.0: target 1.0.0 has an unverified origin" "$f" &&
     grep -Fq "dcMixed=unverified" "$f" || exit 1; done' _ "$root/policy-permissive/policy.log" "$root/policy-skip/policy.log"
check "permissive publishes the LinkingTo-only mismatch, which still loads" grep -Fq \
    '[INFO] Target dcLinker: publication=installed; version=1.0.0 (locked 1.0.0); origin=verified; dependency-origins=verified; dependencies=incompatible; loadability=loadable' \
    "$root/policy-permissive/policy.log"
check "permissive publishes the transitive mismatch as unloadable" grep -Fq \
    '[INFO] Target dcLeftUser: publication=installed; version=1.0.0 (locked 1.0.0); origin=verified; dependency-origins=verified; dependencies=incompatible; loadability=unloadable' \
    "$root/policy-permissive/policy.log"
check "skip-incompatible reports the cached LinkingTo candidate as skipped" grep -Fq \
    '[INFO] Target dcLinker: publication=skipped; version=1.0.0 (locked 1.0.0); origin=verified; dependency-origins=verified; dependencies=incompatible; loadability=not-installed' \
    "$root/policy-skip/policy.log"
check "skip-incompatible reports the transitive candidate as skipped" grep -Fq \
    '[INFO] Target dcLeftUser: publication=skipped; version=1.0.0 (locked 1.0.0); origin=verified; dependency-origins=verified; dependencies=incompatible; loadability=not-installed' \
    "$root/policy-skip/policy.log"
check "permissive counts" grep -Fxq \
    '[INFO] Target library: 8/10 installed (7 at locked versions; 5 newly published; 3 retained). Dependencies of installed: 4 compatible, 4 incompatible, 0 unverified; 1 with unverified dependency origins. Namespaces: 4 loadable, 2 unloadable, 2 not probed. Not installed: 1 cached candidate(s) skipped, 1 without a candidate.' \
    "$root/policy-permissive/policy.log"
check "skip-incompatible counts" grep -Fxq \
    '[INFO] Target library: 6/10 installed (5 at locked versions; 3 newly published; 3 retained). Dependencies of installed: 4 compatible, 2 incompatible, 0 unverified; 1 with unverified dependency origins. Namespaces: 3 loadable, 1 unloadable, 2 not probed. Not installed: 3 cached candidate(s) skipped, 1 without a candidate.' \
    "$root/policy-skip/policy.log"
for policy in permissive skip; do
    cd "$root/policy-$policy"
    check "$policy project links and real loads" env POLICY="$policy" Rscript --no-init-file -e '
        lib <- renv::paths$library()
        .libPaths(lib)
        linked <- function(pkg) file.exists(file.path(lib, pkg))
        cached <- function(pkg) startsWith(normalizePath(file.path(lib, pkg)), "/renv/cache/")
        stopifnot(dcABefore::fixture() == "1.0.0", dcDep::fixture() == "2.0.0", dcRight::fixture() == "1.0.0",
                  cached("dcLeft"), !requireNamespace("dcLeft", quietly = TRUE),
                  !cached("dcProbe"), read.dcf(file.path(lib, "dcProbe", "DESCRIPTION"), "Repository")[1L, 1L] ==
                      "file:///wrong-probe-origin",
                  cached("dcMixed"), !linked("dcProbeUser"), !linked("dcMissing"))
        if (Sys.getenv("POLICY") == "permissive") {
            stopifnot(cached("dcLinker"), cached("dcLeftUser"), requireNamespace("dcLinker", quietly = TRUE),
                      !requireNamespace("dcLeftUser", quietly = TRUE))
        } else {
            stopifnot(!linked("dcLinker"), !linked("dcLeftUser"))
        }'
done
status=0
renv-cache-restore --restore --skip-incompatible > skip-alone.log 2>&1 || status=$?
check "--skip-incompatible without --relaxed is rejected" test "$status" -eq 1
check "the CLI names the required relaxed mode" grep -Fq 'requires --restore --relaxed' skip-alone.log
reportResults
