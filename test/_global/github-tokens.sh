#!/bin/bash

# Test file for github-tokens feature (basic installation)
#
# This test verifies that the github-tokens feature installs correctly
# with default options.

set -e

# Optional: Import test library bundled with the devcontainer CLI
source dev-container-features-test-lib

echo "🧪 Testing github-tokens feature basic installation"

# Check that the post-create script exists and is executable
check "github-tokens-post-create exists" test -f /usr/local/bin/github-tokens-post-create
check "github-tokens-post-create is executable" test -x /usr/local/bin/github-tokens-post-create

# Check that the github-pat script exists and is executable
check "github-tokens-github-pat exists" test -f /usr/local/bin/github-tokens-github-pat
check "github-tokens-github-pat is executable" test -x /usr/local/bin/github-tokens-github-pat

# Check that the bashrc-d script exists and is executable
check "github-tokens-bashrc-d exists" test -f /usr/local/bin/github-tokens-bashrc-d
check "github-tokens-bashrc-d is executable" test -x /usr/local/bin/github-tokens-bashrc-d

# Check that the config file and system-wide profile hook were created
check "github-tokens config file exists" test -f /usr/local/etc/github-tokens-github-pat.env
check "profile.d hook exists" test -f /etc/profile.d/github-tokens.sh

# Verify fresh login shell syncs GITHUB_PAT, GH_TOKEN, and GITHUB_TOKEN
check "fresh login shell syncs GH_TOKEN and GITHUB_TOKEN from GITHUB_PAT" bash -c '
    out=$(env -i PATH="$PATH" GITHUB_PAT="ghp_test_pat" GITHUB_TOKEN="ghs_scoped" sh -l -c "printf \"%s|%s|%s\" \"\$GITHUB_PAT\" \"\$GH_TOKEN\" \"\$GITHUB_TOKEN\"")
    test "$out" = "ghp_test_pat|ghp_test_pat|ghp_test_pat"
'

echo "✅ github-tokens feature installed correctly"

# Report result
reportResults
