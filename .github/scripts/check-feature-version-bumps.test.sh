#!/usr/bin/env bash
set -euo pipefail

guard_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
guard="${guard_dir}/check-feature-version-bumps.sh"
tmp=$(mktemp -d)
trap 'rm -rf "${tmp}"' EXIT
cd "${tmp}"

git init -q
git config user.email test@example.com
git config user.name test
mkdir -p src/a/docs src/b
printf '%s\n' '{"version":"1.0.0"}' > src/a/devcontainer-feature.json
printf '%s\n' '{"version":"1.0.0"}' > src/b/devcontainer-feature.json
printf '%s\n' 'echo a' > src/a/install.sh
printf '%s\n' 'echo b' > src/b/install.sh
git add . && git commit -qm initial
initial=$(git rev-parse HEAD)

printf '%s\n' '# docs' > src/a/docs/README.md
git add . && git commit -qm docs
docs=$(git rev-parse HEAD)
bash "${guard}" "${initial}" "${docs}"

printf '%s\n' 'echo changed' >> src/a/install.sh
git add . && git commit -qm no-bump
no_bump=$(git rev-parse HEAD)
if bash "${guard}" "${docs}" "${no_bump}" >output 2>&1; then
    echo 'expected behaviour change without a version bump to fail'
    exit 1
fi
grep -q 'a shipped files changed' output

printf '%s\n' '{"version":"1.0.1"}' > src/a/devcontainer-feature.json
git add . && git commit -qm bumped
bumped=$(git rev-parse HEAD)
bash "${guard}" "${docs}" "${bumped}"

printf '%s\n' 'echo changed-again' >> src/a/install.sh
printf '%s\n' 'echo changed' >> src/b/install.sh
printf '%s\n' '{"version":"1.0.2"}' > src/a/devcontainer-feature.json
git add . && git commit -qm multi-feature
multi=$(git rev-parse HEAD)
if bash "${guard}" "${bumped}" "${multi}" >output 2>&1; then
    echo 'expected an unbumped feature in a multi-feature change to fail'
    exit 1
fi
grep -q 'b shipped files changed' output

mkdir -p src/renv-cache
metadata=src/renv-cache/devcontainer-feature.json
printf '%s\n' '{"version":"1.19.1","description":"Cache"}' > "${metadata}"
git add src && git commit -qm published
published=$(git rev-parse HEAD)

expect_cache_failure() {
    if bash "${guard}" "$1" HEAD >output 2>&1; then
        echo 'expected an unbumped renv-cache change to fail'
        exit 1
    fi
    grep -q 'renv-cache shipped files changed' output
}

printf '%s\n' '{"version":"1.19.1","description":"Deprecated"}' > "${metadata}"
git commit -qam description-only
expect_cache_failure "${published}"

printf '%s\n' '{"version":"1.19.1","description":"Deprecated","deprecated":true}' > "${metadata}"
echo '# Deprecated' > src/renv-cache/README.md
git add src && git commit -qm retired
bash "${guard}" "${published}" HEAD
expect_cache_failure HEAD~

sed -i 's/Deprecated/Archived/' "${metadata}"
git commit -qam already-retired
expect_cache_failure HEAD~

sed -i 's/}$/,"options":{}}/' "${metadata}"
git commit -qam options
expect_cache_failure "${published}"

git restore --source=HEAD~ "${metadata}"
echo 'echo changed' > src/renv-cache/install.sh
git add src && git commit -qm installer
expect_cache_failure "${published}"
