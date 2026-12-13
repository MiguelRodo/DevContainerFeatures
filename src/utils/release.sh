#!/usr/bin/env bash

release_arch() {
    case "$(uname -m)" in
        x86_64|amd64) echo amd64 ;;
        arm64|aarch64) echo arm64 ;;
        *) echo "Error: unsupported architecture: $(uname -m)" >&2; return 1 ;;
    esac
}

release_digest() {
    local name=$1 version=$2 arch=$3 supplied=$4 pinned
    if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "Error: invalid version '$version'; expected X.Y.Z." >&2
        return 1
    fi
    pinned=$(awk -v name="$name" -v version="$version" -v arch="$arch" \
        '$1 == name && $2 == version && $3 == arch {print $4}' \
        "$(dirname "${BASH_SOURCE[0]}")/pins.txt") || return 1
    if [[ -n $supplied && -n $pinned && ${supplied,,} != "$pinned" ]]; then
        echo "Error: ${name}Sha256 conflicts with the pin for $name $version $arch." >&2
        return 1
    fi
    local digest=${pinned:-${supplied,,}}
    if [[ ! $digest =~ ^[0-9a-f]{64}$ ]]; then
        echo "Error: no valid pin for $name $version $arch. Set ${name}Sha256 to a trusted SHA-256." >&2
        return 1
    fi
    echo "$digest"
}

install_release_binary() (
    set -e
    local name=$1 version=$2 arch=$3 expected=$4 dest=$5 tmp
    local url="https://github.com/MiguelRodo/${name}/releases/download/v${version}/${name}_linux_${arch}"
    tmp=$(mktemp -d "$dest/.utils.XXXXXX") || exit 1
    trap 'rm -rf "$tmp"' EXIT
    echo "Installing $name $version ($arch)..."
    curl -fsSL --retry 3 --retry-delay 2 "$url" -o "$tmp/$name" || exit 1
    if ! printf '%s  %s\n' "$expected" "$tmp/$name" | sha256sum -c -; then
        echo "Error: checksum verification failed for $name $version $arch." >&2
        exit 1
    fi
    chmod 0755 "$tmp/$name" || exit 1
    mv -f "$tmp/$name" "$dest/$name"
)
