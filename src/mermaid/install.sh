#!/usr/bin/env bash
set -e

USERNAME="${USERNAME:-"mermaiduser"}"

# 🛡️ Sentinel: Prevent option injection and command injection in user-supplied commands
if ! echo "$USERNAME" | grep -Eq '^[a-zA-Z0-9_][a-zA-Z0-9_-]*$'; then
    echo "Error: Invalid USERNAME. Must consist of alphanumeric characters, dashes, and underscores, and cannot start with a dash."
    exit 1
fi

CONFIG_DIR="${PUPPETEERCONFIGDIR:-"/usr/local/share/mermaid-config"}"
# Validate CONFIG_DIR to prevent path traversal or injection
if [[ "$CONFIG_DIR" != /* ]] || [[ "$CONFIG_DIR" =~ (^|/)\.\.($|/) ]] || [[ "$CONFIG_DIR" =~ [[:space:]\;\|\&\>\<\$\(\)\`] ]] || [[ "$CONFIG_DIR" == "/" ]]; then
    echo "Error: Invalid PUPPETEERCONFIGDIR '$CONFIG_DIR'. Must be a safe non-root absolute path." >&2
    exit 1
fi
PUPPETEER_CONFIG="$CONFIG_DIR/puppeteer-config.json"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WRAPPER_SCRIPT="$SCRIPT_DIR/cmd/mmdc"
INSTALL_DIR="/usr/local/bin"
INSTALL_PATH="$INSTALL_DIR/mermaid-mmdc"
NODE_VERSION="${NODEVERSION:-"lts"}"

# 🛡️ Sentinel: Prevent command injection in NODE_VERSION
if ! echo "$NODE_VERSION" | grep -Eq '^[a-zA-Z0-9._-]+$'; then
    echo "Error: Invalid NODE_VERSION."
    exit 1
fi

# Detect OS
if [ -f /etc/os-release ]; then
    . /etc/os-release
    OS_ID="$ID"
else
    OS_ID="unknown"
fi

echo "[INFO] Detected OS: $OS_ID"

check_root() {
    if [ "$EUID" -ne 0 ]; then
        echo "Error: install.sh must be run as root."
        exit 1
    fi
}

pkg_install() {
    case "$OS_ID" in
        ubuntu|debian)
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -y
            apt-get install -y --no-install-recommends "$@"
            ;;
        fedora)
            dnf install -y "$@"
            ;;
        centos|rhel|rocky|almalinux)
            yum install -y "$@"
            ;;
        alpine)
            apk add --no-cache "$@"
            ;;
        opensuse*|sles)
            zypper install -y "$@"
            ;;
        *)
            echo "[ERROR] Unsupported OS for package installation: $OS_ID"
            exit 1
            ;;
    esac
}

pkg_cleanup() {
    case "$OS_ID" in
        ubuntu|debian)
            apt-get clean
            rm -rf /var/lib/apt/lists/*
            ;;
        fedora)
            dnf clean all
            ;;
        centos|rhel|rocky|almalinux)
            yum clean all
            ;;
        opensuse*|sles)
            zypper clean
            ;;
    esac
}

create_non_root_user() {
    if ! id "$USERNAME" &>/dev/null; then
        echo "[INFO] Creating non-root user: $USERNAME"
        if command -v useradd >/dev/null 2>&1; then
            useradd --system --shell /sbin/nologin "$USERNAME"
        else
            # Alpine Linux uses adduser
            adduser -D -s /sbin/nologin "$USERNAME"
        fi
        mkdir -p "/home/$USERNAME"
        chown "$USERNAME":"$USERNAME" "/home/$USERNAME"
    else
        echo "[INFO] User '$USERNAME' already exists."
    fi
}

install_dependencies() {
    echo "[INFO] Installing system dependencies..."

    local deps=()
    case "$OS_ID" in
        ubuntu|debian)
            deps=(curl gnupg ca-certificates build-essential libssl-dev \
                libx11-xcb1 libxcomposite1 libxcursor1 libxdamage1 libxext6 libxfixes3 \
                libxi6 libxrandr2 libxrender1 libxss1 libxtst6 libnss3 libgbm1 \
                fonts-liberation libappindicator3-1 libatk-bridge2.0-0 libgtk-3-0 sudo)
            ;;
        fedora)
            deps=(curl ca-certificates chromium gcc gcc-c++ make openssl-devel \
                libX11-xcb libXcomposite libXcursor libXdamage libXext libXfixes \
                libXi libXrandr libXrender libXScrnSaver libXtst nss mesa-libgbm \
                liberation-fonts at-spi2-atk gtk3 alsa-lib sudo util-linux)
            ;;
        centos|rhel|rocky|almalinux)
            yum install -y epel-release || true
            deps=(curl ca-certificates gcc gcc-c++ make openssl-devel \
                libX11-xcb libXcomposite libXcursor libXdamage libXext libXfixes \
                libXi libXrandr libXrender libXScrnSaver libXtst nss mesa-libgbm \
                liberation-fonts at-spi2-atk gtk3 alsa-lib sudo util-linux)
            ;;
        alpine)
            deps=(bash curl ca-certificates nodejs npm \
                chromium nss freetype harfbuzz \
                ttf-freefont font-noto-emoji sudo)
            ;;
        opensuse*|sles)
            deps=(curl ca-certificates gcc gcc-c++ make libopenssl-devel \
                libX11-xcb1 libXcomposite1 libXcursor1 libXdamage1 libXext6 libXfixes3 \
                libXi6 libXrandr2 libXrender1 libXss1 libXtst6 mozilla-nss libgbm1 \
                liberation-fonts at-spi2-atk gtk3 alsa sudo util-linux)
            ;;
        *)
            echo "[ERROR] Unsupported OS: $OS_ID"
            echo "Supported: ubuntu, debian, fedora, centos, rhel, rocky, almalinux, alpine, opensuse, sles"
            exit 1
            ;;
    esac

    pkg_install "${deps[@]}"

    if [ "$OS_ID" = "ubuntu" ] || [ "$OS_ID" = "debian" ]; then
        # Handle libasound2 variants for different Ubuntu versions
        if apt-cache show libasound2t64 &>/dev/null; then
            pkg_install libasound2t64
        else
            pkg_install libasound2
        fi
    fi
}

install_nodejs() {
    if command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1; then
        echo "[INFO] Node.js is already installed: $(node -v)"
        echo "[INFO] npm is already installed: $(npm -v)"
        return
    fi

    # Node exists but npm is missing: install npm only
    if command -v node >/dev/null 2>&1 && ! command -v npm >/dev/null 2>&1; then
        echo "[WARN] Node.js is installed ($(node -v)) but npm is missing; installing npm..."
        pkg_install npm
        return
    fi

    echo "[INFO] Installing Node.js ${NODE_VERSION}..."

    local RESOLVED_NODE_VERSION="${NODE_VERSION}"
    if [ "${NODE_VERSION}" = "lts" ]; then
        echo "[INFO] Resolving Node.js LTS version from NodeSource..."
        RESOLVED_NODE_VERSION=$(curl -fsSL --retry 3 --retry-delay 2 https://deb.nodesource.com/setup_lts.x | grep '^NODE_VERSION=' | cut -d'"' -f2 | cut -d'.' -f1 || true)
        if [ -z "$RESOLVED_NODE_VERSION" ]; then
            echo "[WARN] Failed to resolve Node.js LTS version. Falling back to 22."
            RESOLVED_NODE_VERSION="22"
        fi
        echo "[INFO] Resolved LTS version to ${RESOLVED_NODE_VERSION}.x"
    fi

    case "$OS_ID" in
        ubuntu|debian)
            mkdir -p /usr/share/keyrings
            curl -fsSL --retry 3 --retry-delay 2 https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | gpg --dearmor --batch --yes -o /usr/share/keyrings/nodesource.gpg
            
            cat <<EOF > /etc/apt/sources.list.d/nodesource.sources
Types: deb
URIs: https://deb.nodesource.com/node_${RESOLVED_NODE_VERSION}.x
Suites: nodistro
Components: main
Signed-By: /usr/share/keyrings/nodesource.gpg
EOF

            # 🛠️ ADD THIS: Force apt to prefer NodeSource packages
            cat <<EOF > /etc/apt/preferences.d/nodesource
Package: nodejs
Pin: origin deb.nodesource.com
Pin-Priority: 1001
EOF

            apt-get update -y
            # NodeSource nodejs bundles npm; installing Ubuntu's npm package conflicts
            pkg_install nodejs
            ;;
        fedora)
            dnf module reset -y nodejs || true
            dnf module enable -y "nodejs:${RESOLVED_NODE_VERSION}" || dnf install -y nodejs
            pkg_install nodejs npm
            ;;
        centos|rhel|rocky|almalinux)
            cat <<EOF > /etc/yum.repos.d/nodesource.repo
[nodesource-nodejs]
name=Node.js Packages for Linux RPM based distros - \$basearch
baseurl=https://rpm.nodesource.com/pub_${RESOLVED_NODE_VERSION}.x/nodistro/nodejs/\$basearch
priority=9
enabled=1
gpgcheck=1
gpgkey=https://rpm.nodesource.com/gpgkey/ns-operations-public.key
module_hotfixes=1
EOF
            pkg_install nodejs npm
            ;;
        alpine)
            # Node.js already installed in install_dependencies for Alpine
            echo "[INFO] Node.js should already be installed via apk."
            ;;
        opensuse*|sles)
            pkg_install nodejs npm
            ;;
        *)
            echo "[ERROR] Cannot install Node.js on unsupported OS: $OS_ID"
            exit 1
            ;;
    esac

    # Safety fallback if Node was installed but NPM was missing
    if command -v node >/dev/null 2>&1 && ! command -v npm >/dev/null 2>&1; then
        echo "[WARN] nodejs was installed but npm is missing. Installing npm explicitly..."
        pkg_install npm
    fi
}

setup_mermaid() {
    echo "[INFO] Installing Mermaid CLI..."

    command -v npm >/dev/null 2>&1 || { echo "[ERROR] npm not found; cannot install Mermaid CLI"; exit 1; }

    # Use the packaged browser on Alpine and Fedora.
    if [ "$OS_ID" = "alpine" ] || [ "$OS_ID" = "fedora" ]; then
        export PUPPETEER_SKIP_DOWNLOAD=true
        export PUPPETEER_EXECUTABLE_PATH=/usr/bin/chromium-browser
    fi

    npm install -g @mermaid-js/mermaid-cli

    # Symlink if needed
    if ! command -v mmdc &>/dev/null; then
        local npm_prefix
        npm_prefix="$(npm config get prefix)"
        if [ -f "$npm_prefix/bin/mmdc" ]; then
            ln -sf "$npm_prefix/bin/mmdc" /usr/local/bin/mmdc
        fi
    fi

    # Install Chrome for Puppeteer where no system browser is configured.
    if [ "$OS_ID" != "alpine" ] && [ "$OS_ID" != "fedora" ]; then
        local puppeteer_cli
        # Use the Puppeteer that mmdc resolves, not the latest one from npx.
        puppeteer_cli="$(node -p '
            const { dirname, resolve } = require("node:path");
            const manifest = require("node:module").createRequire(process.argv[1]).resolve("puppeteer/package.json");
            const { bin } = require(manifest);
            resolve(dirname(manifest), typeof bin === "string" ? bin : bin.puppeteer);
        ' "$(readlink -f "$(command -v mmdc)")")"
        echo "[INFO] Installing Chrome Headless Shell for $USERNAME..."
        su -s /bin/bash - "$USERNAME" -c 'exec "$1" "$2" browsers install chrome-headless-shell' \
            -- puppeteer "$(command -v node)" "$puppeteer_cli"
    fi
}

configure_puppeteer() {
    mkdir -p "$CONFIG_DIR"
    if [ "$OS_ID" = "alpine" ] || [ "$OS_ID" = "fedora" ]; then
        cat > "$PUPPETEER_CONFIG" <<EOF
{
  "args": ["--no-sandbox", "--disable-setuid-sandbox"],
  "executablePath": "/usr/bin/chromium-browser"
}
EOF
    else
        cat > "$PUPPETEER_CONFIG" <<EOF
{
  "args": ["--no-sandbox", "--disable-setuid-sandbox"]
}
EOF
    fi
    chown "$USERNAME":"$USERNAME" "$PUPPETEER_CONFIG"
    chmod 644 "$PUPPETEER_CONFIG"
}

install_wrapper() {
    if [ -f "$WRAPPER_SCRIPT" ]; then
        cp "$WRAPPER_SCRIPT" "$INSTALL_PATH"
        chmod 755 "$INSTALL_PATH"
    else
        echo "[ERROR] Wrapper script not found at $WRAPPER_SCRIPT"
        exit 1
    fi
}

cleanup() {
    pkg_cleanup
}

main() {
    check_root
    create_non_root_user
    install_dependencies
    install_nodejs
    setup_mermaid
    configure_puppeteer
    install_wrapper
    cleanup
    echo "[INFO] Mermaid setup complete."
}

main