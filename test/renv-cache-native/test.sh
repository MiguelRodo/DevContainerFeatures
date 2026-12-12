#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/renv-native.XXXXXXXX")
image="local/renv-native:$(basename "$work")"
cleanup() {
    docker image rm "$image-update" "$image" >/dev/null 2>&1 || true
    rm -rf -- "$work"
}
trap cleanup EXIT
config="$work/.devcontainer"
mkdir "$config"
cp "$repo"/test/renv-cache-native/{Dockerfile,devcontainer.json,curl.sh} "$repo/test/_global/renv-cache-recovery/fixture.R" "$config"
cp -R "$repo/src/renv-cache" "$config/"
devcontainer build --workspace-folder "$work" --image-name "$image"
docker run --rm --network none --user rstudio --tmpfs /opt/native/repo -i "$image" bash -s < "$repo/test/renv-cache-native/runtime.sh"

# Check every layer, including files later deleted.
docker image save "$image" -o "$work/image.tar"
python3 - "$work/image.tar" <<'PY'
import json, re, sys, tarfile

private = re.compile(rb"dc(Secret|Child|Grandchild)")
seen = False
with tarfile.open(sys.argv[1]) as image:
    manifest = json.load(image.extractfile("manifest.json"))[0]
    for name in manifest["Layers"]:
        with tarfile.open(fileobj=image.extractfile(name), mode="r|*") as layer:
            for member in layer:
                if private.search(member.name.encode()):
                    raise SystemExit(f"Excluded package in {name}: {member.name}")
                if member.isfile() and member.name.endswith(".lock"):
                    if private.search(layer.extractfile(member).read()):
                        raise SystemExit(f"Unfiltered lockfile in {name}: {member.name}")
                    if member.name.endswith("remote_fixture_public_term_course/renv.lock"):
                        seen = True
if not seen:
    raise SystemExit("Did not inspect the remote lockfile in the image")
print("No excluded packages or dependants in layer paths or lockfiles.")
PY

# Reuse the bootstrapped tools so the synthetic mirror only needs the test packages.
echo "FROM $image" > "$config/Dockerfile"
cat > "$config/devcontainer.json" <<'JSON'
{
    "build": {"dockerfile": "Dockerfile"},
    "remoteUser": "rstudio",
    "features": {
        "./renv-cache": {
            "restore": false, "update": true,
            "lockfileDir": "/opt/native/update",
            "cranMirror": "file:///opt/native/repo",
            "installSystemRequirements": false
        }
    }
}
JSON
devcontainer build --workspace-folder "$work" --image-name "$image-update"
docker run --rm --network none --user rstudio --tmpfs /opt/native/repo "$image-update" Rscript -e '
    lock <- renv::lockfile_read("/opt/native/update/project/renv.lock")
    cache <- grep("^/renv/cache/", renv::paths$cache(), value = TRUE)
    path <- Sys.glob(file.path(cache, "dcDep", "*", "*", "dcDep"))
    stopifnot(lock[["Packages"]][["dcDep"]][["Version"]] == "1.0.0", length(path) == 1L)
    ns <- loadNamespace("dcDep", lib.loc = dirname(path))
    stopifnot(as.character(getNamespaceVersion(ns)) == "2.0.0", getExportedValue(ns, "fixture")() == "2.0.0")'
echo "Update-only build cached the current version from the custom mirror and retained the original pin."
