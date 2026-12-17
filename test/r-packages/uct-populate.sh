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
mkdir tmp cache home scratch probe mountpoint
export APPTAINER_HOME="$d/home"
cp "$repo"/test/r-packages/fixture.sh probe/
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
echo '57f8f1035b1e2897fa9e909e6d5970882fb5644a33b60485e50da170dc65ab6d  apptainer-run' | sha256sum -c -
echo '4c61b014e13f75fb4bb8ea4d0b6ea34265d3673349a9812685449d0900290db7  scratch.sh' | sha256sum -c -
cran() {
    local archive=$1_$2.tar.gz root=https://cloud.r-project.org/src/contrib
    curl -fsSL "$root/$archive" -o "$1.tar.gz" ||
        curl -fsSL "$root/Archive/$1/$archive" -o "$1.tar.gz"
    echo "$3  $1.tar.gz" | sha256sum -c -
}
cran renv 1.3.1 e16281908ddf0ed6f8f6f8ad3f2cc4788af6de04c1ab223517aa1cc9acb30731
cran cli 3.6.6 b2b58d6dd82f5798b335e39c00591686a01fd3e94399ef898e146173e36f18f9
curl -fsSL https://codeload.github.com/MiguelRodo/renvvv/tar.gz/148f16138bcdb6e3cb04df12d1f90dbc7c3b6212 -o renvvv.tar.gz
echo 'f4d675cc012ebc1a7121698211d67433ba87c024d4e211b3dc89b013ecdbddfb  renvvv.tar.gz' | sha256sum -c -
# UCT binds /scratch before %post. Writable builds cannot create that destination.
cat > test.def <<'DEF'
Bootstrap: docker
From: docker.io/rocker/r-ver@sha256:f5a72ffeea7ed592b2a5990f87101beef8ef3cae0e4ff7327088e80368f0aef9
%labels
    io.github.miguelrodo.r-packages 1
%files
    mountpoint /scratch
    feature /opt/feature
    renv.tar.gz /opt/renv.tar.gz
    cli.tar.gz /opt/cli.tar.gz
    renvvv.tar.gz /opt/renvvv.tar.gz
%post
    umask 022
    set -e
    mkdir -p /renv/cache /probe
    R CMD INSTALL /opt/renv.tar.gz
    R CMD INSTALL /opt/cli.tar.gz
    R CMD INSTALL /opt/renvvv.tar.gz
    INSTALLRENV3=false bash /opt/feature/install.sh
DEF
apptainer build --disable-cache smoke.sif test.def
apptainer inspect --labels smoke.sif | grep -Fx 'io.github.miguelrodo.r-packages: 1'
export APPTAINER_BINDPATH="${APPTAINER_BINDPATH:+$APPTAINER_BINDPATH,}$d/probe:/probe"
cat > probe/exercise.sh <<'EXERCISE'
#!/usr/bin/env bash
set -euo pipefail
cd /probe/project
if [[ $1 == cold ]]; then
    printf '%s\n' 'stopifnot(rpProject::value() == 42L)' > analysis.R
    Rscript -e '
        stopifnot(as.character(getRversion()) == "4.5.3", !file.exists("renv.lock"),
                  !file.exists(".Rprofile"), !requireNamespace("rpProject", quietly = TRUE))
        tools::write_PACKAGES("../repo/src/contrib", type = "source")
        options(repos = c(CRAN = paste0("file://", normalizePath("../repo"))))
        result <- renvvv::renv3_populate()
        print(result$status)
        stopifnot(result$status == "complete", file.exists(".Rprofile"),
                  file.exists("renv/activate.R"), !file.exists("renv.lock"))'
    mv ../repo ../hidden
    sha256sum .Rprofile renv/activate.R > ../project.sha256
else
    # A normal R process must activate the project without another populate.
    sha256sum -c ../project.sha256
    Rscript -e '
        stopifnot(!dir.exists("../repo"), !file.exists("renv.lock"),
                  nzchar(Sys.getenv("RENV_PROJECT")),
                  normalizePath(Sys.getenv("RENV_PROJECT")) == getwd(),
                  startsWith(.libPaths()[1], "/r-packages/renv/library/"),
                  find.package("rpProject") == file.path(.libPaths()[1], "rpProject"))
        source("analysis.R")
        cat("Loaded", find.package("rpProject"), "\n")'
    sha256sum -c ../project.sha256
fi
test ! -e renv.lock
echo "$1" > "/r-packages/$1"
EXERCISE
run() { bash ./apptainer-run -d "$d" -f smoke -- bash /probe/exercise.sh "$1"; }
run cold
test -f "$SCRATCH/.r-packages/cold"
# shellcheck disable=SC1091
source ./scratch.sh
test -z "${RENV_PATHS_CACHE+x}"
run warm
test -f "$SCRATCH/.r-packages/warm"
echo 'PASS: project automatically reactivated with the local repository removed and no lockfile written'
