#!/usr/bin/env bash
set -euo pipefail
mkdir -p project repo/src/contrib custom
for spec in ordinary:rpPlain rpProject:rpProject; do
    dir=${spec%:*}
    mkdir -p "$dir/R"
    printf 'Package: %s\nVersion: 1.0\nTitle: Test\nDescription: Test.\nAuthor: Test\nMaintainer: Test <test@example.org>\nLicense: MIT\n' "${spec#*:}" > "$dir/DESCRIPTION"
    echo 'export(value)' > "$dir/NAMESPACE"
    echo 'value <- function() 42L' > "$dir/R/value.R"
done
tar -czf repo/src/contrib/rpProject_1.0.tar.gz rpProject
