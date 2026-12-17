#!/usr/bin/env bash
set -e

[ "$(id -u)" -eq 0 ] || { echo "Please run as root (or via sudo)." >&2; exit 1; }

INSTALL_REPOS=${INSTALLREPOS:-true}
REPOS_VERSION=${REPOSVERSION:-2.11.0}
INSTALL_SETUPMJR=${INSTALLSETUPMJR:-true}
SETUPMJR_VERSION=${SETUPMJRVERSION:-0.20.1}
RUN_ON_START=${RUNONSTART:-false}

for opt_pair in "installRepos:$INSTALL_REPOS" "installSetupmjr:$INSTALL_SETUPMJR" "runOnStart:$RUN_ON_START"; do
    opt_name="${opt_pair%%:*}"
    opt_val="${opt_pair#*:}"
    if [ "$opt_val" != "true" ] && [ "$opt_val" != "false" ]; then
        echo "Error: Invalid boolean value for ${opt_name}: '${opt_val}'. Must be 'true' or 'false'." >&2
        exit 1
    fi
done

POST_START_SCRIPT=/usr/local/bin/utils-post-start

if [ "$INSTALL_REPOS" = "false" ] && [ "$INSTALL_SETUPMJR" = "false" ]; then
    printf '#!/usr/bin/env bash\n' > "$POST_START_SCRIPT"
    install -m 755 "$POST_START_SCRIPT" /usr/local/bin/utils-ensure
    chmod +x "$POST_START_SCRIPT"
    echo "Both installRepos and installSetupmjr are false. Nothing to do."
    exit 0
fi

feature_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=src/utils/release.sh
source "$feature_dir/release.sh"
arch=$(release_arch)
if [ "$INSTALL_REPOS" = "true" ]; then
    repos_digest=$(release_digest repos "${REPOS_VERSION#v}" "$arch" "${REPOSSHA256:-}")
fi
if [ "$INSTALL_SETUPMJR" = "true" ]; then
    setupmjr_digest=$(release_digest setupmjr "${SETUPMJR_VERSION#v}" "$arch" "${SETUPMJRSHA256:-}")
fi

# Install runtime dependencies using the image's native package manager.
if command -v apt-get >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y --no-install-recommends ca-certificates curl git jq wget
    mkdir -p -m 755 /etc/apt/keyrings
    curl -fsSL --retry 3 --retry-delay 2 https://cli.github.com/packages/githubcli-archive-keyring.gpg -o /etc/apt/keyrings/githubcli-archive-keyring.gpg
    chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" > /etc/apt/sources.list.d/github-cli.list
    apt-get update
    apt-get install -y --no-install-recommends gh
elif command -v apk >/dev/null 2>&1; then
    apk add --no-cache bash ca-certificates curl git jq github-cli gcompat
elif command -v dnf >/dev/null 2>&1; then
    dnf install -y bash ca-certificates curl git jq gh
    dnf clean all
elif command -v yum >/dev/null 2>&1; then
    yum install -y bash ca-certificates curl git jq gh
    yum clean all
elif command -v pacman >/dev/null 2>&1; then
    pacman -Sy --noconfirm bash ca-certificates curl git jq github-cli
else
    echo "Warning: unknown package manager. Required dependencies: bash, ca-certificates, curl, git, jq, gh, sha256sum" >&2
fi

command -v sha256sum >/dev/null 2>&1 || { echo "Error: sha256sum is required." >&2; exit 1; }

seed=/usr/local/share/mjr-utils
mkdir -p "$seed" /etc/profile.d
tools=()
if [ "$INSTALL_REPOS" = "true" ]; then
    install_release_binary repos "${REPOS_VERSION#v}" "$arch" "$repos_digest" "$seed"
    tools+=(repos)
fi

if [ "$INSTALL_SETUPMJR" = "true" ]; then
    install_release_binary setupmjr "${SETUPMJR_VERSION#v}" "$arch" "$setupmjr_digest" "$seed"
    tools+=(setupmjr)
fi

# Use the same unprivileged copy step during build and at container creation.
{
    printf '#!/usr/bin/env bash\nset -eu\nset -- %s\n' "${tools[*]}"
    cat <<'EOF'
bin="${HOME:?}/.local/bin"
mkdir -p "$bin"
for tool in "$@"; do
    target="$bin/$tool"
    if [[ ! -e $target && ! -L $target ]]; then
        tmp=$(mktemp "$bin/.$tool.XXXXXX")
        trap 'rm -f "$tmp"' EXIT
        cp "/usr/local/share/mjr-utils/$tool" "$tmp"
        chmod 755 "$tmp"
        ln "$tmp" "$target"
        rm -f "$tmp"
        trap - EXIT
    fi
done
EOF
} > /usr/local/bin/utils-ensure
chmod 755 /usr/local/bin/utils-ensure
su -s /bin/bash -c /usr/local/bin/utils-ensure "${_REMOTE_USER:-root}"

install -m 644 "$feature_dir/path.sh" /etc/profile.d/mjr-utils.sh
for rc in /etc/bash.bashrc /etc/bash/bashrc /etc/zsh/zshrc /etc/zshrc; do
    if [[ -f $rc ]] && ! grep -Fqx '. /etc/profile.d/mjr-utils.sh' "$rc"; then
        printf '\n. /etc/profile.d/mjr-utils.sh\n' >> "$rc"
    fi
done

if command -v apt-get >/dev/null 2>&1; then
    apt-get clean
    rm -rf /var/lib/apt/lists/*
fi

cat > "$POST_START_SCRIPT" << 'EOF'
#!/usr/bin/env bash
set -e
/usr/local/bin/utils-ensure
# shellcheck source=/dev/null
. /etc/profile.d/mjr-utils.sh
EOF

if [ "$INSTALL_REPOS" = "true" ] && [ "$RUN_ON_START" = "true" ]; then
    cat >> "$POST_START_SCRIPT" << 'EOF'
REPOS_LIST="${REPOS_LIST:-repos.list}"
if [ -f "$REPOS_LIST" ]; then
  repos clone
else
  echo "Info: No repos.list file found. Skipping repository setup."
  echo "Create a repos.list file and run 'repos clone' to clone repositories."
fi
EOF
fi

chmod +x "$POST_START_SCRIPT"
echo "MiguelRodo Utils feature installation complete!"
