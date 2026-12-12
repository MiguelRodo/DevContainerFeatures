#!/usr/bin/env bash
set -euo pipefail
cd /probe
export RENV_CONFIG_CONSENT=TRUE RENV_CONFIG_AUTO_SNAPSHOT=FALSE
awk '$5=="/scratch" || $5=="/r-packages" {print; n[$5]++} END {exit n["/r-packages"]!=1}' /proc/self/mountinfo
echo "$1" > "/r-packages/$1"
case $1 in
    cold)
        Rscript probe.R plain
        Rscript probe.R restore
        sha256sum project/renv.lock > original.sha256
        ;;
    warm)
        Rscript probe.R warm
        Rscript probe.R verify
        sha256sum -c original.sha256
        ;;
    explicit)
        R_LIBS_USER=/probe/custom RENV_PATHS_CACHE=/one:/two Rscript -e '
          stopifnot("/probe/custom" %in% .libPaths(), Sys.getenv("R_LIBS_USER")=="/probe/custom", Sys.getenv("RENV_PATHS_CACHE")=="/one:/two")'
        ;;
esac
