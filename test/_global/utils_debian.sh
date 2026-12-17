#!/bin/bash
set -e

source dev-container-features-test-lib

make_fixture_repo() {
    local root=$1
    git init -q "$root/source"
    git -C "$root/source" config user.email test@example.com
    git -C "$root/source" config user.name "Dev Container test"
    printf 'fixture\n' > "$root/source/probe.txt"
    git -C "$root/source" add probe.txt
    git -C "$root/source" commit -qm fixture
    git clone -q --bare "$root/source" "$root/fixture.git"
}

test_versions() {
    test "$(repos --version)" = "repos version 2.11.0"
    test "$(setupmjr --version)" = "setupmjr version 0.20.1"
}

test_repos_clone() (
    set -e
    local tmp
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    make_fixture_repo "$tmp"
    mkdir "$tmp/workspace"
    printf 'file://%s fixture\n' "$tmp/fixture.git" > "$tmp/workspace/repos.list"
    cd "$tmp/workspace"
    repos clone
    test "$(cat fixture/probe.txt)" = fixture
)

test_setupmjr() (
    set -e
    local tmp
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    mkdir "$tmp/home"
    HOME="$tmp/home" setupmjr bash rc.d
    test -d "$tmp/home/.bashrc.d"
    grep -Fq '.bashrc.d' "$tmp/home/.bashrc"
)

test_run_on_start() (
    set -e
    local tmp
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    make_fixture_repo "$tmp"
    mkdir "$tmp/workspace"
    printf 'file://%s fixture\n' "$tmp/fixture.git" > "$tmp/workspace/repos.list"
    cd "$tmp/workspace"
    /usr/local/bin/utils-post-start
    test "$(cat fixture/probe.txt)" = fixture
)

test_user_updates() (
    set -e
    local tool result tmp
    for tool in setupmjr repos; do
        test "$(command -v "$tool")" = "$HOME/.local/bin/$tool" || return 1
        test -O "$HOME/.local/bin/$tool" || return 1
    done
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    cd "$tmp"
    export HOME="$tmp"
    export PATH="$HOME/.local/bin:$PATH"
    /usr/local/bin/utils-post-start
    for tool in setupmjr repos; do
        cmp "$HOME/.local/bin/$tool" "/usr/local/share/mjr-utils/$tool" || return 1
        # No backup exists in this fresh home. Exercise the real offline ownership check.
        result=$(PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin" "$tool" self-update --rollback 2>&1) && return 1
        [[ $result == *method=standalone* ]] || return 1
        printf "user update\n" > replacement
        mv replacement "$HOME/.local/bin/$tool" || return 1
    done
    /usr/local/bin/utils-post-start
    for tool in setupmjr repos; do
        test "$(cat "$HOME/.local/bin/$tool")" = 'user update' || return 1
    done
)

check "user installs support updates and survive restarts" test_user_updates
check "default versions are pinned" test_versions
check "repos clones a local repository" test_repos_clone
check "setupmjr configures bash rc.d" test_setupmjr
check "runOnStart clones repos.list" test_run_on_start

reportResults
