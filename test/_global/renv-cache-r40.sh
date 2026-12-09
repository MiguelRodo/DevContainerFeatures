#!/bin/bash
set -e

source dev-container-features-test-lib

check "R 4.0.0 is available" Rscript -e 'stopifnot(as.character(getRversion()) == "4.0.0")'
check "renv and renvvv are available" Rscript -e 'stopifnot(requireNamespace("renv", quietly = TRUE), requireNamespace("renvvv", quietly = TRUE))'
check "image provides the released structured reporter" Rscript -e '
    stopifnot(packageVersion("renvvv") == "0.7.0", "details" %in% names(formals(renvvv::renvvv_restore)))'

# Expose the image's provisioner without exposing its newer renv.
mkdir /tmp/renv-test-tools
for pkg in renvvv cli; do
    cp -aL "$(Rscript -e 'cat(find.package(commandArgs(TRUE)[1]))' "$pkg")" /tmp/renv-test-tools/
done

useradd -m renvtest
mkdir -p /workspaces/renv-compat /home/renvtest/R
chown renvtest:renvtest /workspaces/renv-compat /home/renvtest/R

cat > /tmp/renv-r40-test.sh <<'EOF'
#!/bin/bash
set -e
export R_LIBS_USER=/home/renvtest/R
export RENV_CONFIG_EXTERNAL_LIBRARIES=/tmp/renv-test-tools
storage=/home/renvtest/renv-runtime
export RENV_PATHS_ROOT="$storage/state" RENV_PATHS_LIBRARY_ROOT="$storage/library"
export RENV_PATHS_SANDBOX="$storage/sandbox" RENV_PATHS_CACHE="$storage/cache:/renv/cache"
cd /workspaces/renv-compat
system_renv="$(Rscript --no-init-file -e 'cat(as.character(packageVersion("renv")))')"
test "$system_renv" != "1.0.0"
lib="$(Rscript --slave -e 'cat(renv::paths$library())')"
case "$lib" in "$storage"/library/*) ;; *) echo "Unexpected library: $lib" >&2; exit 1 ;; esac
test ! -e "$lib/jsonlite"
test -z "$(find /renv/cache -type d -path '*/jsonlite/1.8.8/*/jsonlite' -print -quit)"

assert_pinned_renv() {
    Rscript -e 'lib <- renv::paths$library(); stopifnot(as.character(packageVersion("renv", lib.loc = lib)) == "1.0.0", as.character(getNamespaceVersion("renv")) == "1.0.0", normalizePath(getNamespaceInfo(asNamespace("renv"), "path")) == normalizePath(file.path(lib, "renv")))'
    test "$(Rscript --no-init-file -e 'cat(as.character(packageVersion("renv")))')" = "$system_renv"
}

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
Rscript -e 'stopifnot(as.character(packageVersion("jsonlite", lib.loc = renv::paths$library())) == "1.8.8"); library(jsonlite); stopifnot(is.character(toJSON(list(a = 1))))'
test -n "$(find "$storage/cache" -type d -path '*/jsonlite/1.8.8/*/jsonlite' -print -quit)"
test -z "$(find /renv/cache -type d -path '*/jsonlite/1.8.8/*/jsonlite' -print -quit)"
cmp -s _dependencies.R original-dependencies.R
Rscript -e 'renv::remove("jsonlite")'
test ! -e "$lib/jsonlite"
env RENV_CONFIG_REPOS_OVERRIDE=file:///nonexistent-renv-test-repository \
    http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 \
    HTTP_PROXY=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 \
    ALL_PROXY=http://127.0.0.1:9 NO_PROXY= no_proxy= \
    Rscript -e 'renv::restore(prompt = FALSE); stopifnot(as.character(packageVersion("jsonlite")) == "1.8.8"); library(jsonlite)'
test -L "$lib/jsonlite"
case "$(readlink -f "$lib/jsonlite")" in "$storage"/cache/*/jsonlite) ;; *) exit 1 ;; esac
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
        RENV_TEST_MODE="$mode" Rscript -e '
            lib <- renv::paths$library()
            stopifnot(normalizePath(renv::project()) == normalizePath(getwd()),
                      normalizePath(.libPaths()[1]) == normalizePath(lib))
            version <- packageVersion("jsonlite", lib.loc = lib)
            if (Sys.getenv("RENV_TEST_MODE") == "restore") {
                stopifnot(version == "1.8.8")
            } else {
                stopifnot(version > "1.8.8")
            }
            library(jsonlite)
            stopifnot(is.character(toJSON(list(a = 1))))
        '
    done
done

Rscript - <<'R'
stopifnot(getRversion() == "4.0.0", getNamespaceVersion("renv") == "1.0.0",
          getNamespaceVersion("renvvv") == "0.7.0")
repo <- file.path(path.expand("~"), "partial-repo")
contrib <- file.path(repo, "src", "contrib")
dir.create(contrib, recursive = TRUE)
url <- paste0("file://", repo)
lock <- renv::lockfile_read("renv.lock")
lock$R$Repositories <- c(fixture = url)
lock$Packages <- lock$Packages["renv"]
project <- getwd()
setwd(repo)
for (pkg in c("dcABroken", "dcZGood")) {
    dir.create(file.path(pkg, "R"), recursive = TRUE)
    writeLines(c(paste("Package:", pkg), "Version: 1.0.0", "Title: Test Fixture",
                 "Description: Independent native restore fixture.", "License: CC0",
                 "Author: Fixture", "Maintainer: Fixture <fixture@example.invalid>",
                 paste("Repository:", url)), file.path(pkg, "DESCRIPTION"))
    writeLines("export(answer)", file.path(pkg, "NAMESPACE"))
    writeLines(if (pkg == "dcABroken") "stop('intentional fixture failure')" else "answer <- function() 42L",
               file.path(pkg, "R", "answer.R"))
    stopifnot(system2(file.path(R.home("bin"), "R"), c("CMD", "build", "--no-build-vignettes", pkg)) == 0L,
              file.rename(paste0(pkg, "_1.0.0.tar.gz"), file.path(contrib, paste0(pkg, "_1.0.0.tar.gz"))))
    lock$Packages[[pkg]] <- list(Package = pkg, Version = "1.0.0", Source = "Repository",
                                Repository = "fixture", Requirements = "R")
}
tools::write_PACKAGES(contrib)
setwd(project)
renv::lockfile_write(lock, "renv.lock")
R
cp renv.lock partial-original.lock
status=0
RENV_CONFIG_REPOS_OVERRIDE="file://$HOME/partial-repo" renv-cache-restore --restore > partial.log 2>&1 || status=$?
cat partial.log
test "$status" -eq 2
grep -Fq 'renvvv 0.7.0:' partial.log
grep -Fxq '[WARN] Not verified at the locked records: dcABroken' partial.log
Rscript -e 'stopifnot(dcZGood::answer() == 42L, !file.exists(file.path(.libPaths()[1L], "dcABroken")))'
assert_pinned_renv
cmp -s renv.lock partial-original.lock
cp original.lock renv.lock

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
export(renvvv_update)
NAMESPACE
cat > /tmp/renvvv-failure/R/restore.R <<'R'
renvvv_restore <- function(...) {
    stopifnot(renv::lockfile_read("renv.lock")$Packages$jsonlite$Version != "0.0.1")
    stop("synthetic forced-cache restore failure")
}

renvvv_update <- function(...) {
    pkg <- file.path(renv::paths$library(), "renv")
    stopifnot(file.rename(pkg, paste0(pkg, "-original")))
    dir.create(pkg)
    writeLines(c("Package: renv", "Version: 99.0.0"), file.path(pkg, "DESCRIPTION"))
}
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

cp original.lock renv.lock
if renv-cache-restore --update > pin-drift-output 2>&1; then
    echo "Update unexpectedly accepted a changed on-disk renv version" >&2
    exit 1
fi
grep -q 'the project library has 99.0.0' pin-drift-output
rm "$lib/renv/DESCRIPTION"
rmdir "$lib/renv"
mv "$lib/renv-original" "$lib/renv"
assert_pinned_renv
cmp -s renv.lock original.lock
rm -rf /tmp/renvvv-failure

cp .Rprofile original.Rprofile
printf '\n.libPaths(.Library)\n' >> .Rprofile
if renv-cache-restore --restore > wrong-library-output 2>&1; then
    echo "Restore unexpectedly succeeded with the wrong library" >&2
    exit 1
fi
grep -q 'intended renv project library is not active' wrong-library-output
if grep -Eq 'Installing gitcreds|Restore requested' wrong-library-output; then
    cat wrong-library-output >&2
    exit 1
fi
cmp -s renv.lock original.lock
cp original.Rprofile .Rprofile

# A visible matching pin is not proof that activation succeeded.
mkdir -p /workspaces/renv-compat/bad/.Rprofile
cd /workspaces/renv-compat/bad
printf '{"R":{"Version":"4.0.0"},"Packages":{"renv":{"Package":"renv","Version":"%s","Source":"Repository","Repository":"CRAN"}}}\n' "$system_renv" > renv.lock
bad_lib="$(Rscript --no-init-file -e 'cat(renv::paths$library(project = getwd()))')"
test ! -e "$bad_lib/renv"
cp renv.lock original.lock
printf 'preserve this file\n' > _dependencies.R
cp _dependencies.R original-dependencies.R
if renv-cache-restore --restore > output 2>&1; then
    echo "Restore unexpectedly succeeded with failed activation" >&2
    exit 1
fi
grep -q 'already matches target' output
if grep -Eq 'Checking renvvv|Installing gitcreds|Restore requested|Project activated' output; then
    cat output >&2
    exit 1
fi
cmp -s renv.lock original.lock
cmp -s _dependencies.R original-dependencies.R
Rscript --no-init-file -e 'stopifnot(!file.exists(file.path(renv::paths$library(), "jsonlite")))'
rmdir .Rprofile
renv-cache-restore --restore
RENV_TEST_VERSION="$system_renv" Rscript -e 'lib <- renv::paths$library(); stopifnot(as.character(packageVersion("renv", lib.loc = lib)) == Sys.getenv("RENV_TEST_VERSION"), normalizePath(getNamespaceInfo(asNamespace("renv"), "path")) == normalizePath(file.path(lib, "renv")))'
cmp -s renv.lock original.lock
cd /tmp
test "$(Rscript --no-init-file -e 'cat(as.character(packageVersion("renv")))')" = "$system_renv"
EOF
check "non-root pinned renv restore and offline cache reuse" su -s /bin/bash renvtest -c 'bash /tmp/renv-r40-test.sh'

reportResults
