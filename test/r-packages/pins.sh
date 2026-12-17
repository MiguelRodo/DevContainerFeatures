#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cat > "$work/curl" <<'CURL'
#!/usr/bin/env bash
printf 'tampered\n' > "${!#}"
CURL
chmod +x "$work/curl"
export PATH="$work:/usr/bin:/bin"
reject() {
    local expected=$1
    shift
    if env "$@" bash src/r-packages/install-renv3.sh > "$work/log" 2>&1; then
        echo "Unexpected success for $*" >&2
        exit 1
    fi
    grep -F "$expected" "$work/log"
}
digest=$(printf '%064d' 0)
reject FAILED
reject FAILED RENVVVVERSION=0.16.0
reject FAILED RENVVVVERSION=0.15.0
reject conflicts RENVVVSHA256="$digest"
reject trusted RENVVVVERSION=9.9.9
reject FAILED RENVVVVERSION=9.9.9 RENVVVSHA256="$digest"
reject 'Expected renvvvVersion' RENVVVVERSION=latest
