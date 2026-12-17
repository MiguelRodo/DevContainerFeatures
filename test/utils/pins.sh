#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
# shellcheck source=src/utils/release.sh
source src/utils/release.sh

fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
pins=src/utils/pins.txt
test -s "$pins"

while read -r name version; do
    for arch in amd64 arm64; do
        release_digest "$name" "$version" "$arch" '' >/dev/null
    done
done < <({
    # Defaults and versions used by existing downstream configurations must
    # remain resolvable even if both architecture rows disappear.
    printf 'repos %s\n' 2.7.0 2.8.0 2.9.0 2.10.0 2.11.0
    printf 'setupmjr %s\n' 0.7.4 0.10.0 0.12.6 0.14.0 0.15.0 0.19.0 0.20.1
    cut -d' ' -f1-2 "$pins"
} | sort -u)

if [[ ${1:-} == --live ]]; then
    while read -r name version arch digest commit url; do
        [[ $commit =~ ^[a-f0-9]{40}$ ]]
        [[ $url == "https://github.com/MiguelRodo/$name/releases/download/v$version/${name}_linux_$arch" ]]
        [[ $(release_digest "$name" "$version" "$arch" '') == "$digest" ]]
        install_release_binary "$name" "$version" "$arch" "$digest" "$fixture"
    done < "$pins"
    exit
fi

reject() {
    if "$@" 2>"$fixture/error"; then
        echo "Unexpected success: $*" >&2
        exit 1
    fi
    cat "$fixture/error"
}

curl() {
    [[ $* == *"https://github.com/MiguelRodo/repos/releases/download/v9.9.9/repos_linux_amd64"* ]] || return 1
    cp "$fixture/release" "${!#}"
}
printf 'original\n' > "$fixture/release"
digest=$(sha256sum "$fixture/release" | cut -d' ' -f1)
reject release_digest repos 9.9.9 amd64 ''
reject release_digest repos 9.9.9 amd64 bogus
reject release_digest repos latest amd64 "$digest"
reject release_digest repos 2.8.0 amd64 "$digest"
[[ $(release_digest repos 9.9.9 amd64 "$digest") == "$digest" ]]

install_release_binary repos 9.9.9 amd64 "$digest" "$fixture"
printf 'runtime update\n' > "$fixture/repos"
install_release_binary repos 9.9.9 amd64 "$digest" "$fixture"
cmp "$fixture/repos" "$fixture/release"
printf 'replaced upstream\n' > "$fixture/release"
reject install_release_binary repos 9.9.9 amd64 "$digest" "$fixture"
[[ $(cat "$fixture/repos") == original ]]
