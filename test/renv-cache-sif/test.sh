#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 || $(id -u) == 0 ]]; then
    echo "Usage (as a non-root user): bash $0 FEATURE_OCI_IMAGE:TAG" >&2
    exit 2
fi

apptainer=${APPTAINER:-apptainer}
fixture=$(cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/renv-sif.XXXXXX")
cleanup() {
    local sandbox
    for sandbox in "$work/runtime/sandbox" "$work/scratch/sandbox"; do
        if [[ -d "$sandbox" ]]; then
            find "$sandbox" -type d -exec chmod u+w {} +
        fi
    done
    rm -rf -- "$work"
}
trap cleanup EXIT
export APPTAINER_CACHEDIR="$work/apptainer-cache"
unset APPTAINER_BIND APPTAINER_BINDPATH SINGULARITY_BIND SINGULARITY_BINDPATH
for name in RENV_PATHS_{CACHE,ROOT,LIBRARY,LIBRARY_ROOT,SANDBOX,PREFIX,PREFIX_AUTO} R_ENVIRON_USER R_PROFILE_USER R_USER; do
    unset "$name" "APPTAINERENV_$name" "SINGULARITYENV_$name"
done

run() {
    local network=$1
    shift
    local -a runner=()
    if [[ $network == offline ]]; then
        runner=(unshare --user --map-current-user --net)
    fi
    "${runner[@]}" "$apptainer" exec --userns "${flags[@]}" "$work/image.sif" "$@"
}

seed_pin() {
    run offline Rscript --no-init-file --no-site-file -e '
        library <- renv::paths$library(project = getwd())
        stopifnot(dir.create(library, recursive = TRUE),
                  file.symlink(commandArgs(TRUE)[1L], file.path(library, "renv")))
    ' "$1"
}

"$apptainer" version
unshare --user --map-current-user --net true
"$apptainer" build --mksquashfs-args '-processors 2' "$work/image.sif" "docker-daemon:$1"
sha256sum "$work/image.sif" > "$work/image.sha"

mkdir "$work/project" "$work/runtime" "$work/scratch" "$work/home"
flags=(--containall --cleanenv --bind "$work/project:/mnt" --pwd /mnt)
run offline sh -ec 'test "$(id -u)" -ne 0; test ! -w /renv/cache; test ! -w /renv/runtime'
run offline sh -ec 'sha256sum -c /opt/renv-input.sha; test ! -e /opt/renv-test-redirect'
run offline sh -ec 'test -z "$(find /renv/cache -type d -name assertthat -print -quit)"'
run offline Rscript -e 'stopifnot(Sys.getenv("RENV_PATHS_CACHE") == "/renv/runtime/cache:/renv/cache")'
printf '{}\n' > "$work/project/renv.lock"
if run offline renv-cache-restore --restore > "$work/missing.log" 2>&1; then
    echo "Restore unexpectedly succeeded without writable storage" >&2
    exit 1
fi
grep -F 'Mount writable storage at /renv/runtime' "$work/missing.log"
test ! -e "$work/project/.Renviron"
test ! -e "$work/project/.Rprofile"

for storage in mount direct; do
    echo "Testing $storage runtime storage"
    project="$work/$storage"
    mkdir "$project"
    cp "$fixture/check.R" "$project/check.R"
    base_flags=(--bind "$project:/mnt" --pwd /mnt --env RENV_PATHS_PREFIX_AUTO=TRUE)
    restore=(renv-cache-restore --restore --dev-renv)
    if [[ $storage == mount ]]; then
        flags=(--containall --cleanenv "${base_flags[@]}" --bind "$work/runtime:/renv/runtime")
        root=/renv/runtime
    else
        flags=(--contain "${base_flags[@]}" --home "$work/home:/home/renv-sif" --bind "$work/scratch:/srv")
        root=/srv
        restore+=(--pak)
        export RENV_PATHS_CACHE=/srv/cache:/renv/cache RENV_PATHS_ROOT=/srv/state
        export RENV_PATHS_LIBRARY_ROOT=/srv/library RENV_PATHS_SANDBOX=/srv/sandbox
        printf 'RENV_SIF_HOME=home\nRENV_PATHS_CACHE=/srv/home-cache:/renv/cache\n' > "$work/home/.Renviron"
        printf 'options(renv.sif.home = TRUE)\n' > "$work/home/.Rprofile"
        sha256sum "$work/home"/.R{environ,profile} > "$work/home.sha"
        run offline R --slave -e 'stopifnot(Sys.getenv("RENV_SIF_HOME") == "home",
            isTRUE(getOption("renv.sif.home")),
            startsWith(renv::paths$cache()[1L], "/srv/home-cache/"),
            renv::paths$root() == "/srv/state")'
    fi

    run online Rscript --no-init-file check.R create
    run online Rscript -e 'renv::restore(packages = "renv", prompt = FALSE, library = .libPaths()[1L])'
    pin=$(run offline Rscript --no-init-file --no-site-file -e '
        cat(normalizePath(file.path(renv::paths$library(project = getwd()), "renv"), mustWork = TRUE))
    ')
    test ! -e "$project/.Renviron"
    sha256sum "$project"/{renv.lock,.Rprofile,renv/activate.R} > "$work/project.sha"
    run offline "${restore[@]}"
    run offline R --slave -f check.R --args image "$root/library/"
    sha256sum -c "$work/project.sha"
    test ! -e "$project/.Renviron"

    if [[ $storage == direct ]]; then
        printf 'RENV_SIF_PROJECT=project\nRENV_CONFIG_USER_ENVIRON=FALSE\n' > "$project/.Renviron"
        run offline Rscript -e 'stopifnot(Sys.getenv("RENV_SIF_PROJECT") == "project",
            !nzchar(Sys.getenv("RENV_SIF_HOME")), startsWith(renv::paths$cache()[1L], "/srv/cache/"))'
        flags+=(--cleanenv --env "RENV_PATHS_ROOT=$root/state,RENV_PATHS_LIBRARY_ROOT=$root/library,RENV_PATHS_SANDBOX=$root/sandbox")
        configured_flags=("${flags[@]}")
        flags+=(--env "RENV_PATHS_CACHE=/renv/cache,RENV_PATHS_LIBRARY=$root/read-only")
        seed_pin "$pin"
        run offline "${restore[@]}" > "$work/read-only.log" 2>&1 || { cat "$work/read-only.log"; exit 1; }
        grep -F 'The first renv cache is not writable' "$work/read-only.log"
        run offline Rscript --no-site-file check.R image "$root/read-only/"
        sha256sum -c "$work/project.sha"
        flags=("${configured_flags[@]}" --env "RENV_PATHS_CACHE=$root/cache:/renv/cache")
    fi

    run online Rscript check.R add-miss
    sha256sum "$project"/{renv.lock,.Rprofile,renv/activate.R} > "$work/project.sha"
    if [[ -f "$project/.Renviron" ]]; then sha256sum "$project/.Renviron" >> "$work/project.sha"; fi
    run offline Rscript -e 'stopifnot(!file.exists(file.path(.libPaths()[1L], "assertthat")))'
    run online "${restore[@]}" 2>&1 | tee "$work/$storage-miss.log"
    if [[ $storage == direct ]]; then grep -F 'Installed assertthat 0.2.1' "$work/$storage-miss.log"; fi
    run offline Rscript check.R miss "$root/library/" "$root/cache/"

    flags+=(--env "RENV_PATHS_LIBRARY=$root/fresh,RENV_PATHS_SOURCE=$root/empty-source,RENV_PATHS_BINARY=$root/empty-binary,PKG_CACHE_DIR=$root/empty-pak")
    seed_pin "$pin"
    run offline Rscript -e 'stopifnot(!file.exists(file.path(.libPaths()[1L], "assertthat")))'
    run offline "${restore[@]}"
    run offline Rscript check.R miss "$root/fresh/" "$root/cache/"

    sha256sum -c "$work/project.sha"
    if [[ $storage == mount ]]; then
        test ! -e "$project/.Renviron"
    else
        sha256sum -c "$work/home.sha"
        test "$(find "$work/home" -mindepth 1 | wc -l)" -eq 2
    fi
done

sha256sum -c "$work/image.sha"
echo "Immutable SIF image hits and persistent runtime cache reuse verified."
