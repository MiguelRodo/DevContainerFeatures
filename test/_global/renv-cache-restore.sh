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

# Check that renv is installed
check "renv is installed" Rscript -e "if (!requireNamespace('renv', quietly = TRUE)) quit(status = 1)"

# Check that renvvv is installed
check "renvvv is installed" Rscript -e "if (!requireNamespace('renvvv', quietly = TRUE)) quit(status = 1)"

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
    mkdir -p profile/renv/profiles/analysis
    cp "$ORIGINAL_LOCKFILE" profile/renv/profiles/analysis/renv.lock
    printf 'analysis\n' > profile/renv/profile
    cd profile
    if env RENV_PATHS_LIBRARY_ROOT=/proc/renv-test-library renv-cache-restore --restore > preflight.log 2>&1; then
        echo "[ERROR] Profile restore accepted an unwritable effective library"
        exit 1
    fi
    check "preflight reports the profile-only lockfile" grep -Fq 'renv/profiles/analysis/renv.lock' preflight.log
    check "preflight reports the resolved profile library" grep -Eq 'Unwritable renv state/library: library=/proc/renv-test-library/.+/analysis/' preflight.log
    check "preflight didn't activate the project" test ! -e .Rprofile

    profile_library="$(RENV_PROFILE=analysis Rscript --no-init-file -e 'cat(renv::paths$library(project = getwd()))')"
    mkdir -p "$profile_library"
    ln -s "$(realpath "$PIN_LIBRARY/renv")" "$profile_library/renv"
    cp ../.Rprofile .
    cp ../renv/activate.R renv/
    check "CLI restores the profile-only lockfile" renv-cache-restore --restore
    check "profile activation loads its pinned renv and cached package" Rscript -e '
        stopifnot(Sys.getenv("RENV_PROFILE") == "analysis",
                  as.character(packageVersion("renv")) == "1.3.1",
                  as.character(packageVersion("jsonlite")) == "1.8.8",
                  jsonlite::toJSON(1) == "[1]",
                  startsWith(normalizePath(file.path(.libPaths()[1L], "jsonlite")), "/renv/runtime/cache/"))
    '
    check "profile-only restore preserves the lockfile" cmp -s renv/profiles/analysis/renv.lock "$ORIGINAL_LOCKFILE"
    check "profile-only restore does not create a root lockfile" test ! -e renv.lock
)

OLD_PIN_DIR="$TEST_PROJECT_DIR/old-pin"
mkdir "$OLD_PIN_DIR"
jq '.Packages |= {renv: (.renv | .Version = "1.0.3")}' "$ORIGINAL_LOCKFILE" > "$OLD_PIN_DIR/renv.lock"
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
check "old pin restores with the original library layout" \
    env -u RENV_PATHS_PREFIX renv-cache-restore --restore
check "fresh R uses the old pin from the unprefixed project library" env -u RENV_PATHS_PREFIX Rscript -e '
    lib <- file.path(getwd(), "library", "R-4.4", R.version$platform)
    stopifnot(as.character(getNamespaceVersion("renv")) == "1.0.3",
              normalizePath(.libPaths()[1]) == normalizePath(lib),
              normalizePath(getNamespaceInfo("renv", "path")) == normalizePath(file.path(lib, "renv")))'
check "prefix handling preserves the original lockfile" cmp -s renv.lock renv.lock.before
cd "$TEST_PROJECT_DIR"

echo "🧪 Checking init error handling..."
DISCOVERY_DIR=$(mktemp -d /tmp/renv-cache-init-discovery.XXXXXX)
DISCOVERY_TMPDIR=$(mktemp -d /tmp/renv-cache-init-discovery-tmp.XXXXXX)
cp "$ORIGINAL_LOCKFILE" "$DISCOVERY_DIR/renv.lock"
cp "$DISCOVERY_DIR/renv.lock" "$DISCOVERY_DIR/renv.lock.before"
printf 'if (TRUE {\n' > "$DISCOVERY_DIR/malformed.R"
printf 'preserve this sentinel\n' > "$DISCOVERY_DIR/.renv_init_targets"
cp "$DISCOVERY_DIR/.renv_init_targets" "$DISCOVERY_DIR/.renv_init_targets.before"
trap 'cd /; rm -rf -- "$TEST_PROJECT_DIR" "$DISCOVERY_DIR" "$DISCOVERY_TMPDIR" "$EMPTY_DIR" "$EMPTY_TMPDIR" "$INSTALL_DIR" "$INSTALL_TMPDIR" "$BOOTSTRAP_DIR" "$BOOTSTRAP_TMPDIR"' EXIT
if env TMPDIR="$DISCOVERY_TMPDIR" \
    renv-cache-init --directory "$DISCOVERY_DIR" > "$DISCOVERY_DIR/init-output" 2>&1; then
    echo "[ERROR] init unexpectedly succeeded with malformed R"
    cat "$DISCOVERY_DIR/init-output"
    exit 1
fi
check "malformed R discovery reports parse diagnostic" grep -Eiq "parse|unexpected|fatal|error" "$DISCOVERY_DIR/init-output"
check "malformed R reaches discovery phase" grep -Fq "Phase 2: Scanning dependencies" "$DISCOVERY_DIR/init-output"
check "malformed R stops before provisioning" bash -c \
    '! grep -Eq "Phase (3|4|5):" "$1"' _ "$DISCOVERY_DIR/init-output"
check "malformed R preserves existing lockfile" cmp -s "$DISCOVERY_DIR/renv.lock" "$DISCOVERY_DIR/renv.lock.before"
check "malformed R leaves no private target state" bash -c \
    '! find "$1" -name "renv-cache-init-targets.*" -print -quit | grep -q .' _ "$DISCOVERY_TMPDIR"
check "malformed R preserves old sentinel" cmp -s "$DISCOVERY_DIR/.renv_init_targets" "$DISCOVERY_DIR/.renv_init_targets.before"

EMPTY_DIR=$(mktemp -d /tmp/renv-cache-init-empty.XXXXXX)
EMPTY_TMPDIR=$(mktemp -d /tmp/renv-cache-init-empty-tmp.XXXXXX)
cp "$ORIGINAL_LOCKFILE" "$EMPTY_DIR/renv.lock"
cp "$EMPTY_DIR/renv.lock" "$EMPTY_DIR/renv.lock.before"
printf 'answer <- 1 + 1\n' > "$EMPTY_DIR/empty.R"
check "valid no-dependency project initializes" env TMPDIR="$EMPTY_TMPDIR" \
    renv-cache-init --directory "$EMPTY_DIR" > "$EMPTY_DIR/init-output" 2>&1
check "no-dependency project creates lockfile" test -f "$EMPTY_DIR/renv.lock"
check "no-dependency project leaves no private target state" bash -c \
    '! find "$1" -name "renv-cache-init-targets.*" -print -quit | grep -q .' _ "$EMPTY_TMPDIR"
check "no-dependency project lockfile remains valid JSON" Rscript -e \
    "jsonlite::fromJSON('$EMPTY_DIR/renv.lock')"

INSTALL_DIR=$(mktemp -d /tmp/renv-cache-init-install.XXXXXX)
INSTALL_TMPDIR=$(mktemp -d /tmp/renv-cache-init-install-tmp.XXXXXX)
cp "$ORIGINAL_LOCKFILE" "$INSTALL_DIR/renv.lock"
cp "$INSTALL_DIR/renv.lock" "$INSTALL_DIR/renv.lock.before"
printf 'library(jsonlite)\n' > "$INSTALL_DIR/fixture.R"
printf 'preserve this sentinel\n' > "$INSTALL_DIR/.renv_init_targets"
cp "$INSTALL_DIR/.renv_init_targets" "$INSTALL_DIR/.renv_init_targets.before"
mkdir -p "$INSTALL_DIR/renv"
cat > "$INSTALL_DIR/renv/activate.R" <<'EOF'
if (requireNamespace("renvvv", quietly = TRUE)) {
  trace("renvvv_install", where = asNamespace("renvvv"),
        tracer = quote(stop("injected provisioning failure")), print = FALSE)
} else {
  stop("test setup: renvvv is not visible")
}
EOF
check "provisioning fixture has renvvv visible after activation" bash -c \
    'cd "$1" && Rscript -e "source(\"renv/activate.R\"); if (!requireNamespace(\"renvvv\", quietly = TRUE)) quit(status=1)"' _ "$INSTALL_DIR"
if env TMPDIR="$INSTALL_TMPDIR" \
    renv-cache-init --directory "$INSTALL_DIR" > "$INSTALL_DIR/init-output" 2>&1; then
    echo "[ERROR] init unexpectedly succeeded after provisioning failure"
    cat "$INSTALL_DIR/init-output"
    exit 1
fi
check "provisioning fixture activation reaches renvvv" grep -Fq "renvvv" "$INSTALL_DIR/init-output"
check "provisioning failure reports intended phase" grep -Fq "injected provisioning failure" "$INSTALL_DIR/init-output"
check "provisioning failure stops before snapshot" bash -c \
    '! grep -q "Phase 5: Snapshotting" "$1"' _ "$INSTALL_DIR/init-output"
check "provisioning failure leaves no private target state" bash -c \
    '! find "$1" -name "renv-cache-init-targets.*" -print -quit | grep -q .' _ "$INSTALL_TMPDIR"
check "provisioning failure preserves existing lockfile" cmp -s "$INSTALL_DIR/renv.lock" "$INSTALL_DIR/renv.lock.before"
check "provisioning fixture preserves old sentinel" bash -c \
    'cmp -s "$1/.renv_init_targets" "$1/.renv_init_targets.before"' _ "$INSTALL_DIR"

BOOTSTRAP_DIR=$(mktemp -d /tmp/renv-cache-init-bootstrap.XXXXXX)
BOOTSTRAP_TMPDIR=$(mktemp -d /tmp/renv-cache-init-bootstrap-tmp.XXXXXX)
cp "$ORIGINAL_LOCKFILE" "$BOOTSTRAP_DIR/renv.lock"
cp "$BOOTSTRAP_DIR/renv.lock" "$BOOTSTRAP_DIR/renv.lock.before"
printf 'library(jsonlite)\n' > "$BOOTSTRAP_DIR/fixture.R"
mkdir -p "$BOOTSTRAP_DIR/renv"
cat > "$BOOTSTRAP_DIR/renv/activate.R" <<'EOF'
requireNamespace <- function(package, ..., quietly = FALSE) {
  if (identical(package, "renvvv")) FALSE else base::requireNamespace(package, quietly = quietly)
}
trace("install", where = asNamespace("renv"),
      tracer = quote(stop("injected renv bootstrap failure")), print = FALSE)
if (requireNamespace("remotes", quietly = TRUE)) {
  trace("install_github", where = asNamespace("remotes"),
        tracer = quote(stop("injected remotes bootstrap failure")), print = FALSE)
}
install.packages <- function(...) stop("injected package download failure")
EOF
if env TMPDIR="$BOOTSTRAP_TMPDIR" \
    renv-cache-init --directory "$BOOTSTRAP_DIR" > "$BOOTSTRAP_DIR/init-output" 2>&1; then
    echo "[ERROR] init unexpectedly succeeded after bootstrap failure"
    cat "$BOOTSTRAP_DIR/init-output"
    exit 1
fi
check "bootstrap fixture reports intended failure" grep -Eiq "injected (renv bootstrap|remotes bootstrap|package download) failure" "$BOOTSTRAP_DIR/init-output"
check "bootstrap failure stops before provisioning" bash -c \
    '! grep -Eq "Phase (4|5):" "$1"' _ "$BOOTSTRAP_DIR/init-output"
check "bootstrap failure leaves no private target state" bash -c \
    '! find "$1" -name "renv-cache-init-targets.*" -print -quit | grep -q .' _ "$BOOTSTRAP_TMPDIR"
check "bootstrap failure preserves existing lockfile" cmp -s "$BOOTSTRAP_DIR/renv.lock" "$BOOTSTRAP_DIR/renv.lock.before"

rm -rf -- "$DISCOVERY_DIR" "$DISCOVERY_TMPDIR" "$EMPTY_DIR" "$EMPTY_TMPDIR" \
    "$INSTALL_DIR" "$INSTALL_TMPDIR" "$BOOTSTRAP_DIR" "$BOOTSTRAP_TMPDIR"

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
check "released renv reports why pak fell back to native" \
    grep -Fq "lacks pak cache population and cache-first restore" <<< "$PAK_OUTPUT"
check "unsupported renv does not invoke pak" \
    bash -c '! grep -Fq "[TEST] pak::pkg_install invoked" <<< "$1"' _ "$PAK_OUTPUT"
check "native fallback installs the uncached locked package" \
    Rscript -e "source('renv/activate.R'); stopifnot(pakfixture::pakfixture_value() == 'installed')"
check "runtime renv version is reported after activation" \
    Rscript -e "source('renv/activate.R'); cat('Runtime renv version:', as.character(packageVersion('renv')), '\n')"
check "runtime backend selection does not modify project settings" \
    cmp -s "$TEST_PROJECT_DIR/.Renviron" "$ORIGINAL_RENVIRON"

# Clean up
cd /
rm -rf "$TEST_PROJECT_DIR"

echo "✅ All renv cache tests passed!"

# Report result
reportResults
