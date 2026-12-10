#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 || $(id -u) == 0 ]]; then
    echo "Usage (as a non-root user): bash $0 FEATURE_OCI_IMAGE:TAG|FEATURE_IMAGE.sif" >&2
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
for name in RENV_PATHS_{CACHE,ROOT,LIBRARY,LIBRARY_ROOT,SANDBOX,PREFIX,PREFIX_AUTO,SOURCE,BINARY} \
    RENV_CONFIG_{USER_ENVIRON,USER_PROFILE,PAK_ENABLED} PKG_CACHE_DIR R_PKG_CACHE_DIR \
    R_USER_CACHE_DIR XDG_CACHE_HOME R_ENVIRON_USER R_PROFILE_USER R_USER; do
    unset "$name" "APPTAINERENV_$name" "SINGULARITYENV_$name"
done

"$apptainer" version
unshare --user --map-current-user --net true
if [[ -f $1 ]]; then
    image=$(realpath -- "$1")
else
    image="$work/image.sif"
    "$apptainer" build --mksquashfs-args '-processors 2' "$image" "docker-daemon:$1"
fi
sha256sum "$image" > "$work/image.sha"

run() {
    local network=$1
    shift
    local -a runner=()
    if [[ $network == offline ]]; then
        runner=(unshare --user --map-current-user --net)
    fi
    "${runner[@]}" "$apptainer" exec --userns "${flags[@]}" "$image" "$@"
}

seed_library() {
    run offline Rscript --no-init-file --no-site-file -e '
        args <- commandArgs(TRUE)
        sources <- file.path(args[1L], args[-1L])
        library <- renv::paths$library(project = getwd())
        stopifnot(dir.create(library, recursive = TRUE),
                  all(file.exists(sources)),
                  all(file.symlink(sources, file.path(library, basename(sources)))))
    ' "$@"
}

check_startup() {
    local cache=$1 home_value=$2 project_value=$3 file output
    local -a args=(startup "$cache" "$root" "$home_value" "$project_value")
    local -a startup_files=("$project"/{renv.lock,.Rprofile,renv/activate.R} "$work/home/.Rprofile")
    for file in "$work/home/.Renviron" "$project/.Renviron"; do
        if [[ -f $file ]]; then startup_files+=("$file"); fi
    done
    sha256sum "${startup_files[@]}" > "$work/startup.sha"
    run offline R --slave -f check.R --args "${args[@]}"
    run offline Rscript check.R "${args[@]}"
    if ! output=$(run offline "${restore[@]}" 2>&1); then
        printf '%s\n' "$output" >&2
        return 1
    fi
    grep -F "root=$root/state; library=$root/library/" <<< "$output" |
        grep -F "cache=$cache/" | grep -F ':/renv/cache/'
    sha256sum -c "$work/startup.sha"
    if [[ -z $home_value && -z $project_value ]]; then test ! -e "$work/home/.Renviron"; fi
    [[ -n $project_value || ! -e "$project/.Renviron" ]]
}

mkdir "$work/project" "$work/runtime" "$work/scratch" "$work/home"
flags=(--containall --cleanenv --bind "$work/project:/mnt" --pwd /mnt)
run offline sh -ec '
    test "$(id -u)" = "$1"; test ! -w /renv/cache; test ! -w /renv/runtime
    if probe=$(mktemp /renv/cache/.write-probe.XXXXXX 2>/dev/null); then
        rm -- "$probe"
        echo "The baked cache unexpectedly accepted a write" >&2
        exit 1
    fi
' sh "$(id -u)"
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
    restore=(renv-cache-restore --restore)
    bootstrap_packages=(renv)
    if [[ $storage == mount ]]; then
        flags=(--containall --cleanenv "${base_flags[@]}" --bind "$work/runtime:/renv/runtime")
        root=/renv/runtime
    else
        flags=(--contain "${base_flags[@]}" --home "$work/home:/home/renv-sif" --bind "$work/scratch:/srv")
        root=/srv
        restore+=(--dev-renv --pak)
        export RENV_PATHS_CACHE=/srv/cache:/renv/cache RENV_PATHS_ROOT=/srv/state
        export RENV_PATHS_LIBRARY_ROOT=/srv/library RENV_PATHS_SANDBOX=/srv/sandbox
        printf 'options(renv.sif.home = TRUE)\n' > "$work/home/.Rprofile"
        run offline R --slave -e 'stopifnot(isTRUE(getOption("renv.sif.home")))'
    fi

    run online Rscript --no-init-file check.R create
    run online Rscript -e 'renv::restore(packages = "renv", prompt = FALSE, library = .libPaths()[1L])'
    if [[ $storage == mount ]]; then
        # Pre-#335 native CLI bootstrap uses tools in the project library.
        run online Rscript -e '
            lib <- .libPaths()[1L]
            source("/usr/local/share/renv-cache/pak.R")
            tools <- c("cli", "gitcreds", "BiocManager")
            utils::install.packages(tools, lib = lib, repos = "https://cloud.r-project.org")
            renv_cache_install_renvvv(keep_existing = TRUE)
            stopifnot(all(file.exists(file.path(lib, c(tools, "renvvv"), "DESCRIPTION"))))
        '
        bootstrap_packages+=(renvvv cli gitcreds BiocManager)
        printf '\n# Custom project activation fixture\n' >> "$project/renv/activate.R"
    fi
    original_library=$(run offline Rscript --no-init-file --no-site-file -e '
        cat(normalizePath(renv::paths$library(project = getwd()), mustWork = TRUE))
    ')
    test ! -e "$project/.Renviron"
    sha256sum "$project"/{renv.lock,.Rprofile,renv/activate.R} > "$work/project.sha"
    if [[ $storage == direct ]]; then
        check_startup "$root/cache" '' ''
        printf 'RENV_SIF_HOME=home\n' > "$work/home/.Renviron"
        sha256sum "$work/home"/.R{environ,profile} > "$work/home.sha"
        check_startup "$root/cache" home ''
        printf 'RENV_SIF_PROJECT=project\n' > "$project/.Renviron"
        check_startup "$root/cache" '' project
        RENV_CONFIG_USER_ENVIRON=TRUE run offline Rscript check.R startup "$root/cache" "$root" home project
        printf 'RENV_PATHS_CACHE=/srv/project-cache:/renv/cache\n' >> "$project/.Renviron"
        check_startup "$root/project-cache" '' project
        printf 'RENV_SIF_PROJECT=project\n' > "$project/.Renviron"
    else
        run offline "${restore[@]}"
        test ! -e "$project/.Renviron"
    fi
    run offline R --slave -f check.R --args image "$root/library/"
    sha256sum -c "$work/project.sha"

    if [[ $storage == direct ]]; then
        flags+=(--cleanenv --env "RENV_PATHS_ROOT=$root/state,RENV_PATHS_LIBRARY_ROOT=$root/library,RENV_PATHS_SANDBOX=$root/sandbox")
        configured_flags=("${flags[@]}")
        flags+=(--env "RENV_PATHS_CACHE=/renv/cache,RENV_PATHS_LIBRARY=$root/read-only")
        seed_library "$original_library" "${bootstrap_packages[@]}"
        run offline "${restore[@]}" > "$work/read-only.log" 2>&1 || { cat "$work/read-only.log"; exit 1; }
        grep -F 'The first renv cache is not writable' "$work/read-only.log"
        run offline Rscript --no-site-file check.R image "$root/read-only/"
        sha256sum -c "$work/project.sha"
        flags=("${configured_flags[@]}" --env "RENV_PATHS_CACHE=$root/cache:/renv/cache")
    fi

    miss_repository=
    if [[ $storage == direct ]]; then miss_repository=${RENV_SIF_MISS_REPOSITORY:-}; fi
    run online Rscript check.R add-miss "$miss_repository"
    sha256sum "$project"/{renv.lock,.Rprofile,renv/activate.R} > "$work/project.sha"
    if [[ -f "$project/.Renviron" ]]; then sha256sum "$project/.Renviron" >> "$work/project.sha"; fi
    run offline Rscript -e 'stopifnot(!file.exists(file.path(.libPaths()[1L], "assertthat")))'
    before_miss_flags=("${flags[@]}")
    if [[ -n $miss_repository ]]; then flags+=(--env RENV_PATHS_LOCKFILE=/mnt/sif-online-miss.lock); fi
    run online "${restore[@]}" 2>&1 | tee "$work/$storage-miss.log"
    flags=("${before_miss_flags[@]}")
    if [[ $storage == direct ]]; then
        grep -F 'Installed assertthat 0.2.1' "$work/$storage-miss.log"
        test -n "$(find "$work/scratch/state/pak" -name 'assertthat_0.2.1.tar.gz' -print -quit)"
    fi
    run offline Rscript check.R miss "$root/library/" "$root/cache/"

    flags+=(--env "RENV_PATHS_LIBRARY=$root/fresh,RENV_PATHS_SOURCE=$root/empty-source,RENV_PATHS_BINARY=$root/empty-binary,PKG_CACHE_DIR=$root/empty-pak,R_PKG_CACHE_DIR=$root/empty-pkgcache")
    seed_library "$original_library" "${bootstrap_packages[@]}"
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
