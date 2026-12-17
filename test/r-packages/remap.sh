#!/usr/bin/env bash
# Exercise the UID change Dev Containers makes after building an image.
set -euo pipefail
cd "$(dirname "$0")/../.."
docker run --rm -v "$PWD/src/r-packages:/feature:ro" rocker/r-ver:4.4.3 bash -ec '
    useradd -m analyst
    INSTALLRENV3=false _REMOTE_USER=analyst bash /feature/install.sh
    usermod -u 19001 analyst
    runuser -u analyst -- bash -ec "
        cd /home/analyst
        r-packages-connect
        touch /r-packages/library/write-test
        test -f .r-packages/library/write-test
    "
'
