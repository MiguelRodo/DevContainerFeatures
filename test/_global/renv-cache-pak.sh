#!/bin/bash

# Test file for renv-cache feature with pak integration
#
# Verifies that the renv global cache is correctly populated and accessible
# when pak is used as the renv installation backend (usePak=true).
#
# This test can be run with the following command (from the root of this repo)
#    devcontainer features test --global-scenarios-only . --filter renv-cache-pak

set -e

source dev-container-features-test-lib

echo "🧪 Testing renv-cache with pak backend"

# Basic availability checks
check "R is installed" bash -c "command -v R"
check "Rscript is available" bash -c "command -v Rscript"
check "renv is installed" Rscript -e "if (!requireNamespace('renv', quietly = TRUE)) quit(status = 1)"
check "renvvv is installed" Rscript -e "if (!requireNamespace('renvvv', quietly = TRUE)) quit(status = 1)"
check "pak is installed" Rscript -e "if (!requireNamespace('pak', quietly = TRUE)) quit(status = 1)"

# Check that renv cache directory exists and is writable
check "renv cache directory exists" test -d "/renv/cache"
check "renv cache directory is writable" test -w "/renv/cache"

# Print renv cache path for debugging
echo "🔍 Checking renv cache configuration..."
Rscript -e "cat('RENV_PATHS_CACHE:', renv::paths\$cache(), '\n')"

# Create a test project with a simple renv.lock file
echo "📦 Creating test project with renv.lock..."
TEST_PROJECT_DIR="$(mktemp -d /tmp/renv-pak-project.XXXXXX)"
trap 'cd /; rm -rf -- "$TEST_PROJECT_DIR"' EXIT
cd "$TEST_PROJECT_DIR"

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
    },
    "renv": {
      "Package": "renv",
      "Version": "1.0.3",
      "Source": "Repository",
      "Repository": "CRAN",
      "Requirements": [
        "utils"
      ],
      "Hash": "26d0fd4d4b4a9a9e17c7a4b7c60a57e7"
    }
  }
}
EOF

check "renv.lock file created" test -f "$TEST_PROJECT_DIR/renv.lock"
printf 'RENV_PATHS_ROOT=%s/.renv-root\n' "$TEST_PROJECT_DIR" > .Renviron

# Initialize renv project
echo "🔧 Initializing renv project..."
Rscript -e "renv::activate()"

# Restore packages using pak backend
echo "⬇️  Restoring packages with pak backend (RENV_CONFIG_PAK_ENABLED=TRUE)..."
RENV_CONFIG_PAK_ENABLED=TRUE Rscript -e "
    tryCatch(
        renv::restore(prompt = FALSE),
        error = function(e) {
            message('[WARN] restore failed: ', e)
            quit(status = 1)
        }
    )
"

# Check that jsonlite was installed
check "jsonlite installed after pak restore" Rscript -e "if (!requireNamespace('jsonlite', quietly = TRUE)) quit(status = 1)"

# Rehash the renv cache (mirrors what `restore` does with --pak)
echo "🔄 Rehashing renv cache..."
Rscript -e "
    tryCatch(
        { renv::rehash(); message('[OK] rehash complete.') },
        error = function(e) message('[WARN] rehash failed: ', e)
    )
"

# Verify the package is in the renv cache
echo "🔍 Checking renv cache contents after pak restore..."
CACHE_DIR="/renv/cache"
check "jsonlite exists in renv cache after pak restore" bash -c "find $CACHE_DIR -type d -name 'jsonlite' | grep -q jsonlite"

echo "✅ Found jsonlite in cache:"
find "$CACHE_DIR" -type d -name 'jsonlite' | head -5

# Simulate what happens at container startup: renv looks up the cache
echo "🧹 Testing cache-based restoration (simulating container startup)..."
RENV_LIB_DIR="$(Rscript --slave -e 'cat("RENV_TEST_LIBRARY=", renv::paths$library(), "\n", sep="")' |
    sed -n 's/^RENV_TEST_LIBRARY=//p')"
RENV_LIB_DIR="$(realpath -e -- "$RENV_LIB_DIR")"
case "$RENV_LIB_DIR" in
    /workspaces/.local/lib/R/library/*) ;;
    *) echo "[ERROR] Refusing to modify unexpected project library: $RENV_LIB_DIR" >&2; exit 1 ;;
esac
check "jsonlite is in the project library" test -d "$RENV_LIB_DIR/jsonlite"
rm -rf -- "$RENV_LIB_DIR/jsonlite"
check "jsonlite removed from project library" test ! -e "$RENV_LIB_DIR/jsonlite"

# Re-activate so renv re-establishes library paths
Rscript -e "renv::activate()"

# Restore again - should link from cache without downloading
echo "⬇️  Restoring from cache (pak backend)..."
env RENV_CONFIG_REPOS_OVERRIDE="file:///nonexistent-renv-test-repository" \
    http_proxy="http://127.0.0.1:9" https_proxy="http://127.0.0.1:9" \
    HTTP_PROXY="http://127.0.0.1:9" HTTPS_PROXY="http://127.0.0.1:9" \
    ALL_PROXY="http://127.0.0.1:9" NO_PROXY="" no_proxy="" \
    RENV_CONFIG_PAK_ENABLED=FALSE Rscript -e "
    tryCatch(
        renv::restore(prompt = FALSE),
        error = function(e) {
            message('[WARN] restore from cache failed: ', e)
            quit(status = 1)
        }
    )
"

check "jsonlite restored from renv cache" Rscript -e "if (!requireNamespace('jsonlite', quietly = TRUE)) quit(status = 1)"
check "restored package links to the cache" bash -c \
    'test -L "$1/jsonlite" && case "$(readlink -f "$1/jsonlite")" in /renv/cache/*/jsonlite) true ;; *) false ;; esac' _ "$RENV_LIB_DIR"

# Verify the cache has correct permissions
check "renv cache is readable and executable" bash -c "test -r $CACHE_DIR && test -x $CACHE_DIR"

# Verify we can actually use the installed package
check "jsonlite usable after pak-based restore" Rscript -e "library(jsonlite); x <- toJSON(list(a=1, b=2)); if(is.null(x)) quit(status=1)"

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
PAK_OUTPUT="$(RENV_CONFIG_PAK_ENABLED=FALSE renv-cache-restore -r --pak -d "$TEST_PROJECT_DIR" 2>&1)" || {
    status=$?
    echo "$PAK_OUTPUT"
    exit "$status"
}
echo "$PAK_OUTPUT"
check "runtime pak restore invokes pak for an uncached package" \
    bash -c 'grep -Fq "[TEST] pak::pkg_install invoked" <<< "$1"' _ "$PAK_OUTPUT"
check "runtime pak restore installs the uncached locked package" \
    Rscript -e "source('renv/activate.R'); stopifnot(pakfixture::pakfixture_value() == 'installed')"
check "runtime pak-installed package is synchronized to the cache" \
    bash -c 'find "$1" -type d -path "*/pakfixture/0.1.0/*/pakfixture" -print -quit | grep -q .' _ "$TEST_PROJECT_DIR/.runtime-cache"
check "runtime renv matches the project lockfile pin after activation" \
    Rscript -e "source('renv/activate.R'); stopifnot(as.character(packageVersion('renv')) == '1.0.3')"
check "runtime backend selection does not modify project settings" \
    cmp -s "$TEST_PROJECT_DIR/.Renviron" "$ORIGINAL_RENVIRON"

# Clean up
cd /
rm -rf "$TEST_PROJECT_DIR"

echo "✅ All pak cache tests passed!"

reportResults
