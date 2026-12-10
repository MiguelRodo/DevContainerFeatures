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

begin_managed_block "$site"
while IFS='=' read -r name value; do
    if ! grep -Eq "^[[:space:]]*${name}[[:space:]]*=" "$site"; then
        printf '%s=${%s-%s}\n' "$name" "$name" "$value" >> "$site"
    fi
done <<'EOF'
RENV_PATHS_CACHE=/renv/runtime/cache:/renv/cache
RENV_PATHS_ROOT=/renv/runtime/state
RENV_PATHS_LIBRARY_ROOT=/renv/runtime/library
RENV_PATHS_SANDBOX=/renv/runtime/sandbox
RENV_CONFIG_USER_ENVIRON=FALSE
EOF
printf '%s\n' "$end" >> "$site"

begin_managed_block "$profile"
printf '%s\n' 'source("/usr/local/share/renv-cache/site-bootstrap.R", local = TRUE)' "$end" >> "$profile"

install -d -m 0755 -o "$USERNAME" /renv/cache /renv/local /renv/local/library
install -d -m 0700 -o "$USERNAME" /renv/runtime
echo "[OK] Configured build-owned defaults in $site"
