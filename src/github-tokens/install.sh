#!/bin/sh
# POSIX-compatible bootstrap: ensure bash is available before proceeding
set -e

# Install bash if not present (e.g. Alpine Linux)
if ! command -v bash >/dev/null 2>&1; then
    echo "[INFO] bash not found, attempting to install..."
    if command -v apk >/dev/null 2>&1; then
        apk add --no-cache bash
    elif command -v apt-get >/dev/null 2>&1; then
        apt-get update && apt-get install -y --no-install-recommends bash && rm -rf /var/lib/apt/lists/*
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y bash
    elif command -v yum >/dev/null 2>&1; then
        yum install -y bash
    else
        echo "[ERROR] Could not install bash: no supported package manager found"
        exit 1
    fi
fi

# Re-exec under bash if not already running under bash
if [ -z "$BASH_VERSION" ]; then
    exec bash "$0" "$@"
fi
# --- Everything below runs under bash ---
set -e

ELEVATE_GITHUB_TOKEN="${ELEVATEGITHUBTOKEN:-true}"
OVERRIDE_GITHUB_TOKEN="${OVERRIDEGITHUBTOKEN:-false}"

# Function to copy a script and set its execute permissions
copy_and_set_execute_bit() {
    local script_name="$1"

    if ! cp "cmd/$script_name" "/usr/local/bin/github-tokens-$script_name"; then
        echo "[ERROR] Failed to copy cmd/$script_name" >&2
        exit 1
    fi

    if ! chmod 755 "/usr/local/bin/github-tokens-$script_name"; then
        echo "[ERROR] Failed to set execute bit for /usr/local/bin/github-tokens-$script_name" >&2
        exit 1
    fi
}

# Function to initialize a command file with a shebang
initialize_command_file() {
    local file_path="$1"
    if [ ! -f "$file_path" ]; then
        # Create the file with shebang if it does not exist
        printf '#!/usr/bin/env bash\n' > "$file_path"
    else
        # Check if shebang exists; add if missing (POSIX-safe, no GNU sed)
        if ! grep -q '^#!/usr/bin/env bash' "$file_path"; then
            tmp_file=$(mktemp)
            { echo '#!/usr/bin/env bash'; cat "$file_path"; } > "$tmp_file"
            mv "$tmp_file" "$file_path"
        fi
    fi
    # Set execute permissions
    chmod 755 "$file_path"
}

main() {
    PATH_POST_CREATE_COMMAND=/usr/local/bin/github-tokens-post-create
    initialize_command_file "$PATH_POST_CREATE_COMMAND"

    # Copy scripts to /usr/local/bin/
    copy_and_set_execute_bit bashrc-d
    copy_and_set_execute_bit github-pat

    # Write configuration for the github-pat script
    mkdir -p /usr/local/etc

    # 🛡️ Sentinel: Prevent command injection when file is sourced by validating booleans
    if [ "$ELEVATE_GITHUB_TOKEN" != "true" ]; then ELEVATE_GITHUB_TOKEN="false"; fi
    if [ "$OVERRIDE_GITHUB_TOKEN" != "true" ]; then OVERRIDE_GITHUB_TOKEN="false"; fi

    cat > /usr/local/etc/github-tokens-github-pat.env << EOF
ELEVATE_GITHUB_TOKEN=$ELEVATE_GITHUB_TOKEN
OVERRIDE_GITHUB_TOKEN=$OVERRIDE_GITHUB_TOKEN
EOF

    # Write post-create script idempotently
    cat > "$PATH_POST_CREATE_COMMAND" << 'EOF'
#!/usr/bin/env bash
/usr/local/bin/github-tokens-bashrc-d || echo "[ERROR] Failed to run github-tokens-bashrc-d"
if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
    sudo /usr/local/bin/github-tokens-github-pat || echo "[ERROR] Failed to run github-tokens-github-pat"
else
    /usr/local/bin/github-tokens-github-pat || echo "[ERROR] Failed to run github-tokens-github-pat"
fi
mkdir -p "$HOME/.bashrc.d" && cp /usr/local/bin/github-tokens-github-pat "$HOME/.bashrc.d/github-tokens-github-pat"
EOF
    chmod 755 "$PATH_POST_CREATE_COMMAND"

    echo "[OK] github-tokens feature installed successfully"
}

main
