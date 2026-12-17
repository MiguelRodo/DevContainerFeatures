#!/usr/bin/env bash
# Run from an extracted source tree. All storage and helper changes are disposable.
set -euo pipefail
umask 077
repo=$(cd "$(dirname "$0")/../.." && pwd)
base=${SCRATCH:-/scratch/$(id -un)}
[[ $base == /* && -d $base && -w $base && -x $base ]]
d=$(mktemp -d "$base/r-packages-smoke.XXXXXXXX")
# renv makes sandbox directories read-only. Never follow their library symlinks.
trap 'find "$d" -type d -exec chmod u+rwx {} +; rm -rf -- "$d"' EXIT
cd "$d"
mkdir tmp cache explicit home scratch probe mountpoint
export APPTAINER_HOME="$d/home"
cp "$repo"/test/r-packages/{probe.R,exercise.sh,fixture.sh} probe/
cp -R "$repo"/src/r-packages feature
(cd probe; bash fixture.sh)
# Model a fresh login in this process only. Do not edit any startup files.
unset R_LIBS_USER R_LIBS R_PROFILE R_PROFILE_USER R_ENVIRON R_ENVIRON_USER
unset RENV_PATHS_LIBRARY RENV_PATHS_LIBRARY_ROOT RENV_PATHS_CACHE RENV_PATHS_ROOT RENV_PATHS_SANDBOX
unset RENV_CACHE_RUNTIME R_PACKAGES_MODE
export SCRATCH=$d/scratch APPTAINER_TMPDIR=$d/tmp APPTAINER_CACHEDIR=$d/cache
export SINGULARITY_CACHEDIR=$d/cache
curl -fsSL https://raw.githubusercontent.com/MiguelRodo/apptainermjr/2b510f30a1b9b0f7d82c2edb68d01cd3b0fb1b71/apptainermjr -o apptainer-run
curl -fsSL https://raw.githubusercontent.com/MiguelRodo/setupmjr/220a654fa35fa42a8f33b612f133e79a53fd7c9f/internal/assets/bashrc.d/hpc-scratch.sh -o scratch.sh
curl -fsSL https://cran.r-project.org/src/contrib/Archive/renv/renv_1.1.5.tar.gz -o renv.tar.gz
echo '3ee996c65989bc5ea3914fbceb3794b00c7daab7eda49dce64048012ea0406b2  renv.tar.gz' | sha256sum -c -
# UCT binds /scratch before %post. Writable builds cannot create that destination.
cat > test.def <<'DEF'
Bootstrap: docker
From: docker.io/rocker/r-ver:4.4.3
%labels
    io.github.miguelrodo.r-packages 1
%files
    mountpoint /scratch
    feature /opt/feature
    renv.tar.gz /opt/renv.tar.gz
%post
    set -e
    mkdir -p /renv/cache /probe
    R CMD INSTALL /opt/renv.tar.gz
    # renv 1.1.5 initializes every cache on load, including the read-only fallback.
    RENV_PATHS_CACHE=/renv/cache Rscript --vanilla -e '
        path <- renv::paths$cache()
        stopifnot(startsWith(path, "/renv/cache/"), dir.create(path, recursive = TRUE))
        writeLines("*", file.path(path, ".renvignore"))'

    INSTALLRENV3=false bash /opt/feature/install.sh
DEF
apptainer build --disable-cache smoke.sif test.def
apptainer inspect --labels smoke.sif | grep -Fx 'io.github.miguelrodo.r-packages: 1'
export APPTAINER_BINDPATH="${APPTAINER_BINDPATH:+$APPTAINER_BINDPATH,}$d/probe:/probe"
run() { bash ./apptainer-run -d "$d" -f smoke -- bash /probe/exercise.sh "$1"; }
run cold
test -f "$SCRATCH/.r-packages/cold"
# shellcheck disable=SC1091
source ./scratch.sh
test -z "${RENV_PATHS_CACHE+x}"
run warm
test -f "$SCRATCH/.r-packages/warm"
APPTAINER_BINDPATH="$APPTAINER_BINDPATH,$d/explicit:/r-packages" run explicit
test -f explicit/explicit
test ! -e "$SCRATCH/.r-packages/explicit"
echo 'PASS: isolated R and renv, retained installs, unchanged lock, setupmjr and explicit mount'
