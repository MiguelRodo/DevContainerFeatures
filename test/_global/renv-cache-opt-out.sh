#!/usr/bin/env bash
set -euo pipefail
source dev-container-features-test-lib

fixture="$(mktemp -d /tmp/renv-opt-out.XXXXXX)"
trap 'cd /; rm -rf -- "$fixture"' EXIT
cd "$fixture"

site="$(Rscript --vanilla -e 'cat(file.path(R.home(), "etc", "Renviron.site"))')"
check "opt-out removed only the inherited block" cmp -s "$site" /tmp/renv-site.before
check "opt-out leaves default renv paths outside feature storage" Rscript -e '
    stopifnot(identical(renv::paths$root(), "/tmp/admin-renv-state"),
              !any(startsWith(renv::paths$cache(), "/renv/")),
              !startsWith(renv::paths$library(project = getwd()), "/renv/"))
'
mkdir user-library
printf 'RENV_PATHS_CACHE=%s/user-cache\nR_LIBS=%s/user-library\n' "$fixture" "$fixture" > .Renviron
cp .Renviron original
check "opt-out preserves native user startup and library selection" Rscript -e '
    stopifnot(startsWith(renv::paths$cache()[1L], paste0(getwd(), "/user-cache/")),
              file.path(getwd(), "user-library") %in% .libPaths())
'
check "opt-out leaves user settings untouched" cmp -s .Renviron original
check "image fixture has no cached lockfile directory" test ! -d /usr/local/share/renv-cache/lockfiles
check "bare snapshot copy can run with no cached lockfiles" renv-cache-copy-lockfile
check "explicit updated snapshot copy can run with no cached lockfiles" renv-cache-copy-lockfile --update exported.lock
check "copy leaves the workspace without a lockfile" bash -c 'test ! -e renv.lock && test ! -e exported.lock'
check "invalid options still fail with no cached lockfiles" bash -c '! renv-cache-copy-lockfile --directory'
reportResults
