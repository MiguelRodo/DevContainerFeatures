#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
docker run --rm -v "$PWD/src/r-packages:/feature:ro" rocker/r-ver:4.4.3 bash -ec '
    cd /feature
    bash install.sh
    # Both reruns must use the installed bundle.
    curl() { touch /tmp/download-attempt; return 1; }
    export -f curl
    export https_proxy=http://127.0.0.1:9
    bash install.sh
    mv /opt/renv3/lib/renv3/jsonlite/libs/jsonlite.so /tmp/
    if bash install.sh; then
        echo "Accepted a damaged CLI library" >&2
        exit 1
    fi
    test ! -e /tmp/download-attempt
'
