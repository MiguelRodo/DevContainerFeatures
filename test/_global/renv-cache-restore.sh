#!/bin/bash

# Test file for renv-cache feature with renv cache verification
#
# This test file is executed against a running container constructed
# from the value of 'renv-cache-restore' in the tests/_global/scenarios.json file.
#
# This test can be run with the following command (from the root of this repo)
#    devcontainer features test --global-scenarios-only .

set -e

# Optional: Import test library bundled with the devcontainer CLI
source dev-container-features-test-lib

# Feature-specific tests
# The 'check' command comes from the dev-container-features-test-lib.

echo "🧪 Testing renv-cache renv cache functionality"

# Check that R is available
check "R is installed" bash -c "command -v R"
check "Rscript is available" bash -c "command -v Rscript"

check "image tools load in ordinary R as a non-root user" Rscript -e '
    stopifnot(Sys.info()[["effective_user"]] != "root")
    source("/usr/local/share/renv-cache/pak.R")
    paths <- renv_cache_tool_paths()
    for (package in c("renv", "renvvv", "remotes", "gitcreds", "BiocManager", "cli", "jsonlite")) {
        ns <- loadNamespace(package)
        stopifnot(normalizePath(getNamespaceInfo(ns, "path")) == paths[[package]])
    }
'
OFFLINE=(env http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 HTTP_PROXY=http://127.0.0.1:9
    HTTPS_PROXY=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9 NO_PROXY= no_proxy= R_DEFAULT_INTERNET_TIMEOUT=5)

# Check that renv cache directory exists and is configured
check "renv cache directory exists" test -d "/renv/cache"

# Print renv cache path for debugging
echo "🔍 Checking renv cache configuration..."
Rscript -e "cat('RENV_PATHS_CACHE:', renv::paths\$cache(), '\n')"

# Create an isolated test project with renv.lock file
echo "📦 Creating test project with renv.lock..."
TEST_PROJECT_DIR="$(mktemp -d /tmp/renv-cache-project.XXXXXX)"
ORIGINAL_LOCKFILE="$TEST_PROJECT_DIR/renv.lock.original"
trap 'cd /; rm -rf -- "$TEST_PROJECT_DIR"' EXIT
cd "$TEST_PROJECT_DIR"

# Create a simple renv.lock file with a small package (jsonlite)
cat > renv.lock << 'EOF'
{
  "R": {
    "Version": "4.4.0",
    "Repositories": [
      {
        "Name": "CRAN",
        "URL": "https://cloud.r-project.org"
      }
    ]
  },
  "Packages": {
    "renv": {
      "Package": "renv",
      "Version": "1.3.1",
      "Source": "Repository",
      "Repository": "CRAN",
      "Requirements": ["R"]
    },
    "jsonlite": {
      "Package": "jsonlite",
      "Version": "1.8.8",
      "Source": "Repository",
      "Repository": "CRAN",
      "Requirements": [
        "R"
      ],
      "Hash": "e1b9c55281c5adc4dd113652d9e26768"
    }
  }
}
EOF

check "renv.lock file created" test -f "$TEST_PROJECT_DIR/renv.lock"
cp renv.lock "$ORIGINAL_LOCKFILE"

# Initialize renv project
echo "🔧 Initializing renv project..."
PIN_LIBRARY="$(Rscript --no-init-file -e 'cat(renv::paths$library())')"
RENV_TEST_LIBRARY="$PIN_LIBRARY" Rscript --no-init-file -e '
    renv::restore(packages = "renv", prompt = FALSE, library = Sys.getenv("RENV_TEST_LIBRARY"))'
RENV_TEST_LIBRARY="$PIN_LIBRARY" Rscript --no-init-file -e '
    loadNamespace("renv", lib.loc = Sys.getenv("RENV_TEST_LIBRARY"))
    renv::activate()'
check "fallback fixture activates renv 1.3.1" \
    Rscript -e "stopifnot(as.character(getNamespaceVersion('renv')) == '1.3.1')"

# Restore packages using renv (this should populate the cache)
echo "⬇️  Restoring packages from renv.lock..."
Rscript -e "renv::restore(prompt = FALSE)"

# Check that jsonlite was installed
check "jsonlite installed after restore" Rscript -e "if (!requireNamespace('jsonlite', quietly = TRUE)) quit(status = 1)"

# Verify that the package exists in the renv cache
echo "🔍 Checking renv cache contents..."
CACHE_DIR="/renv/runtime/cache"

# The cache should contain the jsonlite package
# renv cache structure is typically: /renv/cache/v5/R-4.4/<platform>/jsonlite/1.8.8/<hash>
# We'll check if jsonlite appears anywhere in the cache
CACHE_PACKAGE_DIR="$(find "$CACHE_DIR" -type d -path '*/jsonlite/1.8.8/*/jsonlite' -print -quit)"
check "jsonlite 1.8.8 exists in renv cache" test -n "$CACHE_PACKAGE_DIR"

echo "✅ Found jsonlite in cache:"
echo "$CACHE_PACKAGE_DIR"

# Test cache restoration by removing the installed package from the actual project library
echo "🧹 Testing cache restoration..."
RENV_LIB_DIR="$(Rscript --slave -e 'cat("RENV_TEST_LIBRARY=", renv::paths$library(), "\n", sep="")' |
    sed -n 's/^RENV_TEST_LIBRARY=//p')"
if [[ -z "$RENV_LIB_DIR" || ! -d "$RENV_LIB_DIR" ]]; then
    echo "[ERROR] Could not resolve the test project's library path." >&2
    exit 1
fi
RENV_LIB_DIR="$(realpath -e -- "$RENV_LIB_DIR")"
case "$RENV_LIB_DIR" in
    /renv/runtime/library/*) ;;
    *)
        echo "[ERROR] Refusing to modify unexpected project library: $RENV_LIB_DIR" >&2
        exit 1
        ;;
esac
check "project library path is under the configured runtime library root" bash -c \
    'case "$1" in /renv/runtime/library/*) test -d "$1" ;; *) false ;; esac' _ "$RENV_LIB_DIR"
check "jsonlite is in the project library" test -d "$RENV_LIB_DIR/jsonlite"
rm -rf -- "$RENV_LIB_DIR/jsonlite"
check "jsonlite removed from project library" test ! -e "$RENV_LIB_DIR/jsonlite"

# Deny repository access to ensure this restore cannot download the package.
echo "⬇️  Restoring from cache with repositories unavailable..."
env RENV_CONFIG_REPOS_OVERRIDE="file:///nonexistent-renv-test-repository" \
    http_proxy="http://127.0.0.1:9" https_proxy="http://127.0.0.1:9" \
    HTTP_PROXY="http://127.0.0.1:9" HTTPS_PROXY="http://127.0.0.1:9" \
    ALL_PROXY="http://127.0.0.1:9" NO_PROXY="" no_proxy="" \
    Rscript -e "renv::restore(prompt = FALSE)"

# Verify jsonlite is available again (restored from cache)
check "jsonlite restored from cache" Rscript -e "if (!requireNamespace('jsonlite', quietly = TRUE)) quit(status = 1)"
check "restored package links to the cache" bash -c \
    'test -L "$1/jsonlite" && case "$(readlink -f "$1/jsonlite")" in /renv/runtime/cache/*/jsonlite) true ;; *) false ;; esac' _ "$RENV_LIB_DIR"
check "jsonlite was loaded from the project library" env RENV_TEST_LIBRARY="$RENV_LIB_DIR" \
    Rscript --slave -e 'expected <- file.path(Sys.getenv("RENV_TEST_LIBRARY"), "jsonlite"); stopifnot(identical(find.package("jsonlite", quiet = TRUE), expected)); library(jsonlite); stopifnot(is.character(toJSON(list(a = 1))))'
check "restore did not modify the lockfile" cmp -s renv.lock "$ORIGINAL_LOCKFILE"
check "restored jsonlite version matches lockfile" Rscript -e \
    "stopifnot(as.character(packageVersion('jsonlite')) == '1.8.8')"

# Verify the cache directory has appropriate permissions
check "runtime cache is writable and the image cache is not" bash -c \
    'test -r "$1" && test -w "$1" && test -x "$1" && test -r /renv/cache && ! test -w /renv/cache' _ "$CACHE_DIR"

# Test that we can use the installed package
echo "🧪 Testing installed package functionality..."
check "jsonlite can be loaded and used" Rscript -e "library(jsonlite); x <- toJSON(list(a=1, b=2)); if(is.null(x)) quit(status=1)"

(
    profile_dir="$TEST_PROJECT_DIR/profile workspace"
    profile_lock="$profile_dir/renv/profiles/analysis/renv.lock"
    mkdir -p "$(dirname "$profile_lock")"
    cp "$ORIGINAL_LOCKFILE" "$profile_lock"
    printf 'analysis\n' > "$profile_dir/renv/profile"
    if env RENV_PATHS_LIBRARY_ROOT=/proc/renv-test-library renv-cache-restore --directory "$profile_dir" > preflight.log 2>&1; then
        echo "[ERROR] Profile restore accepted an unwritable effective library"
        exit 1
    fi
    check "preflight reports the profile-only lockfile" grep -Fq 'renv/profiles/analysis/renv.lock' preflight.log
    check "preflight reports the resolved profile library" grep -Eq 'Unwritable renv state/library: library=/proc/renv-test-library/.+/analysis/' preflight.log
    check "preflight didn't activate the project" test ! -e "$profile_dir/.Rprofile"

    profile_library="$(cd "$profile_dir" && RENV_PROFILE=analysis Rscript --no-init-file -e 'cat(renv::paths$library())')"
    mkdir -p "$profile_library"
    ln -s "$(realpath "$PIN_LIBRARY/renv")" "$profile_library/renv"
    cp .Rprofile "$profile_dir/"
    cp renv/activate.R "$profile_dir/renv/"
    printf 'DCF_UNRELATED=retained\n' > "$profile_dir/.Renviron"
    sha256sum renv.lock .Rprofile renv/activate.R "$profile_lock" "$profile_dir/.Rprofile" \
        "$profile_dir/.Renviron" "$profile_dir/renv/activate.R" "$profile_dir/renv/profile" > profile-files.sha256
    check "default CLI restores the profile-only lockfile in another project offline" "${OFFLINE[@]}" \
        renv-cache-restore --directory "$profile_dir"
    cd "$profile_dir"
    check "profile activation loads its pinned renv and cached package" "${OFFLINE[@]}" \
        RENV_TEST_LIBRARY="$profile_library" Rscript -e '
        stopifnot(Sys.getenv("RENV_PROFILE") == "analysis",
                  identical(renv::paths$library(), Sys.getenv("RENV_TEST_LIBRARY")),
                  as.character(packageVersion("renv")) == "1.3.1",
                  as.character(packageVersion("jsonlite")) == "1.8.8",
                  identical(find.package("jsonlite"), file.path(renv::paths$library(), "jsonlite")),
                  jsonlite::toJSON(1) == "[1]",
                  startsWith(normalizePath(file.path(.libPaths()[1L], "jsonlite")), "/renv/runtime/cache/"))
    '
    check "profile-only restore does not create a root lockfile" test ! -e renv.lock
    cd "$TEST_PROJECT_DIR"
    check "profile-only restore preserves both projects' startup files and lockfiles" sha256sum -c profile-files.sha256
)

(
    mkdir -p fresh/renv
    cp .Rprofile fresh/
    cp renv/activate.R fresh/renv/
    cp /usr/local/share/renv-cache/lockfiles/bootstrap/renv.lock fresh/renv.lock
    cd fresh
    sha256sum .Rprofile renv/activate.R renv.lock > startup.sha256
    Rscript --no-init-file -e '
        source("/usr/local/share/renv-cache/pak.R")
        cat(file.path(unlist(renv_cache_tool_paths()), "DESCRIPTION"), sep = "\n")
    ' | while read -r file; do sha256sum "$file"; done > tools.sha256
    fresh_lib="$(Rscript --no-init-file -e 'cat(renv::paths$library(project = getwd()))')"
    test ! -e "$fresh_lib/renv"
    check "ordinary R activates its exact baked renv pin offline" "${OFFLINE[@]}" Rscript -e '
        stopifnot(getNamespaceVersion("renv") == "1.3.1",
                  is.na(match("/usr/local/lib/R/site-library", .libPaths())),
                  !length(find.package("renvvv", quiet = TRUE)))
    '
    check "bare CLI restores a package from the baked cache offline" "${OFFLINE[@]}" renv-cache-restore
    check "offline restore keeps the package at its locked version in the baked cache" "${OFFLINE[@]}" Rscript -e '
        stopifnot(getNamespaceVersion("renv") == "1.3.1", packageVersion("assertthat") == "0.2.1",
                  isTRUE(assertthat::assert_that(TRUE)),
                  startsWith(normalizePath(find.package("assertthat")), "/renv/cache/"),
                  !length(find.package("renvvv", quiet = TRUE)),
                  !length(find.package("BiocManager", quiet = TRUE)),
                  !length(find.package("gitcreds", quiet = TRUE)))
    '
    check "repeat offline restore reuses the project pin and warmed package" "${OFFLINE[@]}" renv-cache-restore --restore
    before=$(stat -c '%i %Y' "$fresh_lib/assertthat")
    "${OFFLINE[@]}" env CI=false renv-cache-restore --development > development.log 2>&1
    check "development reports acquisitions, failures and deviations" grep -E \
        'Restore: installed=.* cache=.* binary=.* source=0 compiled=0 .* failures=0 skipped=.* deviations=0' development.log
    check "warm development avoids relinking the package" test "$(stat -c '%i %Y' "$fresh_lib/assertthat")" = "$before"
    check "development retains a loadable package from the image" "${OFFLINE[@]}" Rscript -e '
        stopifnot(assertthat::is.string("warm"), startsWith(normalizePath(find.package("assertthat")), "/renv/cache/"))
    '
    check "tool reuse keeps existing startup and lockfile bytes" sha256sum -c startup.sha256
    check "tool reuse keeps the baked package metadata unchanged" sha256sum -c tools.sha256
)

# Test released image tools against pinned renv versions that lack strict/retry.
for pin in 1.1.4 1.1.5; do
(
    mkdir -p "$pin/renv"
    cd "$pin"
    cp "/usr/local/share/renv-cache/lockfiles/bootstrap/renv/profiles/$pin/renv.lock" .
    tar -xOzf "/usr/local/share/renv-cache/bootstrap/renv_${pin}.tar.gz" renv/inst/resources/activate.R |
        sed 's/[.][.]version[.][.]/"'"$pin"'"/g; s/[.][.]sha[.][.]/NULL/g' > renv/activate.R
    echo 'source("renv/activate.R")' > .Rprofile
    sha256sum renv.lock .Rprofile renv/activate.R > startup.sha
    "${OFFLINE[@]}" env CI=false renv-cache-restore --development > restore.log 2>&1 ||
        { cat restore.log; exit 1; }
    check "development isolates old renv $pin" grep -F "project renv remains $pin" restore.log
    check "development uses the image cache with $pin" grep -F "cache=1" restore.log
    check "development requests compatible upgrades with $pin" grep -F "binary policy: exact_or_newer" restore.log

    # The lock stays the same while an explicit policy or CI disables upgrades.
    if [[ $pin == 1.1.4 ]]; then
        override=(CI=true RENVVV_BINARY_POLICY=exact_or_newer)
    else
        override=(CI=false RENVVV_BINARY_POLICY=exact)
    fi
    "${OFFLINE[@]}" "${override[@]}" renv-cache-restore --development > exact.log 2>&1 ||
        { cat exact.log; exit 1; }
    check "development honors ${override[*]}" grep -E 'binary policy: exact$' exact.log
    check "ordinary R keeps its pin and uses the cached package with $pin" "${OFFLINE[@]}" Rscript -e '
        stopifnot(getNamespaceVersion("renv") == commandArgs(TRUE)[1L],
                  assertthat::is.string("warm"),
                  startsWith(normalizePath(find.package("assertthat")), "/renv/cache/"))
    ' "$pin"
    check "development preserves activation and lock bytes with $pin" sha256sum -c startup.sha
)
done

check "historical BiocManager labels require a declared public CRAN mirror" "${OFFLINE[@]}" Rscript --vanilla -e '
    source("/usr/local/share/renv-cache/pak.R")
    fixture <- "/usr/local/share/renv-cache/lockfiles/bioconductor/renv.lock"
    lock <- renv::lockfile_read(fixture)
    lock$R$Repositories <- list(CRAN = "https://cloud.r-project.org")
    for (label in c("RSPM", "PPM")) {
        lock$Packages$BiocManager$Repository <- label
        lib <- tempfile()
        renv_cache_seed_bioc(lock, lib)
        pin <- lock$Packages$BiocManager$Version
        path <- file.path(lib, "BiocManager")
        origin <- read.dcf(file.path(path, "DESCRIPTION"))[1L, "RemoteRepos"]
        stopifnot(packageVersion("BiocManager", lib.loc = lib) == pin,
                  renv_cache_cran_repository(origin, NULL),
                  readRDS(file.path(path, "Meta", "package.rds"))$DESCRIPTION["RemoteRepos"] == origin,
                  identical(normalizePath(path),
                            file.path(renv_cache_bioc_manager_dir(pin), "BiocManager")))
    }
    record <- lock$Packages$BiocManager
    public <- lock$R$Repositories
    private <- "https://example.invalid/repo"
    stopifnot(!renv_cache_bioc_cran_record(record, list()),
              !renv_cache_bioc_cran_record(record, list(CRAN = private)),
              !renv_cache_bioc_cran_record(record, c(public, list(PPM = private))),
              !renv_cache_bioc_cran_record(c(record, list(RemoteRepos = private)), public),
              !renv_cache_bioc_cran_record(c(record, list(RemoteSha = "deadbeef")), public))
'

for mode in pinned unpinned; do
(
    mkdir -p "$mode/renv"
    cp .Rprofile "$mode/"
    cp renv/activate.R "$mode/renv/"
    fixture=/usr/local/share/renv-cache/lockfiles/bioconductor/renv.lock
    if [ "$mode" = pinned ]; then
        cp "$fixture" "$mode/renv.lock"
    else
        jq 'del(.Packages.BiocManager)' "$fixture" > "$mode/renv.lock"
    fi
    cd "$mode"
    bioc_inputs=(.Rprofile renv/activate.R renv.lock)
    if [ "$mode" = unpinned ]; then
        cp /usr/local/share/renv-cache/bootstrap/bioconductor-config.yaml explicit-config.yaml
        printf 'BIOCONDUCTOR_CONFIG_FILE=%s/explicit-config.yaml\n' "$PWD" > .Renviron
        printf '\nstopifnot(Sys.getenv("BIOCONDUCTOR_CONFIG_FILE") == file.path(getwd(), "explicit-config.yaml"))\n' >> .Rprofile
        bioc_inputs+=(.Renviron)
    fi
    sha256sum "${bioc_inputs[@]}" > input.sha256
    check "$mode Bioconductor restore uses the baked tools and package offline" "${OFFLINE[@]}" \
        env -u BIOCONDUCTOR_CONFIG_FILE renv-cache-restore --restore
    check "$mode Bioconductor restore remains offline on repeat" "${OFFLINE[@]}" \
        env -u BIOCONDUCTOR_CONFIG_FILE renv-cache-restore --restore
    check "$mode Bioconductor keeps its exact package and scoped manager" "${OFFLINE[@]}" \
        BIOCONDUCTOR_CONFIG_FILE=/usr/local/share/renv-cache/bootstrap/bioconductor-config.yaml Rscript -e '
            source("/usr/local/share/renv-cache/pak.R")
            lock <- renv::lockfile_read("renv.lock")
            lib <- renv::paths$library()
            pin <- lock$Packages$BiocManager$Version
            source <- if (is.null(pin)) renv_cache_tool_paths()[["BiocManager"]] else
                file.path(renv_cache_bioc_manager_dir(pin), "BiocManager")
            stopifnot(getNamespaceVersion("renv") == "1.3.1",
                      getNamespaceVersion(loadNamespace("BiocVersion", lib.loc = lib)) == "3.20.0",
                      startsWith(normalizePath(find.package("BiocVersion", lib.loc = lib)), "/renv/cache/"),
                      identical(normalizePath(find.package("BiocManager", lib.loc = lib)), source),
                      is.null(pin) || packageVersion("BiocManager", lib.loc = lib) == pin,
                      !dirname(source) %in% .libPaths(),
                      !file.exists(file.path(lib, "renvvv")))'
    check "$mode Bioconductor restore preserves startup and lockfile bytes" sha256sum -c input.sha256
)
done

OLD_PIN_DIR="$TEST_PROJECT_DIR/old-pin"
mkdir "$OLD_PIN_DIR"
jq '.Packages |= {renv: (.renv | .Version = "1.0.3" | .Repository = "posit")} |
    .R.Repositories += [{Name: "posit", URL: "https://packagemanager.posit.co/cran/latest"}]' \
    "$ORIGINAL_LOCKFILE" > "$OLD_PIN_DIR/renv.lock"
cp "$OLD_PIN_DIR/renv.lock" "$OLD_PIN_DIR/renv.lock.before"
printf 'RENV_PATHS_ROOT=%s/root\nRENV_PATHS_LIBRARY=%s/library\n' "$OLD_PIN_DIR" "$OLD_PIN_DIR" > "$OLD_PIN_DIR/.Renviron"
cd "$OLD_PIN_DIR"
if env -u RENV_PATHS_PREFIX -u RENV_PATHS_PREFIX_AUTO renv-cache-restore --restore > restore.log 2>&1; then
    echo "[ERROR] Old pin unexpectedly restored without an explicit library prefix"
    exit 1
fi
check "old pin reports the required library prefix" grep -Fq 'Set RENV_PATHS_PREFIX or RENV_PATHS_PREFIX_AUTO' restore.log
check "ambiguous prefix stops before installing the pin" test ! -e library
check "ambiguous prefix stops before project activation" test ! -e .Rprofile
printf 'RENV_PATHS_PREFIX_AUTO=FALSE\n' >> .Renviron
if env -u RENV_PATHS_PREFIX \
    RENV_BOOTSTRAP_TARBALL=/usr/local/share/renv-cache/bootstrap/renv_1.3.1.tar.gz \
    renv-cache-restore --restore > bad-archive.log 2>&1; then
    echo "[ERROR] An archive for the wrong renv pin unexpectedly restored"
    exit 1
fi
check "pin bootstrap diagnoses a mismatched archive" grep -Fq 'does not contain renv 1.0.3' bad-archive.log
check "pin bootstrap rejects an archive before changing the project library" test ! -e library
check "old profile pin with a public mirror name restores offline in the original library" \
    env -u RENV_PATHS_PREFIX "${OFFLINE[@]}" renv-cache-restore --restore
check "fresh R uses the old pin from the unprefixed project library" env -u RENV_PATHS_PREFIX Rscript -e '
    lib <- file.path(getwd(), "library", "R-4.4", R.version$platform)
    stopifnot(as.character(getNamespaceVersion("renv")) == "1.0.3",
              normalizePath(.libPaths()[1]) == normalizePath(lib),
              normalizePath(getNamespaceInfo("renv", "path")) == normalizePath(file.path(lib, "renv")))'
check "prefix handling preserves the original lockfile" cmp -s renv.lock renv.lock.before
cd "$TEST_PROJECT_DIR"

(
    mkdir private-pin
    cd private-pin
    archive=/usr/local/share/renv-cache/bootstrap/renv_1.0.3.tar.gz
    check "a private profile did not bake a public archive" \
        test ! -e /usr/local/share/renv-cache/bootstrap/renv_1.0.1.tar.gz
    check "a private URL named CRAN did not bake a public archive" \
        test ! -e /usr/local/share/renv-cache/bootstrap/renv_1.0.2.tar.gz
    jq '.Packages.renv.Repository = "private" |
        .R.Repositories = [{Name: "private", URL: "https://example.invalid/r-packages"}]' \
        "$OLD_PIN_DIR/renv.lock" > renv.lock
    export RENV_PATHS_PREFIX_AUTO=FALSE RENV_PATHS_LIBRARY="$PWD/library"
    sha256sum renv.lock > input.sha256
    if "${OFFLINE[@]}" renv-cache-restore --restore > wrong-source.log 2>&1; then
        echo "[ERROR] A private renv pin unexpectedly restored from CRAN"
        exit 1
    fi
    check "same-version public archive is refused for a private pin" grep -Fq 'non-CRAN pin' wrong-source.log
    check "private pin rejection leaves the project library and startup absent" \
        bash -c 'test ! -e library && test ! -e .Rprofile'

    mkdir bootstrap-source
    tar -xzf "$archive" -C bootstrap-source
    rm -f bootstrap-source/renv/MD5
    sed -i 's/^Repository: CRAN$/Repository: private/' bootstrap-source/renv/DESCRIPTION
    printf 'RemoteRepos: https://example.invalid/r-packages\n' >> bootstrap-source/renv/DESCRIPTION
    Rscript --no-init-file -e '
        lib <- renv::paths$library()
        dir.create(lib, recursive = TRUE)
        utils::install.packages("bootstrap-source/renv", lib = lib, repos = NULL, type = "source")
    '
    check "the matching installed private pin is reused offline" "${OFFLINE[@]}" renv-cache-restore --restore
    check "the private pin still loads from the project library" Rscript -e '
        desc <- packageDescription("renv")
        stopifnot(getNamespaceVersion("renv") == "1.0.3",
                  desc$Repository == "private", desc$RemoteRepos == "https://example.invalid/r-packages",
                  dirname(find.package("renv")) == renv::paths$library())'
    check "private restore preserves the input lockfile" sha256sum -c input.sha256
)

(
    archive=/usr/local/share/renv-cache/bootstrap/renv_1.0.3.tar.gz
    archive_hash="$(md5sum "$archive" | cut -d ' ' -f 1)"
    sha256sum "$archive" > baked-archive.sha256
    mkdir stock-bootstrap
    tar -xzf "$archive" -C stock-bootstrap renv/inst/resources/activate.R
    sed -e 's/\.\.version\.\./"1.0.3"/g' -e 's/\.\.sha\.\./NULL/g' \
        stock-bootstrap/renv/inst/resources/activate.R > stock-activate.R

    setup_startup() {
        mkdir -p "$1/renv"
        cp stock-activate.R "$1/renv/activate.R"
        cp "$OLD_PIN_DIR/renv.lock" "$1/renv.lock"
        printf 'RENV_PATHS_PREFIX_AUTO=FALSE\nRENV_PATHS_LIBRARY=%s/%s/library\nRENV_PATHS_ROOT=%s/%s/state\n' \
            "$PWD" "$1" "$PWD" "$1" > "$1/.Renviron"
        cat > "$1/.Rprofile" <<'EOF'
local({
    archive <- Sys.getenv("RENV_BOOTSTRAP_TARBALL")
    if (dir.exists(archive)) archive <- file.path(archive, "renv_1.0.3.tar.gz")
    writeLines(archive, "bootstrap.selected")
    if (file.exists(archive)) writeLines(unname(tools::md5sum(archive)), "bootstrap.md5")
})
source("renv/activate.R")
EOF
    }

    for program in R Rscript; do
        setup_startup "public-$program"
        (
            cd "public-$program"
            sha256sum .Renviron .Rprofile renv/activate.R renv.lock > startup.sha256
            check "$program activates the stock pin from a private temporary copy offline" \
                "${OFFLINE[@]}" "$program" --slave -e '
                    stopifnot(getNamespaceVersion("renv") == "1.0.3",
                              startsWith(normalizePath(find.package("renv")), file.path(getwd(), "library/")))'
            check "$program used the baked bytes from a temporary path" bash -c '
                selected=$(cat bootstrap.selected)
                test -n "$selected" && test "$selected" != "$1" && test "$(cat bootstrap.md5)" = "$2"
            ' _ "$archive" "$archive_hash"
            check "$program kept the public project startup files and lockfile unchanged" sha256sum -c startup.sha256
        )
        check "the baked archive survives a fresh offline $program start" sha256sum -c baked-archive.sha256

        setup_startup "private-$program"
        (
            cd "private-$program"
            jq '.Packages.renv.Repository = "CRAN" |
                .R.Repositories = [{Name: "CRAN", URL: "https://example.invalid/r-packages"}]' \
                renv.lock > private.lock
            mv private.lock renv.lock
            sha256sum .Renviron .Rprofile renv/activate.R renv.lock > startup.sha256
            if "${OFFLINE[@]}" renv-cache-restore --restore > cli.log 2>&1; then
                echo "[ERROR] A private URL named CRAN unexpectedly restored the public pin"
                exit 1
            fi
            check "CLI checks the resolved CRAN URL" grep -Fq 'non-CRAN pin' cli.log
            "${OFFLINE[@]}" "$program" --slave -e 'stopifnot(!isNamespaceLoaded("renv"))' > ordinary.log 2>&1 || true
            check "$program did not select a baked archive for the private CRAN URL" bash -c '
                test -f bootstrap.selected && test -z "$(cat bootstrap.selected)" &&
                { test ! -d library || test -z "$(find library -type d -name renv -print -quit)"; }
            '
            check "$program kept the private project startup files and lockfile unchanged" sha256sum -c startup.sha256
        )
    done

    cd private-Rscript
    mkdir explicit-source
    tar -xzf "$archive" -C explicit-source
    rm -f explicit-source/renv/MD5
    printf 'RemoteRepos: https://example.invalid/r-packages\n' >> explicit-source/renv/DESCRIPTION
    tar -czf explicit-renv.tar.gz -C explicit-source renv
    printf 'RENV_BOOTSTRAP_TARBALL=%s/explicit-renv.tar.gz\n' "$PWD" >> .Renviron
    check "an explicit project bootstrap override supplies the private pin offline" \
        "${OFFLINE[@]}" Rscript -e '
            stopifnot(getNamespaceVersion("renv") == "1.0.3",
                      packageDescription("renv")$RemoteRepos == "https://example.invalid/r-packages",
                      identical(readLines("bootstrap.selected"), file.path(getwd(), "explicit-renv.tar.gz")))'
    check "CLI reuses the verified installed private pin behind CRAN" \
        "${OFFLINE[@]}" renv-cache-restore --restore
    check "the explicit override leaves the baked archive unchanged" sha256sum -c ../baked-archive.sha256
)

echo "🧪 Checking init..."
EMPTY_DIR=$(mktemp -d /tmp/renv-cache-init-empty.XXXXXX)
INIT_DIR="$TEST_PROJECT_DIR/init workspace"
mkdir "$INIT_DIR"
trap 'cd /; rm -rf -- "$TEST_PROJECT_DIR" "$EMPTY_DIR" "$INIT_DIR"' EXIT
printf 'answer <- 1 + 1\n' > "$EMPTY_DIR/empty.R"
check "restore warns about a lockless directory" "${OFFLINE[@]}" bash -c '
    output="$(renv-cache-restore --directory "$1")" && grep -Fq "No renv.lock for the active profile" <<< "$output"' _ "$EMPTY_DIR"
check "restore keeps a lockless directory untouched" bash -c \
    'test ! -e "$1/.Rprofile" && test ! -e "$1/renv" && test ! -e "$1/renv.lock"' _ "$EMPTY_DIR"
check "valid no-dependency project initializes offline" "${OFFLINE[@]}" \
    renv-cache-init --directory "$EMPTY_DIR"
check "no-dependency project lockfile is valid" bash -c \
    'cd "$1" && Rscript --no-init-file -e "stopifnot(!is.null(renv::lockfile_read(\"renv.lock\")\$Packages\$renv))"' _ "$EMPTY_DIR"

# A new project using jsonlite is initialised offline from the cached version.
printf 'library(jsonlite)\n' > "$INIT_DIR/fixture.R"
printf 'RENV_PROFILE=analysis\nDCF_UNRELATED=retained\n' > "$INIT_DIR/.Renviron"
sha256sum renv.lock .Rprofile renv/activate.R "$INIT_DIR/fixture.R" "$INIT_DIR/.Renviron" > init-files.sha256
check "init installs a cached dependency offline in another project's active profile" "${OFFLINE[@]}" \
    renv-cache-init --directory "$INIT_DIR"
check "init records a loadable cached dependency and pin in the intended profile" "${OFFLINE[@]}" bash -c '
    cd "$1" && Rscript -e "
        path <- renv::paths\$lockfile()
        lock <- renv::lockfile_read(path)
        lib <- renv::paths\$library()
        stopifnot(Sys.getenv(\"RENV_PROFILE\") == \"analysis\",
                  identical(path, file.path(getwd(), \"renv/profiles/analysis/renv.lock\")),
                  identical(.libPaths()[1L], lib),
                  lock\$Packages\$renv\$Version == as.character(getNamespaceVersion(\"renv\")),
                  lock\$Packages\$jsonlite\$Version == \"1.8.8\", is.null(lock\$Packages\$renvvv),
                  !file.exists(file.path(lib, \"renvvv\")),
                  identical(find.package(\"jsonlite\"), file.path(lib, \"jsonlite\")),
                  startsWith(normalizePath(file.path(lib, \"jsonlite\")), \"/renv/runtime/cache/\"),
                  jsonlite::toJSON(1) == \"[1]\")"' _ "$INIT_DIR"
check "init creates no root lockfile for a named profile" test ! -e "$INIT_DIR/renv.lock"
sha256sum "$INIT_DIR/.Rprofile" "$INIT_DIR/renv/activate.R" "$INIT_DIR/renv/profiles/analysis/renv.lock" >> init-files.sha256
if "${OFFLINE[@]}" renv-cache-init --directory "$INIT_DIR" > init-again.log 2>&1; then
    echo "[ERROR] Init accepted an existing active-profile lockfile"
    exit 1
fi
check "init points to exact restore for the existing pin" grep -Eq 'Lockfile already exists: .*renv/profiles/analysis/renv.lock.*Use renv-cache-restore' init-again.log
check "init preserves the existing profile pin, startup and unrelated files" sha256sum -c init-files.sha256
rm -rf -- "$EMPTY_DIR" "$INIT_DIR"

# The feature bypasses an older renvvv while preserving the caller's copy.
OLD_RENVVV="$(mktemp -d /tmp/renv-cache-old-renvvv.XXXXXX)"
mkdir -p "$OLD_RENVVV/src/renvvv/R" "$OLD_RENVVV/lib"
printf 'Package: renvvv\nVersion: 0.6.0\nTitle: Old\nDescription: Old renvvv stub.\nLicense: GPL-3\nAuthor: Test\nMaintainer: Test <test@example.org>\n' \
    > "$OLD_RENVVV/src/renvvv/DESCRIPTION"
printf 'export(renvvv_init)\n' > "$OLD_RENVVV/src/renvvv/NAMESPACE"
printf 'renvvv_init <- function(...) stop("old renvvv used")\n' > "$OLD_RENVVV/src/renvvv/R/old.R"
R CMD INSTALL -l "$OLD_RENVVV/lib" "$OLD_RENVVV/src/renvvv" >/dev/null 2>&1
OLD_INIT_DIR="$(mktemp -d /tmp/renv-cache-init-old.XXXXXX)"
printf 'answer <- 1\n' > "$OLD_INIT_DIR/answer.R"
status=0
"${OFFLINE[@]}" R_LIBS="$OLD_RENVVV/lib" renv-cache-init --directory "$OLD_INIT_DIR" > "$OLD_RENVVV/init.log" 2>&1 || status=$?
cat "$OLD_RENVVV/init.log"
check "init uses the image renvvv with an older renvvv first on the library path" bash -c \
    'test "$1" -eq 0 && grep -Eq "renvvv [0-9.]+ init: complete" "$2" && ! grep -Fq "old renvvv used" "$2"' \
    _ "$status" "$OLD_RENVVV/init.log"
rm -rf -- "$RENV_LIB_DIR/renvvv"
R CMD INSTALL -l "$RENV_LIB_DIR" "$OLD_RENVVV/src/renvvv" >/dev/null 2>&1
check "older renvvv fixture is in the project library" \
    Rscript -e "stopifnot(as.character(packageVersion('renvvv')) == '0.6.0')"
OLD_OUTPUT="$("${OFFLINE[@]}" renv-cache-restore -r -d "$TEST_PROJECT_DIR" 2>&1)" || { status=$?; echo "$OLD_OUTPUT"; exit "$status"; }
echo "$OLD_OUTPUT"
check "restore uses the image tool and preserves an older project renvvv" bash -c \
    'grep -Eq "renvvv [0-9.]+ restore: complete" <<< "$1" && Rscript -e "stopifnot(packageVersion(\"renvvv\") == \"0.6.0\")"' \
    _ "$OLD_OUTPUT"
rm -rf -- "$OLD_RENVVV" "$OLD_INIT_DIR"

# --force-cache-version installs the cached version of an uncached pin without changing the lockfile.
cp renv.lock renv.lock.before-force
jq '.Packages.jsonlite.Version = "0.0.1" | del(.Packages.jsonlite.Hash)' renv.lock.before-force > renv.lock
cp renv.lock renv.lock.forced
rm -rf -- "$RENV_LIB_DIR/jsonlite"
check "force-cache-version restores offline from the cache" "${OFFLINE[@]}" \
    renv-cache-restore --restore --force-cache-version
check "force-cache-version links the cached version" Rscript -e "
    stopifnot(as.character(packageVersion('jsonlite')) == '1.8.8',
              startsWith(normalizePath(find.package('jsonlite')), '/renv/runtime/cache/'))"
check "force-cache-version keeps the lockfile" cmp -s renv.lock renv.lock.forced
cp renv.lock.before-force renv.lock

# A cached substitution must not hide a package that is at its locked version but unusable:
# dcNeedsNew 1.0.0 installs exactly, but needs jsonlite >= 99.0 and the library has 1.8.8.
NEEDS_REPO="$TEST_PROJECT_DIR/.needsrepo"
NEEDS_SRC="$TEST_PROJECT_DIR/.needssrc/dcNeedsNew"
mkdir -p "$NEEDS_REPO/src/contrib" "$NEEDS_SRC/R"
printf '%s\n' 'Package: dcNeedsNew' 'Version: 1.0.0' 'Title: Unusable Dependency Fixture' \
    'Description: Requires a jsonlite version that the library does not have.' 'License: GPL-3' \
    'Author: Test' 'Maintainer: Test <test@example.org>' 'Imports: jsonlite (>= 99.0)' 'Repository: CRAN' \
    > "$NEEDS_SRC/DESCRIPTION"
printf 'export(needs_new)\n' > "$NEEDS_SRC/NAMESPACE"
printf 'needs_new <- function() TRUE\n' > "$NEEDS_SRC/R/needs.R"
R CMD build "$NEEDS_SRC" --no-build-vignettes --no-manual >/dev/null
mv dcNeedsNew_1.0.0.tar.gz "$NEEDS_REPO/src/contrib/"
Rscript -e "tools::write_PACKAGES('$NEEDS_REPO/src/contrib')"
jq '.Packages.jsonlite.Version = "0.0.1" | del(.Packages.jsonlite.Hash) |
    .Packages.dcNeedsNew = {Package: "dcNeedsNew", Version: "1.0.0", Source: "Repository",
                            Repository: "CRAN", Requirements: ["jsonlite"]}' renv.lock.before-force > renv.lock
cp renv.lock renv.lock.unusable
rm -rf -- "$RENV_LIB_DIR/jsonlite"
status=0
UNUSABLE_OUTPUT="$("${OFFLINE[@]}" RENV_CONFIG_REPOS_OVERRIDE="file://$NEEDS_REPO" \
    renv-cache-restore --restore --force-cache-version 2>&1)" || status=$?
echo "$UNUSABLE_OUTPUT"
check "force-cache-version with an unusable exact package exits 2" test "$status" -eq 2
check "force-cache-version names the unusable package and the substitution" bash -c \
    'grep -Eq "^\[WARN\] Partial restore; unresolved: .*dcNeedsNew=dependencies-incompatible" <<< "$1" &&
     grep -Eq "^\[WARN\] Partial restore; unresolved: .*jsonlite=cached@1\.8\.8" <<< "$1"' _ "$UNUSABLE_OUTPUT"
check "the unusable package was installed at its locked version" Rscript -e "
    stopifnot(as.character(packageVersion('dcNeedsNew')) == '1.0.0',
              as.character(packageVersion('jsonlite')) == '1.8.8')"
check "force-cache-version keeps a lockfile with unresolved packages" cmp -s renv.lock renv.lock.unusable
rm -rf -- "$RENV_LIB_DIR/dcNeedsNew" "$NEEDS_REPO" "$TEST_PROJECT_DIR/.needssrc"
cp renv.lock.before-force renv.lock

# Exercise both runtime backend choices against a project-pinned renv and hostile
# inherited/project settings. The build scenario controls the independent build backend.
printf 'RENV_CONFIG_PAK_ENABLED=TRUE\n' >> .Renviron
printf 'RENV_PATHS_CACHE=%s/.runtime-cache\n' "$TEST_PROJECT_DIR" >> .Renviron
ORIGINAL_RENVIRON="$TEST_PROJECT_DIR/.Renviron.original"
cat >> .Rprofile <<'EOF'
options(renv.config.pak.enabled = TRUE)
if (requireNamespace("pak", quietly = TRUE)) {
  trace("pkg_install", where = asNamespace("pak"),
        tracer = quote(message("[TEST] pak::pkg_install invoked")),
        print = FALSE)
}
EOF
add_lockfile_package() {
    local name="$1"
    local version="$2"
    jq --arg name "$name" --arg version "$version" \
        '.Packages[$name] = {Package: $name, Version: $version, Source: "Repository", Repository: "CRAN", Requirements: ["R"]}' \
        renv.lock > renv.lock.tmp
    mv renv.lock.tmp renv.lock
}
add_lockfile_package digest 0.6.37
NATIVE_OUTPUT="$(RENV_CONFIG_PAK_ENABLED=TRUE renv-cache-restore -r -d "$TEST_PROJECT_DIR" 2>&1)" || {
    status=$?
    echo "$NATIVE_OUTPUT"
    exit "$status"
}
echo "$NATIVE_OUTPUT"
check "runtime native restore installs the uncached locked package" \
    Rscript -e "source('renv/activate.R'); stopifnot(as.character(packageVersion('digest')) == '0.6.37')"
check "compiled source count distinguishes installed native code, pure R and cache hits" Rscript -e '
    source("renv/activate.R")
    source("/usr/local/share/renv-cache/pak.R")
    row <- list(acquisition = "source", library = dirname(find.package("digest")), package = "digest")
    stopifnot(renv_cache_compiled(row))
    row$acquisition <- "cache"
    stopifnot(!renv_cache_compiled(row))
    row$acquisition <- "source"
    row$library <- .Library
    row$package <- "datasets"
    stopifnot(!renv_cache_compiled(row))
'
check "runtime native restore does not invoke pak" \
    bash -c '! grep -Fq "[TEST] pak::pkg_install invoked" <<< "$1"' _ "$NATIVE_OUTPUT"

FIXTURE_DIR="$TEST_PROJECT_DIR/pakfixture"
LOCAL_REPO="$TEST_PROJECT_DIR/.localrepo"
mkdir -p "$FIXTURE_DIR/R" "$LOCAL_REPO/src/contrib"
cat > "$FIXTURE_DIR/DESCRIPTION" <<'EOF'
Package: pakfixture
Title: Minimal Pak Backend Integration Fixture
Version: 0.1.0
Authors@R: person("Test", "Fixture", email = "test@example.org", role = c("aut", "cre"))
Description: Minimal package used to exercise runtime pak installation.
License: GPL-3
Encoding: UTF-8
EOF
printf 'Repository: file://%s\n' "$LOCAL_REPO" >> "$FIXTURE_DIR/DESCRIPTION"
cat > "$FIXTURE_DIR/NAMESPACE" <<'EOF'
export(pakfixture_value)
EOF
cat > "$FIXTURE_DIR/R/value.R" <<'EOF'
pakfixture_value <- function() "installed"
EOF
R CMD build "$FIXTURE_DIR" --no-build-vignettes --no-manual >/dev/null
mv pakfixture_0.1.0.tar.gz "$LOCAL_REPO/src/contrib/"
Rscript -e "tools::write_PACKAGES('$LOCAL_REPO/src/contrib')"
printf 'RENV_CONFIG_REPOS_OVERRIDE=file://%s\n' "$LOCAL_REPO" >> .Renviron
printf 'RENV_CONFIG_PAK_ENABLED=FALSE\n' >> .Renviron
printf '\noptions(renv.config.pak.enabled = FALSE)\n' >> .Rprofile
cp .Renviron "$ORIGINAL_RENVIRON"
add_lockfile_package pakfixture 0.1.0
jq --arg url "file://$LOCAL_REPO" \
    '.R.Repositories += [{Name:"fixture", URL:$url}] | .Packages.pakfixture.Repository = "fixture"' \
    renv.lock > renv.lock.tmp
mv renv.lock.tmp renv.lock
PAK_OUTPUT="$(RENV_CONFIG_PAK_ENABLED=FALSE renv-cache-restore -r --pak -d "$TEST_PROJECT_DIR" 2>&1)" || {
    status=$?
    echo "$PAK_OUTPUT"
    exit "$status"
}
echo "$PAK_OUTPUT"
check "pak request reports why renvvv selected native renv" \
    grep -Fq "restore: complete; backend native (" <<< "$PAK_OUTPUT"
check "unsupported renv does not invoke pak" \
    bash -c '! grep -Fq "[TEST] pak::pkg_install invoked" <<< "$1"' _ "$PAK_OUTPUT"
check "native fallback installs the uncached locked package" \
    Rscript -e "source('renv/activate.R'); stopifnot(pakfixture::pakfixture_value() == 'installed')"
check "runtime renv version is reported after activation" \
    Rscript -e "source('renv/activate.R'); cat('Runtime renv version:', as.character(packageVersion('renv')), '\n')"
check "runtime backend selection does not modify project settings" \
    cmp -s "$TEST_PROJECT_DIR/.Renviron" "$ORIGINAL_RENVIRON"

# A failed update of one package is a partial update: exit status 2, the old version is kept.
mkdir -p "$FIXTURE_DIR/R"
sed -i 's/^Version: 0.1.0$/Version: 0.2.0/' "$FIXTURE_DIR/DESCRIPTION"
printf 'stop("intentional update failure")\n' > "$FIXTURE_DIR/R/value.R"
R CMD build "$FIXTURE_DIR" --no-build-vignettes --no-manual >/dev/null
mv pakfixture_0.2.0.tar.gz "$LOCAL_REPO/src/contrib/"
Rscript -e "tools::write_PACKAGES('$LOCAL_REPO/src/contrib')"
# Updates query getOption("repos"); the restore-only override would hide the fixture repository.
sed -i '/^RENV_CONFIG_REPOS_OVERRIDE=/d' .Renviron
printf '\noptions(repos = c(fixture = "file://%s", getOption("repos")))\n' "$LOCAL_REPO" >> .Rprofile
status=0
UPDATE_OUTPUT="$(renv-cache-restore -u -d "$TEST_PROJECT_DIR" 2>&1)" || status=$?
echo "$UPDATE_OUTPUT"
check "partial update exits with status 2" test "$status" -eq 2
check "update-only does not run restore" bash -c '! grep -Fq "Restore requested" <<< "$1"' _ "$UPDATE_OUTPUT"
check "partial update reports the failed package" bash -c \
    'grep -Eq "^\[INFO\] renvvv [0-9.]+ update: (partial|failed)" <<< "$1" && grep -Eq "^\[WARN\] Partial update; unresolved: .*pakfixture=" <<< "$1"' \
    _ "$UPDATE_OUTPUT"
check "failed update keeps the installed version" \
    Rscript -e "source('renv/activate.R'); stopifnot(pakfixture::pakfixture_value() == 'installed')"

(
    startup="$TEST_PROJECT_DIR/startup"
    export HOME="$startup/home"
    unset R_USER R_ENVIRON_USER
    mkdir -p "$HOME" "$startup/project/renv"
    cp "$ORIGINAL_LOCKFILE" "$startup/project/renv.lock"
    cp renv/activate.R "$startup/project/renv/"
    cd "$startup/project"
    printf '%s\n' 'source("renv/activate.R")' 'options(dcf.startup.profile = TRUE)' > .Rprofile
    printf '\n# Project-owned activation hook\n' >> renv/activate.R
    cat > "$startup/check.R" <<'EOF'
library <- normalizePath(Sys.getenv("DCF_TEST_LIBRARY"), mustWork = TRUE)
stopifnot(
    isTRUE(getOption("dcf.startup.profile")),
    identical(Sys.getenv("DCF_TEST_HOME"), Sys.getenv("DCF_EXPECT_HOME")),
    identical(Sys.getenv("DCF_TEST_PROJECT"), Sys.getenv("DCF_EXPECT_PROJECT")),
    startsWith(renv::paths$cache()[1L], paste0(Sys.getenv("DCF_EXPECT_CACHE"), "/")),
    identical(normalizePath(.libPaths()[1L]), library),
    identical(normalizePath(renv::paths$library()), library),
    as.character(getNamespaceVersion("renv")) == "1.3.1",
    identical(find.package("jsonlite"), file.path(library, "jsonlite")),
    as.character(packageVersion("jsonlite")) == "1.8.8",
    jsonlite::toJSON(1) == "[1]",
    startsWith(normalizePath(file.path(library, "jsonlite")), "/renv/runtime/cache/")
)
EOF
    for mode in absent unrelated masked override; do
        echo "Checking R, Rscript and CLI startup paths with $mode startup settings"
        export DCF_EXPECT_HOME="" DCF_EXPECT_PROJECT="" DCF_EXPECT_CACHE=/renv/runtime/cache
        expected_library_root=/renv/runtime/library
        case "$mode" in
            unrelated)
                printf 'DCF_TEST_HOME=home\n' > "$HOME/.Renviron"
                export DCF_EXPECT_HOME=home
                ;;
            masked)
                printf 'RENV_PATHS_CACHE=%s/home-cache\nRENV_PATHS_LIBRARY_ROOT=%s/home-library\n' \
                    "$startup" "$startup" >> "$HOME/.Renviron"
                printf 'DCF_TEST_PROJECT=project\n' > .Renviron
                export DCF_EXPECT_PROJECT=project
                ;;
            override)
                printf 'RENV_PATHS_CACHE=%s/override-cache:/renv/runtime/cache:/renv/cache\nRENV_PATHS_LIBRARY_ROOT=%s/override-library\n' \
                    "$startup" "$startup" >> .Renviron
                export DCF_EXPECT_PROJECT=project DCF_EXPECT_CACHE="$startup/override-cache"
                expected_library_root="$startup/override-library"
                ;;
        esac
        DCF_TEST_LIBRARY="$(Rscript --no-init-file -e 'cat(renv::paths$library())')"
        export DCF_TEST_LIBRARY
        case "$DCF_TEST_LIBRARY" in
            "$expected_library_root"/*) ;;
            *) echo "Unexpected project library: $DCF_TEST_LIBRARY" >&2; exit 1 ;;
        esac
        mkdir -p "$DCF_TEST_LIBRARY"
        for package in renv renvvv cli gitcreds BiocManager; do
            if [[ -e "$RENV_LIB_DIR/$package" && ! -e "$DCF_TEST_LIBRARY/$package" ]]; then
                cp -a "$RENV_LIB_DIR/$package" "$DCF_TEST_LIBRARY/"
            fi
        done
        rm -rf -- "$DCF_TEST_LIBRARY/jsonlite"
        files=(renv.lock renv/activate.R .Rprofile)
        [[ ! -e .Renviron ]] || files+=(.Renviron)
        [[ ! -e "$HOME/.Renviron" ]] || files+=("$HOME/.Renviron")
        sha256sum "${files[@]}" > "$startup/startup.sha"
        "${OFFLINE[@]}" renv-cache-restore --restore
        "${OFFLINE[@]}" R --slave -f "$startup/check.R"
        "${OFFLINE[@]}" Rscript "$startup/check.R"
        sha256sum -c "$startup/startup.sha"
        if [[ $mode == absent ]]; then
            test ! -e "$HOME/.Renviron"
        fi
        if [[ -z $DCF_EXPECT_PROJECT ]]; then
            test ! -e .Renviron
        fi
    done
    echo "Restoring with a custom profile that leaves renv inactive in ordinary R"
    printf '%s\n' 'options(dcf.startup.profile = TRUE)' > .Rprofile
    rm -rf -- "$DCF_TEST_LIBRARY/jsonlite"
    sha256sum renv.lock renv/activate.R .Rprofile .Renviron "$HOME/.Renviron" > "$startup/startup.sha"
    "${OFFLINE[@]}" renv-cache-restore --restore
    "${OFFLINE[@]}" Rscript -e 'source("renv/activate.R"); source(commandArgs(TRUE)[1L])' "$startup/check.R"
    sha256sum -c "$startup/startup.sha"

    echo "Using the matching image pin with an existing profile and no project renv"
    DCF_TEST_PIN="$(Rscript --no-init-file -e 'cat(as.character(packageVersion("renv")))')"
    export DCF_TEST_PIN
    jq --arg version "$DCF_TEST_PIN" '.Packages.renv.Version = $version' renv.lock > "$startup/image-pin.lock"
    cp "$startup/image-pin.lock" renv.lock
    mv "$DCF_TEST_LIBRARY/renv" "$startup/previous-renv"
    rm -rf -- "$DCF_TEST_LIBRARY/jsonlite"
    sha256sum renv.lock renv/activate.R .Rprofile .Renviron "$HOME/.Renviron" > "$startup/startup.sha"
    "${OFFLINE[@]}" renv-cache-restore --restore
    "${OFFLINE[@]}" Rscript -e '
        lib <- Sys.getenv("DCF_TEST_LIBRARY")
        stopifnot(as.character(packageVersion("renv", lib.loc = lib)) == Sys.getenv("DCF_TEST_PIN"),
                  as.character(packageVersion("jsonlite", lib.loc = lib)) == "1.8.8")'
    sha256sum -c "$startup/startup.sha"
)

# Clean up
cd /
rm -rf "$TEST_PROJECT_DIR"

echo "✅ All renv cache tests passed!"

# Report result
reportResults
