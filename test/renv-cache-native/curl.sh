#!/usr/bin/env bash
# Serve only the expected public Contents API request. Tool downloads use real curl.
set -euo pipefail
case "${!#}" in
    'https://api.github.com/repos/fixture/public/contents/renv/profiles/course/renv.lock?ref=term') ;;
    https://api.github.com/repos/fixture/*) exit 22 ;;
    *) exec /usr/bin/curl "$@" ;;
esac
while [[ $1 != -o ]]; do shift; done
# Construct the private records inside the feature build step. Never COPY an
# unsanitised lockfile into an earlier image layer.
jq '
    def record($name; $dep):
        {Package:$name, Version:"1.0.0", Source:"Repository", Repository:"CRAN", Requirements:[$dep]};
    .Packages += {
        dcGrandchild:record("dcGrandchild"; "dcChild"),
        dcChild:record("dcChild"; "dcSecret"),
        dcSecret:record("dcSecret"; "R")
    }
' /opt/native/expected.lock > "$2"
printf 200
