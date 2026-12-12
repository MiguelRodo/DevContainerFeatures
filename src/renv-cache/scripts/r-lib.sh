#!/usr/bin/env bash

set -euo pipefail

if [ "${1:-true}" = "false" ] && ! command -v Rscript >/dev/null 2>&1; then
    exit 0
fi

etc="$(Rscript --vanilla -e 'cat(R.home("etc"))')"
site="$(readlink -f -- "$etc/Renviron.site")"
profile="$(readlink -f -- "$etc/Rprofile.site")"
begin='# BEGIN devcontainer feature renv-cache'
end='# END devcontainer feature renv-cache'

clear_managed_block() {
    local file=$1
    if [ ! -f "$file" ] || ! grep -Fxq -e "$begin" -e "$end" "$file"; then
        return
    fi
    if ! awk -v begin="$begin" -v end="$end" '
        $0 == begin { if (open) exit 1; open = 1 }
        $0 == end { if (!open) exit 1; open = 0 }
        END { if (open) exit 1 }
    ' "$file"; then
        echo "[ERROR] Malformed renv-cache block in $file." >&2
        exit 1
    fi
    sed -i "/^$begin\$/,/^$end\$/d" "$file"
}

begin_managed_block() {
    local file=$1
    if [ -s "$file" ] && [ "$(tail -c 1 "$file" | wc -l)" -eq 0 ]; then
        printf '\n' >> "$file"
    fi
    printf '%s\n' "$begin" >> "$file"
}

clear_managed_block "$site"
clear_managed_block "$profile"

if [ "${1:-true}" = "false" ]; then
    exit 0
fi

# Include the distro and Bioconductor line even when an older renv does
# not prefix Linux cache paths. Leave the image cache in its build layout.
suffix=
if [[ ${PARTITIONRUNTIME:-false} == true ]]; then
    # shellcheck source=/dev/null
    . /etc/os-release
    bucket="${ID}-${VERSION_ID:-rolling}-$(Rscript --vanilla -e '
        bioc <- if (requireNamespace("BiocVersion", quietly = TRUE))
            as.character(packageVersion("BiocVersion")) else Sys.getenv("BIOCONDUCTOR_VERSION", "plain")
        series <- function(v) paste(head(strsplit(v, ".", fixed = TRUE)[[1L]], 2L), collapse = ".")
        cat(R.version$platform, series(as.character(getRversion())), series(bioc), sep = "-")
    ')"
    [[ $bucket =~ ^[a-zA-Z0-9._+-]+$ ]] || { echo "Invalid runtime compatibility identifier" >&2; exit 1; }
    suffix=/$bucket
fi

begin_managed_block "$site"
while IFS='=' read -r name value; do
    if ! grep -Eq "^[[:space:]]*${name}[[:space:]]*=" "$site"; then
        # R expands nested defaults only when the inner variable fills the entire default.
        if [[ $name == RENV_PATHS_* ]]; then
            printf 'RENV_CACHE_DEFAULT_%s=%s\n' "${name#RENV_PATHS_}" "$value" >> "$site"
            value="$(printf '${RENV_CACHE_DEFAULT_%s}' "${name#RENV_PATHS_}")"
        fi
        printf '%s=${%s-%s}\n' "$name" "$name" "$value" >> "$site"
    fi
done <<EOF
RENV_PATHS_CACHE=\${RENV_CACHE_RUNTIME:-/renv/runtime}/cache$suffix:/renv/cache
RENV_PATHS_ROOT=\${RENV_CACHE_RUNTIME:-/renv/runtime}/state$suffix
RENV_PATHS_LIBRARY_ROOT=\${RENV_CACHE_RUNTIME:-/renv/runtime}/library$suffix
RENV_PATHS_SANDBOX=\${RENV_CACHE_RUNTIME:-/renv/runtime}/sandbox$suffix
RENV_CONFIG_USER_ENVIRON=FALSE
EOF
printf '%s\n' "$end" >> "$site"

begin_managed_block "$profile"
printf '%s\n' 'source("/usr/local/share/renv-cache/site-bootstrap.R", local = TRUE)' "$end" >> "$profile"

install -d -m 0755 -o "$USERNAME" /renv/cache /renv/local /renv/local/library
install -d -m 0700 -o "$USERNAME" /renv/runtime
echo "[OK] Configured build-owned defaults in $site"
