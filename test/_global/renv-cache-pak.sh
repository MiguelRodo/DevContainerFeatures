#!/usr/bin/env bash
set -euo pipefail
source dev-container-features-test-lib

project="$(mktemp -d /tmp/renv-pak-project.XXXXXX)"
cleanup() {
    cd /
    if [[ -d "$project/sandbox" ]]; then
        find "$project/sandbox" -type d -exec chmod u+w {} +
    fi
    rm -rf -- "$project"
}
trap cleanup EXIT
cd "$project"

revision=f7cc5022e8d17558d9f4fa4840365e8339a11964
shared_renv="$(Rscript --no-init-file -e 'cat(find.package("renv"), as.character(packageVersion("renv")))')"
check "test runs as a non-root user" test "$(id -u)" -ne 0
printf 'RENV_PATHS_ROOT=%s/runtime-root\n' "$project" > .Renviron
printf 'RENV_PATHS_CACHE=%s/runtime-cache:/renv/cache\n' "$project" >> .Renviron
printf 'RENV_PATHS_LIBRARY=%s/library\n' "$project" >> .Renviron
printf 'RENV_PATHS_SANDBOX=%s/sandbox\n' "$project" >> .Renviron
printf 'RENV_PATHS_PREFIX_AUTO=TRUE\n' >> .Renviron

Rscript --no-init-file - <<'EOF'
lock <- list(R = list(Version = as.character(getRversion()),
                     Repositories = c(CRAN = "https://cloud.r-project.org")))
versions <- c(renv = "1.0.3", tinytest = "1.4.3", digest = "0.6.37",
              R.utils = "2.13.0", R.oo = "1.27.1", R.methodsS3 = "1.8.2")
lock$Packages <- lapply(names(versions), function(pkg) {
    requirements <- switch(pkg, R.utils = c("R.oo", "R.methodsS3"),
                           R.oo = "R.methodsS3", "R")
    list(Package = pkg, Version = versions[[pkg]], Repository = "CRAN",
         Source = "Repository", Requirements = requirements)
})
names(lock$Packages) <- names(versions)
renv::lockfile_write(lock, "renv.lock")
renv::activate()
EOF

Rscript -e 'renv::restore(packages = "renv", prompt = FALSE, library = .libPaths()[1L])'
check "fixture activates the original project pin before provisioning" \
    Rscript -e 'stopifnot(as.character(getNamespaceVersion("renv")) == "1.0.3")'
library_dir="$(Rscript --no-init-file -e 'cat(renv::paths$library())')"
case "$library_dir" in
    "$project"/library/*) ;;
    *) echo "[ERROR] Unexpected library: $library_dir" >&2; exit 1 ;;
esac
printf '\noptions(renv.config.pak.enabled = FALSE)\n' >> .Rprofile
printf 'user dependency sentinel\n' > _dependencies.R
cp renv.lock renv.lock.before
cp .Rprofile profile.before
cp .Renviron environ.before
cp renv/activate.R activate.before

offline() {
    env RENV_CONFIG_REPOS_OVERRIDE=file:///nonexistent-renv-repository \
        http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 \
        HTTP_PROXY=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 \
        ALL_PROXY=http://127.0.0.1:9 NO_PROXY= no_proxy= "$@"
}

assert_image_packages() {
    local pkg version
    for pkg in tinytest digest R.utils R.oo R.methodsS3; do
        version="$(jq -r --arg pkg "$pkg" '.Packages[$pkg].Version' renv.lock)"
        check "$pkg@$version uses the image cache" bash -c \
            'test -L "$1/$2" && [[ "$(realpath -e "$1/$2")" == /renv/cache/*/"$2"/"$3"/*/"$2" ]]' \
            _ "$library_dir" "$pkg" "$version"
    done
    check "the locked packages work under project renv 1.0.3" Rscript -e \
        'stopifnot(as.character(getNamespaceVersion("renv")) == "1.0.3",
                   isTRUE(as.logical(tinytest::expect_true(TRUE))),
                   nchar(digest::digest("fixture")) == 32L, "digest" %in% names(getLoadedDLLs()),
                   R.utils::isAbsolutePath("/tmp"))'
}

assert_workspace() {
    check "restore preserves lockfile" cmp -s renv.lock renv.lock.before
    check "restore preserves activation script" cmp -s renv/activate.R activate.before
    check "restore preserves R profile" cmp -s .Rprofile profile.before
    check "restore preserves R environment" cmp -s .Renviron environ.before
    check "restore preserves user dependency file" grep -Fxq 'user dependency sentinel' _dependencies.R
    check "shared renv was not changed" test \
        "$(Rscript --no-init-file -e 'cat(find.package("renv"), as.character(packageVersion("renv")))')" = "$shared_renv"
}

check "build prewarmed all fixture packages" bash -c '
    for pair in "$@"; do
        pkg=${pair%@*}; version=${pair#*@}
        find /renv/cache -type d -path "*/$pkg/$version/*/$pkg" -print -quit | grep -q . || exit 1
    done' _ tinytest@1.4.3 digest@0.6.37 R.utils@2.13.0 R.oo@1.27.1 R.methodsS3@1.8.2

offline renv-cache-restore --restore --pak --dev-renv > warm.log 2>&1 || { cat warm.log; exit 1; }
cat warm.log
check "warm restore selected the pinned provisioning revision" grep -Fq "$revision" warm.log
check "warm restore selected pak" grep -Fq "pak requested with renv 1.3.1.9000 and pak " warm.log
assert_image_packages
assert_workspace

for pkg in tinytest digest R.utils R.oo R.methodsS3; do
    rm -- "$library_dir/$pkg"
done
offline renv-cache-restore --restore --pak --dev-renv --recover > recovery.log 2>&1 || { cat recovery.log; exit 1; }
cat recovery.log
check "recovery successfully provisions a consistent lockfile in one attempt" \
    test "$(grep -cF '[INFO] Recovery pak:' recovery.log)" -eq 1
check "cache-first recovery does not fall back to native or rebuild" \
    bash -c '! grep -Eq "Recovery native renv:|built from source" recovery.log'
assert_image_packages
assert_workspace

mv -- "$library_dir" "$library_dir.pak"
mkdir -- "$library_dir"
cp -a -- "$library_dir.pak/renv" "$library_dir/"
offline renv-cache-restore --restore --dev-renv
assert_image_packages
assert_workspace

jq '.Packages.assertthat = {Package: "assertthat", Version: "0.2.1", Source: "Repository", Repository: "CRAN", Requirements: ["R"]}' \
    renv.lock > miss.lock
mv miss.lock renv.lock
cp renv.lock renv.lock.before
check "online miss starts with no installed assertthat" test ! -e "$library_dir/assertthat"
renv-cache-restore --restore --pak --dev-renv > miss.log 2>&1 || { cat miss.log; exit 1; }
cat miss.log
check "online miss reached pak installation" grep -Eq 'Installed assertthat 0\.2\.1' miss.log
target="$(realpath -e "$library_dir/assertthat")"
check "online miss populated runtime installed-package cache" bash -c \
    'test -L "$1/assertthat" && [[ "$2" == "$3"/runtime-cache/*/assertthat/0.2.1/*/assertthat ]]' \
    _ "$library_dir" "$target" "$project"
rm -- "$library_dir/assertthat"
offline renv-cache-restore --restore --pak --dev-renv
check "offline restore links to the pak-populated runtime entry" test "$(realpath -e "$library_dir/assertthat")" = "$target"
check "restored package works under the original project pin" Rscript -e \
    'stopifnot(as.character(getNamespaceVersion("renv")) == "1.0.3", assertthat::is.string("fixture"))'
assert_workspace

reportResults
