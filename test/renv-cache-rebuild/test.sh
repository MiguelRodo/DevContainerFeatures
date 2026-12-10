#!/usr/bin/env bash
set -euo pipefail

fixture=$(cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/renv-rebuild.XXXXXX")
project="$work/project"
config="$project/.devcontainer"
repository="$work/repository"
runtime="$work/runtime"
logs="$work/logs"
same_base=ghcr.io/rocker-org/devcontainer/r-ver:4.4@sha256:4e73f112147c9befd417b926e988a68f47128eb0827c582189e7eff1cc86d72f
other_base=rocker/r-ver:4.6.2@sha256:b344cf44c8cfb787d9e091cb88a9694fbc771e7600edaa7b545030babfc05bf3
old_feature=ghcr.io/miguelrodo/devcontainerfeatures/renv-cache@sha256:4316ae6c7178917b0341e71ed799dc373dcc5d9db073134e613f73de6a766d3a
container=

cleanup() {
    if [[ -n "$container" ]]; then
        docker rm -f "$container" >/dev/null
    fi
    printf 'Retained-workspace evidence at %s\n' "$work"
}
trap cleanup EXIT

mkdir -p "$config" "$project/renv" "$repository/src/contrib" "$runtime" "$logs"
cp -R "$fixture/../../src/renv-cache" "$config/feature"
cp "$fixture/check.R" "$project/check.R"
cp "$fixture/project.lock" "$project/renv.lock"
cp "$fixture/bootstrap.lock" "$config/bootstrap.lock"

curl -fsSL --retry 3 https://cloud.r-project.org/src/contrib/Archive/renv/renv_1.0.3.tar.gz \
    -o "$config/renv_1.0.3.tar.gz"
printf '%s  %s\n' 985a1432144a662d34af4b55a3e38c4fc030551ba077f68541af91a1a70f5eb4 "$config/renv_1.0.3.tar.gz" |
    sha256sum -c -
tar -xzf "$config/renv_1.0.3.tar.gz" -O renv/inst/resources/activate.R |
    sed 's/\.\.version\.\./"1.0.3"/; s/\.\.sha\.\./NULL/' > "$project/renv/activate.R"
printf '%s\n' 'source("renv/activate.R")' > "$project/.Rprofile"
printf '%s\n' 'DCF_RETAINED_USER_SETTING=true' > "$project/.Renviron"
(
    cd "$project"
    sha256sum .Rprofile .Renviron renv/activate.R renv.lock > "$work/startup.sha"
)

if ! docker run --rm --network=none --user "$(id -u):$(id -g)" -e HOME=/tmp \
    --volume "$fixture/package:/fixture-package:ro" --volume "$repository/src/contrib:/contrib" \
    --workdir /contrib "$same_base" bash -ec '
        R CMD build --no-build-vignettes /fixture-package
        Rscript --vanilla -e "tools::write_PACKAGES(\".\", type = \"source\")"
    ' > "$logs/source.log" 2>&1; then
    cat "$logs/source.log" >&2
    exit 1
fi

prepare_config() {
    local base=$1 feature=$2
    cat > "$config/Dockerfile" <<EOF_DOCKER
FROM $base
USER root
RUN if test -f /etc/apt/sources.list.d/ubuntu.sources; then sed -i 's|http://|https://|g' /etc/apt/sources.list.d/ubuntu.sources; fi \\
    && if ! id rstudio >/dev/null 2>&1; then useradd --create-home --uid 1000 --user-group --shell /bin/bash rstudio; fi
COPY renv_1.0.3.tar.gz /opt/retained-bootstrap/renv_1.0.3.tar.gz
COPY bootstrap.lock /usr/local/share/renv-cache/lockfiles/retained-pin/renv.lock
EOF_DOCKER
    python3 - "$config/devcontainer.json" "$feature" "$repository" "$runtime" <<'PY'
import json
from pathlib import Path
import sys

name, feature, repository, runtime = sys.argv[1:]
environment = {
    "RENV_PATHS_PREFIX_AUTO": "FALSE",
    "RENV_CONFIG_SANDBOX_ENABLED": "FALSE",
}
if feature != "./feature":
    environment["RENV_BOOTSTRAP_TARBALL"] = "/opt/retained-bootstrap/renv_1.0.3.tar.gz"
config = {
    "build": {"dockerfile": "Dockerfile"},
    "remoteUser": "rstudio",
    "workspaceFolder": "/workspaces/retained",
    "workspaceMount": "type=bind,source=${localWorkspaceFolder},target=/workspaces/retained",
    "mounts": [
        f"type=bind,source={runtime},target=/renv/runtime",
        f"type=bind,source={repository},target=/fixture-repository,readonly",
    ],
    "runArgs": ["--network=none"],
    "containerEnv": environment,
    "features": {feature: {
        "restore": False, "createUnifiedLockfile": "false", "installSystemRequirements": False,
    }},
}
Path(name).write_text(json.dumps(config, indent=2) + "\n")
PY
}

up() {
    local lane=$1 prior_image=
    local -a rebuild=()
    if [[ -n "$container" ]]; then
        prior_image=$(docker inspect "$container" --format '{{.Image}}')
        rebuild=(--remove-existing-container)
    fi
    if ! devcontainer up --workspace-folder "$project" "${rebuild[@]}" \
        > "$logs/$lane.json" 2> "$logs/$lane.log"; then
        cat "$logs/$lane.json" "$logs/$lane.log" >&2
        return 1
    fi
    local next
    next=$(python3 -c 'import json, sys; print(json.load(sys.stdin)["containerId"])' < "$logs/$lane.json")
    test "$next" != "$container"
    container=$next
    test "$(docker inspect "$container" --format '{{.Image}}')" != "$prior_image"
    test "$(docker inspect "$container" --format '{{.HostConfig.NetworkMode}}')" = none
    docker inspect "$container" --format '{{.Id}} {{.Image}} {{.Config.Image}}' > "$logs/$lane-image.txt"
}

run() {
    docker exec --user rstudio --workdir /workspaces/retained "$container" "$@"
}

verify() {
    local label=$1 version=$2 mode=${3:-present}
    run R --slave -f check.R --args "$version" "$mode" | tee "$logs/$label-r.txt"
    run Rscript check.R "$version" "$mode" | tee "$logs/$label.txt"
    diff -u <(grep '^Paths:' "$logs/$label-r.txt") <(grep '^Paths:' "$logs/$label.txt")
    (
        cd "$project"
        sha256sum -c "$work/startup.sha"
    )
}

restore() {
    local label=$1
    shift
    run "$@" renv-cache-restore --restore > "$logs/$label-restore.log" 2>&1
}

dll_stamp() {
    local path
    path=$(awk '/^Paths:/ {print $NF; exit}' "$logs/$1.txt")
    run stat -c '%i %s %Y' "$path"
    run sha256sum "$path"
}

verify_reuse() {
    local initial=$1 latest=$2
    dll_stamp "$latest" > "$logs/$latest-dll.txt"
    diff -u <(grep '^Paths:' "$logs/$initial.txt") <(grep '^Paths:' "$logs/$latest.txt")
    cmp "$logs/$initial-dll.txt" "$logs/$latest-dll.txt"
}

prepare_config "$same_base" "$old_feature"
up before
verify before-miss 4.4.3 absent
# Seed with the original image's stock renv and the local source repository.
run Rscript -e 'renv::restore(packages = "dcRetained", prompt = FALSE)' > "$logs/before-restore.log" 2>&1
verify before 4.4.3
dll_stamp before > "$logs/before-dll.txt"

# Leave the mount and workspace intact, with no package repository to fetch from.
mv "$repository/src" "$repository/src.hidden"
prepare_config "$same_base" ./feature
up retained
verify retained-before-restore 4.4.3
restore retained
verify retained 4.4.3
verify_reuse before retained

prepare_config "$other_base" ./feature
up other
verify other-miss 4.6.2 absent
# The source archive may be portable. Hide download caches to test for a compiled cache hit.
download_paths=(env RENV_PATHS_SOURCE=/renv/runtime/source-4.6 RENV_PATHS_BINARY=/renv/runtime/binary-4.6)
status=0
restore other-miss "${download_paths[@]}" || status=$?
test "$status" = 2
grep -F 'dcRetained=missing/missing' "$logs/other-miss-restore.log"
verify other-after-miss 4.6.2 absent

mv "$repository/src.hidden" "$repository/src"
restore other "${download_paths[@]}"
verify other 4.6.2
dll_stamp other > "$logs/other-dll.txt"
test "$(awk 'NR == 2 {print $1}' "$logs/before-dll.txt")" != "$(awk 'NR == 2 {print $1}' "$logs/other-dll.txt")"

mv "$repository/src" "$repository/src.hidden"
restore other-repeat "${download_paths[@]}"
verify other-repeat 4.6.2
verify_reuse other other-repeat

prepare_config "$same_base" ./feature
up return
restore return
verify return 4.4.3
verify_reuse before return
