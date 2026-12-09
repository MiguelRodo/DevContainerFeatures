#!/bin/bash

# Test file for renv-cache feature with renvvv integration
#
# This test file is executed against a running container constructed
# from the value of 'renv-cache' in the tests/_global/scenarios.json file.
#
# This test can be run with the following command (from the root of this repo)
#    devcontainer features test --global-scenarios-only .

set -e

# Optional: Import test library bundled with the devcontainer CLI
source dev-container-features-test-lib

# Feature-specific tests
# The 'check' command comes from the dev-container-features-test-lib.

# Check that R is available
check "R is installed" bash -c "command -v R"
check "Rscript is available" bash -c "command -v Rscript"

# Check that renv-cache scripts are installed
check "renv-cache-restore exists" bash -c "test -f /usr/local/bin/renv-cache-restore"
check "renv-cache-restore is executable" bash -c "test -x /usr/local/bin/renv-cache-restore"
check "renv-cache lockfile helper exists" bash -c "test -f /usr/local/share/renv-cache/lockfile.R"

# Verify that session-time token management scripts are NOT installed by renv-cache
# (this functionality is now provided by the separate github-tokens feature)
check "renv-cache-github-pat not installed by renv-cache" bash -c "! test -f /usr/local/bin/renv-cache-github-pat"
check "renv-cache-bashrc-d not installed by renv-cache" bash -c "! test -f /usr/local/bin/renv-cache-bashrc-d"

# Check that renvvv is installed
check "renvvv is installed" Rscript -e "if (!requireNamespace('renvvv', quietly = TRUE)) quit(status = 1)"

# Check that remotes is installed (required for installing renvvv)
check "remotes is installed" Rscript -e "if (!requireNamespace('remotes', quietly = TRUE)) quit(status = 1)"

# Check that renv is installed
check "renv is installed" Rscript -e "if (!requireNamespace('renv', quietly = TRUE)) quit(status = 1)"

(
    fixture="$(mktemp -d /tmp/renv-startup.XXXXXX)"
    trap 'cd /; rm -rf -- "$fixture"' EXIT
    export HOME="$fixture/home" R_LIBS="$fixture/ordinary-r-library"
    mkdir -p "$HOME" "$R_LIBS" "$fixture/project"
    cd "$fixture/project"
    site="$(Rscript --vanilla -e 'cat(file.path(R.home(), "etc", "Renviron.site"))')"
    cp "$site" "$fixture/site.before"

    defaults='
        cache <- renv::paths$cache()
        stopifnot(length(cache) == 2L,
                  startsWith(cache[1L], "/renv/runtime/cache/"),
                  startsWith(cache[2L], "/renv/cache/"),
                  file.exists(file.path(cache[2L], ".renvignore")),
                  startsWith(renv::paths$library(project = getwd()), "/renv/runtime/library/"),
                  identical(renv::paths$root(), "/renv/runtime/state"),
                  Sys.getenv("R_LIBS") %in% .libPaths())
    '
    check "plain Rscript uses image defaults without a home startup file" Rscript -e "$defaults"
    printf 'RENV_TEST_HOME=home\n' > "$HOME/.Renviron"
    cp "$HOME/.Renviron" "$fixture/home.before"
    check "ordinary R uses the same defaults and loads the unrelated home file" R --slave -e \
        "$defaults stopifnot(Sys.getenv('RENV_TEST_HOME') == 'home')"
    printf 'RENV_TEST_PROJECT=project\n' > .Renviron
    check "an unrelated project file masks home without changing renv defaults" Rscript -e \
        "$defaults stopifnot(Sys.getenv('RENV_TEST_PROJECT') == 'project', !nzchar(Sys.getenv('RENV_TEST_HOME')))"

    export RENV_PATHS_CACHE="$fixture/exported/cache:/renv/cache"
    check "a launch export survives an unrelated project file" Rscript -e \
        'stopifnot(grepl("/exported/cache/", renv::paths$cache()[1L], fixed = TRUE))'
    printf 'RENV_PATHS_CACHE=%s/project-cache:/renv/cache\n' "$fixture" >> .Renviron
    cp .Renviron "$fixture/project.before"
    check "an intentional project setting can override a launch export" Rscript -e \
        'stopifnot(grepl("/project-cache/", renv::paths$cache()[1L], fixed = TRUE))'
    check "an explicit user environment file is selected instead of the project file" \
        env R_ENVIRON_USER="$HOME/.Renviron" Rscript -e \
        'stopifnot(Sys.getenv("RENV_TEST_HOME") == "home",
                   grepl("/exported/cache/", renv::paths$cache()[1L], fixed = TRUE))'
    check "vanilla startup skips the site and user defaults" \
        env -u RENV_PATHS_CACHE Rscript --vanilla -e \
        'stopifnot(!nzchar(Sys.getenv("RENV_PATHS_ROOT")), !nzchar(Sys.getenv("RENV_TEST_PROJECT")))'
    check "home startup file is unchanged" cmp -s "$HOME/.Renviron" "$fixture/home.before"
    check "project startup file is unchanged" cmp -s .Renviron "$fixture/project.before"
    check "site defaults are unchanged" cmp -s "$site" "$fixture/site.before"
)

check "pak selection reports unsupported and unavailable backends" Rscript -e '
  source("/usr/local/share/renv-cache/pak.R")
  stopifnot(
    grepl("configuration API", renv_cache_pak_reason(NULL, "0.16.0", "1.0.0", FALSE)),
    grepl("renv is older", renv_cache_pak_reason(function() TRUE, "1.0.0", "1.0.0", FALSE)),
    grepl("lacks pak cache", renv_cache_pak_reason(function() TRUE, "1.3.1", "0.11.2", FALSE)),
    grepl("unavailable", renv_cache_pak_reason(function() TRUE, "1.3.1.9000", NA_character_, TRUE)),
    grepl("pak 0.8.0", renv_cache_pak_reason(function() TRUE, "1.3.1.9000", "0.8.0", TRUE)),
    is.null(renv_cache_pak_reason(function() TRUE, "1.3.1.9000", "0.9.0", TRUE))
  )
  options(renv.config.pak.enabled = TRUE)
  Sys.setenv(RENV_CONFIG_PAK_ENABLED = "TRUE")
  renv_cache_select_backend(FALSE)
  stopifnot(identical(getOption("renv.config.pak.enabled"), FALSE),
            identical(Sys.getenv("RENV_CONFIG_PAK_ENABLED"), "FALSE"))
'

cat > /tmp/renv-cache-lockfile-test.R <<'EOF'
source("/usr/local/share/renv-cache/lockfile.R")

exclude_lock <- tempfile(fileext = ".lock")
writeLines(c(
  "{",
  "  \"R\": {\"Version\": \"4.4.0\", \"Repositories\": [{\"Name\": \"CRAN\", \"URL\": \"https://cloud.r-project.org\"}]},",
  "  \"Packages\": {",
  "    \"skip\": {\"Package\": \"skip\", \"Version\": \"1.0.0\", \"Source\": \"Repository\", \"Repository\": \"CRAN\"},",
  "    \"child\": {\"Package\": \"child\", \"Version\": \"1.0.0\", \"Source\": \"Repository\", \"Repository\": \"CRAN\", \"Requirements\": [\"skip\"]},",
  "    \"grandchild\": {\"Package\": \"grandchild\", \"Version\": \"1.0.0\", \"Source\": \"Repository\", \"Repository\": \"CRAN\", \"Requirements\": [\"child\"]},",
  "    \"keep\": {\"Package\": \"keep\", \"Version\": \"1.0.0\", \"Source\": \"Repository\", \"Repository\": \"CRAN\"}",
  "  }",
  "}"
), exclude_lock)

exclude_result <- renv_cache_exclude_packages(renv::lockfile_read(exclude_lock), "skip")
stopifnot(
  setequal(exclude_result$skipped, c("skip", "child", "grandchild")),
  identical(names(exclude_result$lockfile$Packages), "keep"),
  isTRUE(exclude_result$write_lockfile)
)
renv::lockfile_write(exclude_result$lockfile, exclude_lock)
stopifnot(identical(names(renv::lockfile_read(exclude_lock)$Packages), "keep"))

force_lock <- tempfile(fileext = ".lock")
writeLines(c(
  "{",
  "  \"R\": {\"Version\": \"4.4.0\", \"Repositories\": [{\"Name\": \"CRAN\", \"URL\": \"https://cloud.r-project.org\"}]},",
  "  \"Packages\": {",
  "    \"renv\": {\"Package\": \"renv\", \"Version\": \"1.0.0\", \"Source\": \"Repository\", \"Repository\": \"CRAN\"},",
  "    \"cached\": {\"Package\": \"cached\", \"Version\": \"1.0.0\", \"Source\": \"Repository\", \"Repository\": \"CRAN\", \"Hash\": \"old\"},",
  "    \"present\": {\"Package\": \"present\", \"Version\": \"1.0.0\", \"Source\": \"CRAN\", \"Hash\": \"present-old\"},",
  "    \"githubpkg\": {\"Package\": \"githubpkg\", \"Version\": \"1.0.0\", \"Source\": \"GitHub\", \"RemoteUsername\": \"example\", \"RemoteRepo\": \"githubpkg\", \"Hash\": \"github-old\"}",
  "  }",
  "}"
), force_lock)

cache_path <- tempfile("renv-cache-")
dir.create(file.path(cache_path, "renv", "2.0.0", "hash-renv"), recursive = TRUE)
dir.create(file.path(cache_path, "cached", "1.5.0", "hash-15"), recursive = TRUE)
dir.create(file.path(cache_path, "cached", "2.0.0", "hash-20"), recursive = TRUE)
dir.create(file.path(cache_path, "present", "1.0.0", "present-hash"), recursive = TRUE)
dir.create(file.path(cache_path, "present", "2.0.0", "present-newer"), recursive = TRUE)
dir.create(file.path(cache_path, "githubpkg", "3.0.0", "github-newer"), recursive = TRUE)

force_result <- renv_cache_force_cached_versions(renv::lockfile_read(force_lock), cache_path)
stopifnot(
  isTRUE(force_result$changed),
  identical(force_result$lockfile$Packages$renv$Version, "1.0.0"),
  identical(force_result$lockfile$Packages$cached$Version, "2.0.0"),
  identical(force_result$lockfile$Packages$cached$Hash, "hash-20"),
  identical(force_result$lockfile$Packages$present$Version, "1.0.0"),
  identical(force_result$lockfile$Packages$present$Hash, "present-old"),
  identical(force_result$lockfile$Packages$githubpkg$Version, "1.0.0"),
  identical(force_result$lockfile$Packages$githubpkg$Hash, "github-old")
)
renv::lockfile_write(force_result$lockfile, force_lock)
force_roundtrip <- renv::lockfile_read(force_lock)
stopifnot(
  identical(force_roundtrip$Packages$cached$Version, "2.0.0"),
  identical(force_roundtrip$Packages$cached$Hash, "hash-20")
)

# Multi-path cache support (colon-separated RENV_PATHS_CACHE)
cache_path_2 <- tempfile("renv-cache-second-")
dir.create(file.path(cache_path_2, "cached", "2.5.0", "hash-25"), recursive = TRUE)
multi_lock_data <- force_roundtrip
multi_lock_data$Packages$cached$Version <- "1.0.0"
multi_result <- renv_cache_force_cached_versions(
  multi_lock_data,
  c(cache_path, cache_path_2)
)
stopifnot(
  isTRUE(multi_result$changed),
  identical(multi_result$lockfile$Packages$cached$Version, "2.5.0"),
  identical(multi_result$lockfile$Packages$cached$Hash, "hash-25")
)
EOF

check "lockfile transformations use public renv round-trips" Rscript /tmp/renv-cache-lockfile-test.R
rm -f /tmp/renv-cache-lockfile-test.R

# Test that renv-restore and copy-lockfile help work
check "restore help works" bash -c "/usr/local/bin/renv-cache-restore --help"
check "copy-lockfile help works" bash -c "/usr/local/bin/renv-cache-copy-lockfile --help"
check "build snapshot can be exported" renv-cache-copy-lockfile /tmp/renv-build.lock
check "exported build snapshot is valid" Rscript -e 'lock <- renv::lockfile_read("/tmp/renv-build.lock"); stopifnot(length(lock$Packages) > 0)'

project_dir="$(mktemp -d)"
cat > "$project_dir/renv.lock" <<'EOF'
{"R":{"Version":"4.4.0","Repositories":[{"Name":"CRAN","URL":"https://cloud.r-project.org"}]},"Packages":{"renv":{"Package":"renv","Version":"999.0.0","Source":"Repository","Repository":"CRAN"}}}
EOF
cp "$project_dir/renv.lock" "$project_dir/original.lock"
if env http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 \
    HTTP_PROXY=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 \
    ALL_PROXY=http://127.0.0.1:9 NO_PROXY= no_proxy= R_DEFAULT_INTERNET_TIMEOUT=5 \
    renv-cache-restore --restore --directory "$project_dir" > "$project_dir/output" 2>&1; then
    echo "Restore unexpectedly succeeded without the pinned renv version"
    exit 1
fi
check "failed renv pin does not fall back or activate" bash -c \
    '! grep -Eq "Falling back to latest renv|Activating project" "$1"' _ "$project_dir/output"
check "failed renv pin preserves lockfile" cmp -s "$project_dir/renv.lock" "$project_dir/original.lock"
rm -rf "$project_dir"

# Report result
# If any of the checks above exited with a non-zero exit code, the test will fail.
reportResults
