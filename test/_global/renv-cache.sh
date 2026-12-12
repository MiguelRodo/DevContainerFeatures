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
                  startsWith(renv::paths$root(), "/renv/runtime/state/"),
                  grepl(R.version$platform, basename(renv::paths$root()), fixed = TRUE),
                  identical(basename(renv::paths$root()), basename(Sys.getenv("RENV_PATHS_LIBRARY_ROOT"))),
                  Sys.getenv("R_LIBS") %in% .libPaths())
    '
    check "plain Rscript uses image defaults without a home startup file" Rscript -e "$defaults"
    check "one runtime override relocates every writable path and retains the baked cache" \
        env RENV_CACHE_RUNTIME="$fixture/persistent" Rscript -e '
            root <- Sys.getenv("RENV_CACHE_RUNTIME")
            stopifnot(startsWith(renv::paths$cache()[1L], file.path(root, "cache/")),
                      startsWith(renv::paths$cache()[2L], "/renv/cache/"),
                      startsWith(renv::paths$library(), file.path(root, "library/")),
                      startsWith(renv::paths$sandbox(), file.path(root, "sandbox/")),
                      startsWith(renv::paths$root(), file.path(root, "state")))
        '
    check "development gates binaries on supported APIs and rejects invalid tool pins" \
        Rscript -e '
            source("/usr/local/share/renv-cache/pak.R")
            policy <- function(binary_policy) NULL
            engine <- function(strict, retry) NULL
            args <- list(prefer_binaries = FALSE)
            dev <- renv_cache_development_args(args, policy, "exact_or_newer", engine)
            stopifnot(dev$binary_policy == "exact_or_newer", dev$prefer_binaries,
                      identical(renv_cache_development_args(args, policy, "exact", function() NULL), args),
                      identical(renv_cache_development_args(args, function() NULL, "exact", engine), args),
                      endsWith(renv_cache_release("1.2.3")[["url"]], "/v1.2.3/renvvv_1.2.3.tar.gz"))
            row <- list(package = "example", outcome = "substituted", acquisition = "cache",
                        actual_version = "1.1", requested_version = "1.0",
                        recovery = list(state = "different@1.1", origin = "verified"),
                        usability = list(dependencies = "compatible", dependency_origins = "verified",
                                         loadability = "loadable"))
            result <- list(operation = "restore", status = "partial", recovery = list(mode = "exact_or_newer"),
                           packages = list(row), versions = list(renv = "1.3.1"))
            stopifnot(renv_cache_summary(result))
            result$recovery$mode <- "exact"
            log <- capture.output(stopifnot(!renv_cache_summary(result)), type = "message")
            stopifnot(any(grepl("failures=1 skipped=0 deviations=1", log, fixed = TRUE)))
            result$recovery$mode <- "exact_or_newer"
            result$packages[[1]]$usability$loadability <- "unloadable"
            stopifnot(!renv_cache_summary(result))
            for (pin in c("0.8.0", "1.0.0/main", "latest"))
                stopifnot(inherits(try(renv_cache_release(pin), silent = TRUE), "try-error"))
        '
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

EOF

check "lockfile transformations use public renv round-trips" Rscript /tmp/renv-cache-lockfile-test.R
rm -f /tmp/renv-cache-lockfile-test.R

# Test that renv-restore and copy-lockfile help work
check "restore help works" bash -c "/usr/local/bin/renv-cache-restore --help"
check "copy-lockfile help works" bash -c "/usr/local/bin/renv-cache-copy-lockfile --help"
check "build snapshot can be exported" renv-cache-copy-lockfile /tmp/renv-build.lock
check "exported build snapshot is valid" Rscript -e 'lock <- renv::lockfile_read("/tmp/renv-build.lock"); stopifnot(length(lock$Packages) > 0)'

(
    fixture="$(mktemp -d /tmp/renv-cache-copy.XXXXXX)"
    trap 'cd /; rm -rf -- "$fixture"' EXIT
    destination="$fixture/profile workspace"
    lockfile="$destination/renv/profiles/analysis/renv.lock"
    mkdir -p "$destination" "$fixture/decoy"
    printf 'RENV_PROFILE=analysis\nDCF_UNRELATED=retained\n' > "$destination/.Renviron"
    cd "$fixture/decoy"
    printf 'unrelated lockfile\n' > renv.lock
    source_lock=/usr/local/share/renv-cache/lockfiles/_unified/restore/renv.lock
    sha256sum renv.lock "$destination/.Renviron" "$source_lock" > input.sha256
    umask 077
    check "copy selects the requested build snapshot for another project's active profile" \
        renv-cache-copy-lockfile --project renv-cache-unified --directory "$destination"
    check "copy writes exact snapshot bytes to the profile" cmp -s "$source_lock" "$lockfile"
    check "copy honours the caller's umask" bash -c 'test "$(stat -c %a "$1")" = 600' _ "$lockfile"
    check "copy leaves a profile project's root lockfile and startup absent" bash -c \
        'test ! -e "$1/renv.lock" && test ! -e "$1/.Rprofile"' _ "$destination"

    printf 'existing profile lockfile\n' > "$lockfile"
    chmod 640 "$lockfile"
    cp "$lockfile" before.lock
    if renv-cache-copy-lockfile --directory "$destination" > copy-again.log 2>&1; then
        echo "[ERROR] Snapshot copy overwrote an existing profile lockfile"
        exit 1
    fi
    check "copy points to the explicit overwrite flag" grep -Fq 'Use --overwrite' copy-again.log
    check "copy preserves existing profile lockfile bytes" cmp -s before.lock "$lockfile"

    # Apply the file-size limit to cp after the command resolves the profile.
    mkdir "$fixture/fail-copy"
    cat > "$fixture/fail-copy/cp" <<'EOF'
#!/bin/bash
touch "$COPY_ATTEMPTED"
ulimit -c 0
ulimit -f 0
exec "$REAL_CP" "$@"
EOF
    chmod +x "$fixture/fail-copy/cp"
    if COPY_ATTEMPTED="$fixture/copy-attempted" REAL_CP="$(command -v cp)" PATH="$fixture/fail-copy:$PATH" \
        renv-cache-copy-lockfile --directory "$destination" --overwrite > overwrite-failed.log 2>&1; then
        echo "[ERROR] Snapshot overwrite succeeded despite a zero file-size limit"
        exit 1
    fi
    check "failed snapshot overwrite reached the copy" test -e "$fixture/copy-attempted"
    check "failed snapshot overwrite preserves existing profile lockfile bytes" cmp -s before.lock "$lockfile"
    check "failed snapshot overwrite cleans up staging" bash -c \
        'test -z "$(find "$1" -name ".renv-cache-copy.*" -print -quit)"' _ "$(dirname "$lockfile")"
    check "explicit overwrite writes the selected snapshot to the profile" \
        renv-cache-copy-lockfile --directory "$destination" --overwrite
    check "overwrite copies exact snapshot bytes" cmp -s "$source_lock" "$lockfile"
    check "overwrite preserves destination permissions" bash -c 'test "$(stat -c %a "$1")" = 640' _ "$lockfile"

    printf 'existing symlink target\n' > "$lockfile"
    ln -s '../profile workspace/renv/profiles/analysis/renv.lock' explicit.lock
    check "explicit overwrite accepts a symbolic link as before" renv-cache-copy-lockfile --overwrite explicit.lock
    check "explicit overwrite preserves the link and copies exact bytes" bash -c \
        'test -L explicit.lock && cmp -s "$1" explicit.lock' _ "$source_lock"

    mkdir "$fixture/copy fault"
    if (ulimit -f 0; renv-cache-copy-lockfile "$fixture/copy fault/renv.lock" >/dev/null 2>&1); then
        echo "[ERROR] Snapshot copy succeeded despite a zero file-size limit"
        exit 1
    fi
    check "failed copy leaves the destination and staging absent" bash -c \
        'test -z "$(find "$1" -mindepth 1 -print -quit)"' _ "$fixture/copy fault"
    check "copy preserves the source snapshot, decoy lockfile and user settings" sha256sum -c input.sha256
)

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
