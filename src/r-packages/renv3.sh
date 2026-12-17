#!/usr/bin/env bash
set -euo pipefail
# The release runs R --vanilla. Import only this Feature's defaults.
if [[ ${R_PACKAGES_MODE:-} != off && ${R_PROFILE:-} != /dev/null && ${1:-} != --version && ${1:-} != --help ]]; then
    keys=(R_LIBS_USER RENV_PATHS_CACHE RENV_PATHS_ROOT RENV_PATHS_LIBRARY_ROOT RENV_PATHS_SANDBOX)
    mapfile -d '' -t values < <(Rscript --vanilla -e '
        source("/usr/local/share/r-packages/profile.R", local = TRUE)
        writeBin(unname(Sys.getenv(commandArgs(TRUE))), file("/dev/stdout", "wb", raw = TRUE))
    ' "${keys[@]}")
    (( ${#values[@]} == ${#keys[@]} )) || exit 1
    for i in "${!keys[@]}"; do
        if [[ ! -v ${keys[i]} && -n ${values[i]} ]]; then
            export "${keys[i]}=${values[i]}"
        fi
    done

    # Resolve only the hook's link, preserving the CLI's checks for linked children.
    abi=$(</usr/local/share/r-packages/abi)
    if [[ -L /r-packages/renv && ${RENV_PATHS_LIBRARY_ROOT:-} == "/r-packages/renv/library/$abi" ]]; then
        target=$(readlink /r-packages/renv)
        [[ $target == /*/.r-packages/renv && -d $target && $(realpath -e "$target") == "$target" ]] ||
            { echo 'Invalid R package storage link' >&2; exit 1; }
        export RENV_PATHS_LIBRARY_ROOT="$target/library/$abi"
    fi
fi
exec "/opt/renv3/bin/${0##*/}" "$@"
