#!/usr/bin/env bash
set -euo pipefail
[[ ${R_PACKAGES_MODE:-} != off ]] || exit 0
# Dev Container lifecycle commands start in the actual workspace.
workspace=$(realpath -e -- "${1:-$PWD}")
root=/r-packages
if awk '$5=="/r-packages" || index($5,"/r-packages/")==1 {found=1} END {exit !found}' /proc/self/mountinfo; then
    exit 0
fi
umask 077
target=$workspace/.r-packages
[[ -d $workspace && -w $workspace && ! -L $target && ! -L $root && -w $root ]] ||
    { echo 'Cannot connect writable R package storage' >&2; exit 1; }
for name in library renv; do
    dest=$root/$name
    if [[ -L $target/$name || ( -e $dest || -L $dest ) && $(readlink "$dest" || :) != "$target/$name" ]]; then
        echo "Refusing to replace existing storage for $name" >&2
        exit 1
    fi
done
mkdir -p "$target"
if [[ ! -e $target/.gitignore && ! -L $target/.gitignore ]]; then
    (set -C; printf '*\n' > "$target/.gitignore")
fi
# shellcheck disable=SC2015
[[ -f $target/.gitignore && ! -L $target/.gitignore ]] && grep -Fxq '*' "$target/.gitignore" ||
    { echo "Expected * in $target/.gitignore" >&2; exit 1; }
for name in library renv; do
    mkdir -p "$target/$name"
    [[ -w $target/$name ]]
    if [[ ! -L $root/$name ]]; then ln -sT "$target/$name" "$root/$name"; fi
done
