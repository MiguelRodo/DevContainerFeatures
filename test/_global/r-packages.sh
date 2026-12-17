#!/usr/bin/env bash
set -euo pipefail
# The CLI has already run the hook for this checkout.
workspace=$(dirname "$(dirname "$(readlink /r-packages/library)")")
cd "$workspace"
r-packages-connect
r-packages-connect
mkdir -p probe/R
printf 'Package: rpProbe\nVersion: 1.0\nTitle: Test\nDescription: Test.\nAuthor: Test\nMaintainer: Test <test@example.org>\nLicense: MIT\n' > probe/DESCRIPTION
echo 'export(value)' > probe/NAMESPACE
echo 'value <- function() 42L' > probe/R/value.R
unset R_LIBS R_LIBS_USER RENVVV_RESTORE_POLICY
Rscript -e 'stopifnot(is.na(Sys.getenv("RENVVV_RESTORE_POLICY", unset = NA_character_)),
                      is.null(getOption("renvvv.restore_policy")), !"renvvv" %in% loadedNamespaces())'
RENVVV_RESTORE_POLICY=exact Rscript -e 'stopifnot(Sys.getenv("RENVVV_RESTORE_POLICY") == "exact")'
Rscript -e 'stopifnot(startsWith(.libPaths()[1], file.path(getwd(),".r-packages/library/"))); install.packages("probe", repos=NULL, type="source")'
Rscript -e 'stopifnot(rpProbe::value()==42L, startsWith(Sys.getenv("RENV_PATHS_LIBRARY_ROOT"), "/r-packages/renv/library/"), !grepl(":",Sys.getenv("RENV_PATHS_CACHE")))'
mkdir custom
R_LIBS_USER=$PWD/custom RENV_PATHS_CACHE=/a:/b Rscript -e 'stopifnot(file.path(getwd(),"custom") %in% .libPaths(), Sys.getenv("R_LIBS_USER")==file.path(getwd(),"custom"), !requireNamespace("rpProbe", quietly=TRUE), Sys.getenv("RENV_PATHS_CACHE")=="/a:/b")'
R_PACKAGES_MODE=off Rscript -e 'stopifnot(is.na(Sys.getenv("RENVVV_RESTORE_POLICY", unset = NA_character_)), !nzchar(Sys.getenv("RENV_PATHS_ROOT")), !requireNamespace("rpProbe", quietly=TRUE))'

# The Feature works on plain R, without utils or setupmjr.
Rscript --vanilla -e 'library(renvvv); stopifnot(packageVersion("renvvv") == "0.17.0")'
mkdir cli-project
echo 'library(rpProbe)' > cli-project/example.R
renv3 --project cli-project status --json > status.json
renvvv --project cli-project doctor --json > doctor.json
RENV_PATHS_CACHE="$PWD/custom:$PWD/second" renv3 doctor --json > explicit.json
R_PACKAGES_MODE=off renv3 doctor --json > off.json
# shellcheck disable=SC2016
Rscript --vanilla -e '
    status <- jsonlite::read_json("status.json", simplifyVector = TRUE)
    doctor <- jsonlite::read_json("doctor.json", simplifyVector = TRUE)
    explicit <- jsonlite::read_json("explicit.json", simplifyVector = TRUE)
    off <- jsonlite::read_json("off.json", simplifyVector = TRUE)
    probe <- match("rpProbe", status$packages$package)
    stopifnot(identical(status$library_context, "ambient"),
              startsWith(status$libraries[1], file.path(getwd(), ".r-packages/library/")),
              status$packages$discovered[probe],
              identical(status$packages$installed[probe], "1.0"),
              startsWith(status$restore_target, file.path(getwd(), ".r-packages/renv/library/")),
              identical(status$restore_target, doctor$library),
              identical(doctor$versions$renvvv, "0.17.0"),
              startsWith(doctor$cache[1], "/r-packages/renv/cache/"),
              length(explicit$cache) == 2L,
              all(startsWith(explicit$cache, file.path(getwd(), c("custom/", "second/")))),
              !any(startsWith(off$cache, "/r-packages/")))'
