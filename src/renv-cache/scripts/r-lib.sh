#!/usr/bin/env bash

# Exit immediately if an error occurs
set -e

# Determine the path to the system-wide Renviron.site using R itself
if command -v Rscript >/dev/null 2>&1; then
    RENVSITE=$(Rscript -e "cat(file.path(R.home(), 'etc', 'Renviron.site'))")
else
    echo "R is not installed or not found in PATH"
    exit 1
fi

# Create the Renviron.site file if it doesn't exist
if [ ! -f "$RENVSITE" ]; then
    echo "Creating system-wide Renviron.site file at $RENVSITE"
    mkdir -p "$(dirname "$RENVSITE")"
    touch "$RENVSITE"
fi

# Define the workspace directory
workspace_dir="/workspaces"

# Update Renviron.site idempotently
sed -i '/^# Set R library paths and renv variables$/d; /^RENV_PATHS_ROOT=/d; /^RENV_PATHS_LIBRARY_ROOT=/d; /^RENV_PATHS_CACHE=/d; /^R_LIBS=/d' "$RENVSITE"
cat << EOF | tee -a "$RENVSITE"
# Set R library paths and renv variables
RENV_PATHS_ROOT=/renv/local
RENV_PATHS_LIBRARY_ROOT=${workspace_dir}/.local/lib/R/library
RENV_PATHS_CACHE=/renv/cache
R_LIBS=${workspace_dir}/.local/lib/R
EOF

# Create the necessary directories
mkdir -p "/renv/local"
mkdir -p "/renv/cache"
mkdir -p "${workspace_dir}/.cache/R/pkgcache/pkg" # pak cache directory
mkdir -p "${workspace_dir}/.local/lib/R/library"

# Note: Set permissive permissions to allow access regardless of UID changes
# The updateUID step may change the remote user's UID after this script runs
chmod -R a+rwX "/renv/local" "/renv/cache" "${workspace_dir}/.cache" "${workspace_dir}/.local"

echo "[OK] R library paths and renv variables have been set in $RENVSITE"
