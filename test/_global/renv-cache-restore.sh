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
printf 'RENV_PATHS_ROOT=%s/.renv-root\n' "$TEST_PROJECT_DIR" > .Renviron

# Initialize renv project
echo "🔧 Initializing renv project..."
Rscript -e "renv::activate()"

# Restore packages using renv (this should populate the cache)
echo "⬇️  Restoring packages from renv.lock..."
Rscript -e "renv::restore(prompt = FALSE)"

# Check that jsonlite was installed
check "jsonlite installed after restore" Rscript -e "if (!requireNamespace('jsonlite', quietly = TRUE)) quit(status = 1)"

# Verify that the package exists in the renv cache
echo "🔍 Checking renv cache contents..."
CACHE_DIR="/renv/cache"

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
    /workspaces/.local/lib/R/library/*) ;;
    *)
        echo "[ERROR] Refusing to modify unexpected project library: $RENV_LIB_DIR" >&2
        exit 1
        ;;
esac
check "project library path is under the configured workspace library root" bash -c \
    'case "$1" in /workspaces/.local/lib/R/library/*) test -d "$1" ;; *) false ;; esac' _ "$RENV_LIB_DIR"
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
    'test -L "$1/jsonlite" && case "$(readlink -f "$1/jsonlite")" in /renv/cache/*/jsonlite/1.8.8/*/jsonlite) true ;; *) false ;; esac' _ "$RENV_LIB_DIR"
check "jsonlite was loaded from the project library" env RENV_TEST_LIBRARY="$RENV_LIB_DIR" \
    Rscript --slave -e 'expected <- file.path(Sys.getenv("RENV_TEST_LIBRARY"), "jsonlite"); stopifnot(identical(find.package("jsonlite", quiet = TRUE), expected)); library(jsonlite); stopifnot(is.character(toJSON(list(a = 1))))'
check "restore did not modify the lockfile" cmp -s renv.lock "$ORIGINAL_LOCKFILE"
check "restored jsonlite version matches lockfile" Rscript -e \
    "stopifnot(as.character(packageVersion('jsonlite')) == '1.8.8')"

# Verify the cache directory has appropriate permissions
check "renv cache has correct permissions" bash -c "test -r $CACHE_DIR && test -w $CACHE_DIR && test -x $CACHE_DIR"

# Test that we can use the installed package
echo "🧪 Testing installed package functionality..."
check "jsonlite can be loaded and used" Rscript -e "library(jsonlite); x <- toJSON(list(a=1, b=2)); if(is.null(x)) quit(status=1)"

run_runtime_backend_checks() {
    local project_dir fixture_dir local_repo local_repo_contrib renv_version r_version
    project_dir="$TEST_PROJECT_DIR/.runtime-backends"
    local_repo="$project_dir/.localrepo"
    local_repo_contrib="$local_repo/src/contrib"
    mkdir -p "$local_repo_contrib"
    cd "$project_dir"

    create_fixture() {
        local name="$1"
        fixture_dir="$project_dir/$name"
        mkdir -p "$fixture_dir/R"
        cat > "$fixture_dir/DESCRIPTION" <<EOF
Package: $name
Title: Minimal Runtime Backend Fixture
Version: 0.1.0
Authors@R: person("Test", "Fixture", email = "test@example.org", role = c("aut", "cre"))
Description: Minimal package used to exercise runtime backend selection.
License: GPL-3
Encoding: UTF-8
EOF
        printf 'export(%s_value)\n' "$name" > "$fixture_dir/NAMESPACE"
        printf '%s_value <- function() "installed"\n' "$name" > "$fixture_dir/R/value.R"
        R CMD build "$fixture_dir" --no-build-vignettes --no-manual >/dev/null
        mv "${name}_0.1.0.tar.gz" "$local_repo_contrib/"
    }

    create_fixture nativefixture
    create_fixture pakfixture
    Rscript -e "tools::write_PACKAGES('$local_repo_contrib')"
    renv_version="$(Rscript --slave -e 'cat(as.character(packageVersion("renv")))')"
    r_version="$(Rscript --slave -e 'cat(as.character(getRversion()))')"
    cat > renv.lock <<EOF
{
  "R": {
    "Version": "$r_version",
    "Repositories": [{"Name": "CRAN", "URL": "https://cloud.r-project.org"}]
  },
  "Packages": {}
}
EOF
    printf 'RENV_PATHS_ROOT=%s/.renv-root\nRENV_CONFIG_REPOS_OVERRIDE=file://%s\nRENV_CONFIG_PAK_ENABLED=TRUE\n' \
        "$project_dir" "$local_repo" > .Renviron
    Rscript -e "renv::activate()"
    cp .Renviron .Renviron.original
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
        jq --arg name "$name" \
            '.Packages[$name] = {Package: $name, Version: "0.1.0", Source: "Repository", Repository: "CRAN", Requirements: ["R"]}' \
            renv.lock > renv.lock.tmp
        mv renv.lock.tmp renv.lock
    }

    add_lockfile_package nativefixture
    local native_output
    native_output="$(RENV_CONFIG_PAK_ENABLED=TRUE renv-cache-restore --restore --directory "$project_dir" 2>&1)" || {
        local status=$?
        echo "$native_output"
        exit "$status"
    }
    echo "$native_output"
    check "runtime native restore installs the local fixture" \
        Rscript -e "source('renv/activate.R'); stopifnot(nativefixture::nativefixture_value() == 'installed')"
    check "runtime native restore ignores inherited pak settings" \
        bash -c '! grep -Fq "[TEST] pak::pkg_install invoked" <<< "$1"' _ "$native_output"
    check "runtime native restore preserves project settings" \
        cmp -s .Renviron .Renviron.original

    printf 'RENV_CONFIG_PAK_ENABLED=FALSE\n' >> .Renviron
    cp .Renviron .Renviron.original
    printf '\noptions(renv.config.pak.enabled = FALSE)\n' >> .Rprofile
    add_lockfile_package pakfixture
    local pak_output
    pak_output="$(RENV_CONFIG_PAK_ENABLED=FALSE renv-cache-restore --restore --pak --directory "$project_dir" 2>&1)" || {
        local status=$?
        echo "$pak_output"
        exit "$status"
    }
    echo "$pak_output"
    check "runtime pak restore invokes pak for the local fixture" \
        bash -c 'grep -Fq "[TEST] pak::pkg_install invoked" <<< "$1"' _ "$pak_output"
    check "runtime pak restore installs the local fixture" \
        Rscript -e "source('renv/activate.R'); stopifnot(pakfixture::pakfixture_value() == 'installed')"
    check "runtime renv version remains at the project pin" \
        env RENV_EXPECTED_VERSION="$renv_version" Rscript -e \
        'source("renv/activate.R"); stopifnot(as.character(packageVersion("renv")) == Sys.getenv("RENV_EXPECTED_VERSION"))'
    check "runtime backend selection does not modify project settings" \
        cmp -s .Renviron .Renviron.original
}

run_runtime_backend_checks

# Clean up
cd /
rm -rf "$TEST_PROJECT_DIR"

echo "✅ All renv cache tests passed!"

# Report result
reportResults
