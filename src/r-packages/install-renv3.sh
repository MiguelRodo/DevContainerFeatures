#!/usr/bin/env bash
set -euo pipefail
fail() { echo "renv3: $* (set installRenv3=false for storage only)" >&2; exit 1; }

version=${RENVVVVERSION:-0.17.0}
version=${version#v}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'Expected renvvvVersion X.Y.Z'
case "$(uname -sm)" in
    'Linux x86_64'|'Linux amd64') ;;
    *) fail 'The release bundle supports Linux amd64 only' ;;
esac
case $version in
    0.17.0) digest=e55d33a9b2a2ff5bfdc1d4d2090c668a5f967cb3d7cd336041d506efde886cf1 ;;
    0.16.0) digest=46155478900af5ade6db87e1ee42c41896f18adbb71aca6d452b5d09a6c522d1 ;;
    0.15.0) digest=ae66365970adfb4fcbd15ad514630c957cbf38acf483b1237e7956ea8636d170 ;;
    *) digest=${RENVVVSHA256:-} ;;
esac
[[ $digest =~ ^[[:xdigit:]]{64}$ ]] || fail 'Supply a trusted renvvvSha256 for this version'
[[ -z ${RENVVVSHA256:-} || ${RENVVVSHA256,,} == "${digest,,}" ]] || fail 'renvvvSha256 conflicts with the release pin'

prefix=/opt/renv3
launcher=/usr/local/share/r-packages/renv3.sh
for name in renv3 renvvv; do
    bin=/usr/local/bin/$name
    if command -v "$name" >/dev/null || [[ -e $bin || -L $bin ]]; then
        [[ $(command -v "$name") == "$bin" && $(readlink "$bin") == "$launcher" ]] ||
            fail "Refusing to replace existing $name"
    fi
done

umask 022
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export HOME=$work TMPDIR=$work R_PACKAGES_MODE=off
if [[ -e $prefix || -L $prefix ]]; then
    [[ ! -L $prefix && -f $prefix/bundle.sha256 && $(<"$prefix/bundle.sha256") == "${digest,,}" ]] ||
        fail "Expected a matching installation at $prefix"
    env -u RENV3_TOOL_LIBRARY "$prefix/bin/renv3" --project "$work" doctor
else
    url="https://github.com/MiguelRodo/renvvv/releases/download/v$version/renv3-linux-amd64.tar.gz"
    if command -v curl >/dev/null; then
        curl -fsSL --retry 3 "$url" -o "$work/bundle.tar.gz"
    else
        Rscript --vanilla -e '
            args <- commandArgs(TRUE)
            options(timeout = 300)
            stopifnot(utils::download.file(args[1L], args[2L], method = "libcurl", mode = "wb") == 0L)
        ' "$url" "$work/bundle.tar.gz"
    fi
    printf '%s  %s\n' "$digest" "$work/bundle.tar.gz" | sha256sum -c -
    tar -xzf "$work/bundle.tar.gz" -C "$work" --no-same-owner
    [[ $("$work/renv3" --version) == "renv3 $version" ]] || fail 'Incompatible release or system libraries'
    mkdir -p "$prefix"
    Rscript --vanilla "$work/install.R" --prefix "$prefix"
    printf '%s\n' "${digest,,}" > "$prefix/bundle.sha256"
fi

# Expose only missing packages to ordinary R, including Rscript --vanilla.
Rscript --vanilla -e '
    site <- c(.Library.site, file.path(R.home(), "site-library"))[1L]
    if (!dir.exists(site)) stopifnot(dir.create(site))
    for (pkg in c("renvvv", "renv", "cli", "jsonlite")) {
        if (length(find.package(pkg, quiet = TRUE))) next
        stopifnot(file.symlink(file.path("/opt/renv3/lib/renv3", pkg), file.path(site, pkg)))
    }'
Rscript --vanilla -e '
    loadNamespace("renvvv")
    stopifnot(as.character(packageVersion("renvvv")) == commandArgs(TRUE)[1L])' "$version"
install -m 755 renv3.sh "$launcher"
for name in renv3 renvvv; do
    [[ -L /usr/local/bin/$name ]] || ln -s "$launcher" "/usr/local/bin/$name"
    [[ $("$name" --version) == "renv3 $version" ]] || fail "Unexpected $name version"
done
