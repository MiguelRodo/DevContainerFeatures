#!/bin/bash
set -e

source dev-container-features-test-lib

check "R 4.0.0 is available" Rscript -e 'stopifnot(as.character(getRversion()) == "4.0.0")'
check "renv and renvvv are available" Rscript -e 'stopifnot(requireNamespace("renv", quietly = TRUE), requireNamespace("renvvv", quietly = TRUE))'
check "build snapshot can be exported" renv-cache-copy-lockfile /tmp/renv-build.lock
check "exported build snapshot is valid" Rscript -e 'lock <- renv::lockfile_read("/tmp/renv-build.lock"); stopifnot(length(lock$Packages) > 0)'
cp /tmp/renv-build.lock /tmp/renv-build-original.lock

useradd -m renvtest
mkdir -p /workspaces/renv-compat /home/renvtest/R
chown renvtest:renvtest /workspaces/renv-compat /home/renvtest/R

cat > /tmp/renv-r40-test.sh <<'EOF'
#!/bin/bash
set -e
export R_LIBS_USER=/home/renvtest/R
cd /workspaces/renv-compat
system_renv="$(Rscript --no-init-file -e 'cat(as.character(packageVersion("renv")))')"
system_renv_path="$(Rscript --no-init-file -e 'cat(find.package("renv"))')"
test "$system_renv" != "1.0.0"
lib="$(Rscript --slave -e 'cat(renv::paths$library())')"
case "$lib" in /workspaces/.local/lib/R/library/*) ;; *) echo "Unexpected library: $lib" >&2; exit 1 ;; esac
test ! -e "$lib/jsonlite"
test -z "$(find /renv/cache -type d -path '*/jsonlite/1.8.8/*/jsonlite' -print -quit)"

assert_pinned_renv() {
    Rscript -e 'lib <- renv::paths$library(); stopifnot(as.character(packageVersion("renv", lib.loc = lib)) == "1.0.0", as.character(getNamespaceVersion("renv")) == "1.0.0", normalizePath(getNamespaceInfo(asNamespace("renv"), "path")) == normalizePath(file.path(lib, "renv")))'
    test "$(Rscript --no-init-file -e 'cat(as.character(packageVersion("renv")))')" = "$system_renv"
}

matching_global_project=/workspaces/renv-compat/matching-global-pin
mkdir -p "$matching_global_project"
printf '{"R":{"Version":"4.0.0"},"Packages":{"renv":{"Package":"renv","Version":"%s","Source":"Repository","Repository":"CRAN"}}}\n' "$system_renv" > "$matching_global_project/renv.lock"
cp "$matching_global_project/renv.lock" "$matching_global_project/original.lock"
if env R_DEFAULT_INTERNET_TIMEOUT=5 \
    http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 \
    HTTP_PROXY=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 \
    ALL_PROXY=http://127.0.0.1:9 NO_PROXY= no_proxy= \
    renv-cache-restore --restore --directory "$matching_global_project" > "$matching_global_project/output" 2>&1; then
    echo "Restore unexpectedly accepted a matching system renv absent from the project library" >&2
    exit 1
fi
grep -q "Target renv version: $system_renv" "$matching_global_project/output"
! grep -Eq 'already matches target|Activating project' "$matching_global_project/output"
cmp -s "$matching_global_project/renv.lock" "$matching_global_project/original.lock"
test "$(Rscript --no-init-file -e 'cat(as.character(packageVersion("renv")))')" = "$system_renv"

cat > renv.lock <<'LOCK'
{
  "R": {"Version": "4.0.0", "Repositories": [{"Name": "CRAN", "URL": "https://cloud.r-project.org"}]},
  "Packages": {
    "renv": {"Package": "renv", "Version": "1.0.0", "Source": "Repository", "Repository": "CRAN"},
    "jsonlite": {"Package": "jsonlite", "Version": "1.8.8", "Source": "Repository", "Repository": "CRAN", "Hash": "e1b9c55281c5adc4dd113652d9e26768"}
  }
}
LOCK
cp renv.lock original.lock
printf '# existing workspace file\nlibrary(jsonlite)\n' > _dependencies.R
cp _dependencies.R original-dependencies.R
renv-cache-restore --restore
assert_pinned_renv
Rscript -e 'stopifnot(as.character(packageVersion("renv")) == "1.0.0", as.character(packageVersion("jsonlite")) == "1.8.8"); library(jsonlite); stopifnot(is.character(toJSON(list(a = 1))))'
test -L "$lib/jsonlite"
case "$(readlink -f "$lib/jsonlite")" in /renv/cache/*/jsonlite) ;; *) exit 1 ;; esac
cmp -s _dependencies.R original-dependencies.R
Rscript -e 'stopifnot(as.character(packageVersion("renv")) == "1.0.0", as.character(packageVersion("jsonlite")) == "1.8.8")'
test -L "$lib/jsonlite"
rm "$lib/jsonlite"
env RENV_CONFIG_REPOS_OVERRIDE=file:///nonexistent-renv-test-repository \
    http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 \
    HTTP_PROXY=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 \
    ALL_PROXY=http://127.0.0.1:9 NO_PROXY= no_proxy= \
    Rscript -e 'renv::restore(prompt = FALSE); stopifnot(as.character(packageVersion("jsonlite")) == "1.8.8"); library(jsonlite)'
test -L "$lib/jsonlite"
case "$(readlink -f "$lib/jsonlite")" in /renv/cache/*/jsonlite) ;; *) exit 1 ;; esac
cmp -s renv.lock original.lock

Rscript -e 'lock <- renv::lockfile_read("renv.lock"); lock$Packages$jsonlite$Version <- "0.0.1"; renv::lockfile_write(lock, "renv.lock")'
cp renv.lock forcecache-original.lock
renv-cache-restore --restore --force-cache-version
cmp -s renv.lock forcecache-original.lock
test ! -e renv.lock.forcecache.bak
cp original.lock renv.lock

for mode in restore update combined; do
    case "$mode" in
        restore) args=(--restore) ;;
        update) args=(--update) ;;
        combined) args=(--restore --update) ;;
    esac
    for dependencies in present absent; do
        if [ "$dependencies" = present ]; then
            cp original-dependencies.R _dependencies.R
        else
            rm -f _dependencies.R
        fi
        renv-cache-restore "${args[@]}"
        if [ "$dependencies" = present ]; then
            cmp -s _dependencies.R original-dependencies.R
        else
            test ! -e _dependencies.R
        fi
        cmp -s renv.lock original.lock
        assert_pinned_renv
        Rscript -e 'stopifnot(normalizePath(renv::project()) == normalizePath(getwd()), normalizePath(.libPaths()[1]) == normalizePath(renv::paths$library())); library(jsonlite); stopifnot(is.character(toJSON(list(a = 1))))'
    done
done

mkdir -p /tmp/renvvv-failure/R
cat > /tmp/renvvv-failure/DESCRIPTION <<'DESCRIPTION'
Package: renvvv
Version: 0.0.1
Title: Restore Failure Test Stub
Description: Deliberately fails restore to exercise lockfile rollback.
License: GPL-3
Author: Test Fixture
Maintainer: Test Fixture <test@example.com>
DESCRIPTION
cat > /tmp/renvvv-failure/NAMESPACE <<'NAMESPACE'
export(renvvv_restore)
NAMESPACE
cat > /tmp/renvvv-failure/R/restore.R <<'R'
renvvv_restore <- function(...) stop("synthetic forced-cache restore failure")
R
R CMD INSTALL --no-test-load --library="$lib" /tmp/renvvv-failure
Rscript -e 'lock <- renv::lockfile_read("renv.lock"); lock$Packages$jsonlite$Version <- "0.0.1"; renv::lockfile_write(lock, "renv.lock")'
cp renv.lock forced-failure-original.lock
printf 'pre-existing recovery sentinel\n' > renv.lock.forcecache.bak
if renv-cache-restore --restore --force-cache-version > forced-failure-output 2>&1; then
    echo "Restore unexpectedly succeeded with failing renvvv stub" >&2
    exit 1
fi
grep -q 'synthetic forced-cache restore failure' forced-failure-output
cmp -s renv.lock forced-failure-original.lock
test "$(cat renv.lock.forcecache.bak)" = "pre-existing recovery sentinel"
test -z "$(find . -maxdepth 1 -name 'renv.lock.forcecache.bak.*' -print -quit)"
rm -rf /tmp/renvvv-failure

cp .Rprofile original.Rprofile
printf '\n.libPaths(.Library)\n' >> .Rprofile
if renv-cache-restore --restore > wrong-library-output 2>&1; then
    echo "Restore unexpectedly succeeded with the wrong library" >&2
    exit 1
fi
grep -q 'intended renv project library is not active' wrong-library-output
! grep -Eq 'Installing gitcreds|Restore requested' wrong-library-output
cmp -s renv.lock original.lock
cp original.Rprofile .Rprofile

# A visible matching pin is not proof that activation succeeded.
mkdir -p /workspaces/renv-compat/bad/.Rprofile
cd /workspaces/renv-compat/bad
printf '{"R":{"Version":"4.0.0"},"Packages":{"renv":{"Package":"renv","Version":"%s","Source":"Repository","Repository":"CRAN"}}}\n' "$system_renv" > renv.lock
bad_lib="$(Rscript --no-init-file -e 'cat(renv::paths$library(project = getwd()))')"
mkdir -p "$bad_lib"
ln -s "$system_renv_path" "$bad_lib/renv"
cp renv.lock original.lock
printf 'preserve this file\n' > _dependencies.R
cp _dependencies.R original-dependencies.R
if renv-cache-restore --restore > output 2>&1; then
    echo "Restore unexpectedly succeeded with failed activation" >&2
    exit 1
fi
grep -q 'already matches target' output
! grep -Eq 'Checking renvvv|Installing gitcreds|Restore requested|Project activated' output
cmp -s renv.lock original.lock
cmp -s _dependencies.R original-dependencies.R
Rscript --no-init-file -e 'stopifnot(!file.exists(file.path(renv::paths$library(), "jsonlite")))'
cd /tmp
test "$(Rscript --no-init-file -e 'cat(as.character(packageVersion("renv")))')" = "$system_renv"
EOF
check "non-root pinned renv restore and offline cache reuse" su -s /bin/bash renvtest -c 'bash /tmp/renv-r40-test.sh'
check "runtime preserves build snapshot export" renv-cache-copy-lockfile /tmp/renv-build-after.lock
check "build snapshot remains unchanged" cmp -s /tmp/renv-build-original.lock /tmp/renv-build-after.lock

reportResults
