#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
base=${RENV_LIFECYCLE_BASE:-ghcr.io/rocker-org/devcontainer/r-ver:4.4@sha256:4e73f112147c9befd417b926e988a68f47128eb0827c582189e7eff1cc86d72f}
work=$(mktemp -d "${TMPDIR:-/tmp}/renv-cache-lifecycle.XXXXXX")
image="local/renv-cache-lifecycle:$(basename "$work")"
containers=()
declare -A images=(["$image"]=1)
cleanup() {
    for id in "${containers[@]}"; do
        docker container rm --force "$id" >/dev/null 2>&1 || true
    done
    for tag in "${!images[@]}"; do
        docker image rm "$tag" >/dev/null 2>&1 || true
    done
}
trap cleanup EXIT
echo "Lifecycle timings and logs: $work"

mkdir -p "$work/feature/.devcontainer"
cp "$repo/test/renv-cache-sif/renv.lock" "$work/feature/.devcontainer/"
cp -R "$repo/src/renv-cache" "$work/feature/.devcontainer/"
cat > "$work/feature/.devcontainer/Dockerfile" <<EOF
FROM $base
USER root
COPY renv.lock /usr/local/share/renv-cache/lockfiles/lifecycle/renv.lock
EOF
cat > "$work/feature/.devcontainer/devcontainer.json" <<'EOF'
{
  "build": {"dockerfile": "Dockerfile"},
  "remoteUser": "rstudio",
  "features": {"./renv-cache": {"installSystemRequirements": false}}
}
EOF

printf 'workspace\toperation\tmilliseconds\n' > "$work/timings.tsv"
measure() {
    local start elapsed
    local log="$work/$case-$operation.log"
    start=$(date +%s%N)
    if "$@" > "$log" 2>&1; then
        elapsed=$((($(date +%s%N) - start) / 1000000))
        printf '%s\t%s\t%s\n' "$case" "$operation" "$elapsed" | tee -a "$work/timings.tsv"
    else
        local status=$?
        tail -n 80 "$log" >&2
        return "$status"
    fi
}

case=image operation=feature-build
# --no-cache also forces a pull, which fails for local base overrides.
build_flags=()
if [[ -z ${RENV_LIFECYCLE_BASE:-} ]]; then build_flags+=(--no-cache); fi
measure devcontainer build "${build_flags[@]}" --workspace-folder "$work/feature" --image-name "$image"
{
    printf 'base=%s\ncli=%s\n' "$base" "$(devcontainer --version)"
    docker image inspect --format 'image_bytes={{.Size}}' "$image"
    docker run --rm --network none --entrypoint sh "$image" -ec '
        Rscript --version
        du -sb /renv/cache | sed "s/^[[:digit:]]*/cache_bytes=&/"
    '
} | tee "$work/image.txt"
printf 'workspace\thits\tmisses\n' > "$work/cache.tsv"
baked=/usr/local/share/renv-cache/bootstrap/renv_1.0.3.tar.gz
docker run --rm --network none --entrypoint tar "$image" \
    -xOzf "$baked" renv/inst/resources/activate.R |
    sed -e 's/\.\.version\.\./"1.0.3"/g' -e 's/\.\.sha\.\./NULL/g' > "$work/activate.R"

write_config() {
    python3 - "$workspace" "$runtime" "$1" <<'PY'
import json
from pathlib import Path
import sys

workspace, runtime, revision = sys.argv[1:]
config = {
    "build": {"dockerfile": "Dockerfile", "args": {"LIFECYCLE_REVISION": revision}},
    "remoteUser": "rstudio",
    "workspaceFolder": "/work",
    "workspaceMount": "source=${localWorkspaceFolder},target=/work,type=bind",
    "mounts": [f"source={runtime},target=/renv/runtime,type=bind"],
    "runArgs": ["--network=none"],
}
Path(workspace, ".devcontainer", "devcontainer.json").write_text(json.dumps(config) + "\n")
PY
}

up() {
    local result="$work/$case-$operation.json"
    local container_image
    measure devcontainer up --workspace-folder "$workspace" \
        --include-configuration --include-merged-configuration "$@"
    # The CLI emits one result JSON line in its text output.
    sed -n '/^{"outcome":/p' "$work/$case-$operation.log" > "$result"
    container=$(python3 - "$result" <<'PY'
import json
import sys

with open(sys.argv[1]) as stream:
    result = json.load(stream)
assert result["outcome"] == "success"
assert not result["configuration"].get("initializeCommand")
for hook in ("onCreateCommands", "updateContentCommands", "postCreateCommands",
             "postStartCommands", "postAttachCommands"):
    assert not result["mergedConfiguration"].get(hook), hook
print(result["containerId"])
PY
)
    containers+=("$container")
    container_image=$(docker container inspect "$container" --format '{{.Config.Image}}')
    if [[ "$container_image" == vsc-* ]]; then
        images["$container_image"]=1
        images["${container_image%-uid}"]=1
    fi
    test "$(docker container inspect "$container" --format '{{.HostConfig.NetworkMode}}')" = none
}

check_r() {
    local mode=$1
    shift
    measure devcontainer exec --workspace-folder "$workspace" \
        env "LIFECYCLE_MODE=$mode" "$@" -e '
        mode <- Sys.getenv("LIFECYCLE_MODE")
        stopifnot(Sys.info()[["effective_user"]] != "root", getwd() == "/work")
        if (mode == "no-lock") {
            stopifnot(!isNamespaceLoaded("renv"), !file.exists("renv.lock"),
                      !file.exists(".Rprofile"), !file.exists(".Renviron"),
                      !file.exists("renv/activate.R"))
        } else {
            lib <- .libPaths()[1L]
            stopifnot(getNamespaceVersion("renv") == "1.0.3",
                      startsWith(lib, "/renv/runtime/library/"),
                      file.exists(file.path(lib, "renv", "DESCRIPTION")))
            if (mode %in% c("warm", "partial")) {
                stopifnot(packageVersion("digest") == "0.6.37",
                          nchar(digest::digest("warm lifecycle")) == 32L,
                          "digest" %in% names(getLoadedDLLs()),
                          startsWith(normalizePath(file.path(lib, "digest")), "/renv/cache/"))
            } else {
                stopifnot(!file.exists(file.path(lib, "digest")))
            }
            stopifnot(!file.exists(file.path(lib, "dcLifecycleMissing")))
            if (mode %in% c("warm", "partial")) {
                requested <- setdiff(names(renv::lockfile_read("renv.lock")[["Packages"]]), "renv")
                hits <- sum(startsWith(normalizePath(file.path(lib, requested), mustWork = FALSE), "/renv/cache/"))
                cat(sprintf("cache\t%d\t%d\n", hits, length(requested) - hits))
            }
        }
    '
    if [[ "$operation" == check-created && "$mode" == warm || "$mode" == partial ]]; then
        grep -m1 $'^cache\t' "$work/$case-$operation.log" | sed "s/^cache/$case/" | tee -a "$work/cache.tsv"
    fi
}

home_startup_state() {
    # Expand HOME inside the container.
    # shellcheck disable=SC2016
    devcontainer exec --workspace-folder "$workspace" sh -c '
        for file in "$HOME/.Renviron" "$HOME/.Rprofile"; do
            if [ -f "$file" ]; then
                sha256sum "$file"
            else
                printf "absent %s\n" "$file"
            fi
        done
    '
}

for case in warm missing no-lock; do
    workspace="$work/$case/project"
    runtime="$work/$case/runtime"
    mkdir -p "$workspace/.devcontainer" "$runtime"
    cat > "$workspace/.devcontainer/Dockerfile" <<EOF
FROM $image
ARG LIFECYCLE_REVISION
LABEL io.miguelrodo.lifecycle-revision="\$LIFECYCLE_REVISION"
EOF
    write_config initial
    if [[ "$case" != no-lock ]]; then
        mkdir "$workspace/renv"
        cp "$work/activate.R" "$workspace/renv/activate.R"
        cp "$repo/test/renv-cache-sif/renv.lock" "$workspace/renv.lock"
        printf 'source("renv/activate.R")\n' > "$workspace/.Rprofile"
        printf 'RENV_PATHS_PREFIX_AUTO=TRUE\n' > "$workspace/.Renviron"
        if [[ "$case" == missing ]]; then
            python3 - "$workspace/renv.lock" <<'PY'
import json
from pathlib import Path
import sys

lock = Path(sys.argv[1])
data = json.loads(lock.read_text())
data["Packages"]["dcLifecycleMissing"] = {
    "Package": "dcLifecycleMissing", "Version": "1.0.0",
    "Source": "Repository", "Repository": "CRAN",
}
lock.write_text(json.dumps(data, indent=2) + "\n")
PY
        fi
        sha256sum "$workspace"/{renv.lock,.Rprofile,.Renviron,renv/activate.R} > "$work/$case.sha256"
    fi

    operation=create
    up
    initial=$container
    initial_image=$(docker container inspect "$container" --format '{{.Image}}')
    test -z "$(find "$runtime" -mindepth 1 -print -quit)"
    home_startup_state > "$work/$case-home.initial"
    if [[ "$case" == warm ]]; then
        operation=first-r
        check_r missing Rscript
        operation=explicit-restore
        measure devcontainer exec --workspace-folder "$workspace" renv-cache-restore --restore
    fi
    operation=check-created
    check_r "$case" Rscript

    for repetition in 1 2 3; do
        operation="reopen-$repetition"
        up
        test "$container" = "$initial"
        operation="r-after-reopen-$repetition"
        check_r "$case" Rscript
    done

    docker container stop "$container" >/dev/null
    operation=restart
    up
    test "$container" = "$initial"
    operation=check-restarted
    check_r "$case" Rscript
    home_startup_state | cmp "$work/$case-home.initial" -

    write_config rebuilt
    operation=rebuild
    up --remove-existing-container
    test "$container" != "$initial"
    test "$(docker container inspect "$container" --format '{{.Image}}')" != "$initial_image"
    operation=check-rebuilt
    check_r "$case" Rscript
    operation=ordinary-r-after-rebuild
    check_r "$case" R --slave
    if [[ "$case" == missing ]]; then
        # Verify that a reported miss leaves an already usable exact package in place.
        operation=seed-cached-package
        measure devcontainer exec --workspace-folder "$workspace" \
            renv-cache-restore --restore --exclude dcLifecycleMissing
        status=0
        devcontainer exec --workspace-folder "$workspace" \
            env RENV_CONFIG_REPOS_OVERRIDE=file:///nonexistent-renv-lifecycle-repository \
            renv-cache-restore --restore \
            > "$work/missing-explicit-restore.log" 2>&1 || status=$?
        if [[ "$status" != 2 ]] || ! grep -qF dcLifecycleMissing "$work/missing-explicit-restore.log"; then
            cat "$work/missing-explicit-restore.log" >&2
            exit 1
        fi
        operation=check-partial
        check_r partial Rscript
    fi
    home_startup_state | cmp "$work/$case-home.initial" -
    if [[ "$case" == no-lock ]]; then
        test -z "$(find "$runtime" -mindepth 1 -print -quit)"
    else
        sha256sum -c "$work/$case.sha256"
    fi
done

echo "Dev Container create, reopen, restart and rebuild verified."
