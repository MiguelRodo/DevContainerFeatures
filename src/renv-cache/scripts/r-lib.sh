#!/usr/bin/env bash

set -euo pipefail

if [ "${1:-true}" = "false" ] && ! command -v Rscript >/dev/null 2>&1; then
    exit 0
fi

site="$(Rscript --vanilla -e 'cat(file.path(R.home(), "etc", "Renviron.site"))')"
site="$(readlink -f -- "$site")"
begin='# BEGIN devcontainer feature renv-cache'
end='# END devcontainer feature renv-cache'

if [ -f "$site" ] && grep -Fxq -e "$begin" -e "$end" "$site"; then
    if ! awk -v begin="$begin" -v end="$end" '
        $0 == begin { if (open) exit 1; open = 1 }
        $0 == end { if (!open) exit 1; open = 0 }
        END { if (open) exit 1 }
    ' "$site"; then
        echo "[ERROR] Malformed renv-cache block in $site." >&2
        exit 1
    fi
    sed -i "/^$begin\$/,/^$end\$/d" "$site"
fi

if [ "${1:-true}" = "false" ]; then
    exit 0
fi

if [ -s "$site" ] && [ "$(tail -c 1 "$site" | wc -l)" -eq 0 ]; then
    printf '\n' >> "$site"
fi
printf '%s\n' "$begin" >> "$site"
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
RENV_BOOTSTRAP_TARBALL=/usr/local/share/renv-cache/bootstrap
EOF
printf '%s\n' "$end" >> "$site"

install -d -m 0755 -o "$USERNAME" /renv/cache /renv/local /renv/local/library
install -d -m 0700 -o "$USERNAME" /renv/runtime
echo "[OK] Configured build-owned defaults in $site"
