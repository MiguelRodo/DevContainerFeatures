#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
etc=$(R RHOME)/etc
# shellcheck source=/dev/null
. /etc/os-release
bioc=${BIOCONDUCTOR:-auto}
if [[ $bioc == auto ]]; then
    bioc=$(Rscript --vanilla -e '
        v <- Sys.getenv("BIOCONDUCTOR_VERSION", Sys.getenv("BIOC_VERSION", "plain"))
        if (length(find.package("BiocVersion", quiet=TRUE)))
            v <- as.character(packageVersion("BiocVersion"))
        cat(sub("^([0-9]+[.][0-9]+)([.].*)?$", "\\1", v))')
fi
[[ $bioc == plain || $bioc =~ ^[0-9]+\.[0-9]+$ ]] || { echo "Invalid Bioconductor release" >&2; exit 1; }
# shellcheck disable=SC2016
platform=$(Rscript --vanilla -e 'cat(R.version$platform, paste(R.version$major, sub("[.].*", "", R.version$minor), sep="."), sep="-")')
abi="$ID-$VERSION_ID-$platform-$bioc"
[[ $abi =~ ^[a-zA-Z0-9._-]+$ ]]
install -d /usr/local/share/r-packages
printf '%s\n' "$abi" > /usr/local/share/r-packages/abi
install -m 644 profile.R /usr/local/share/r-packages/
install -m 755 connect.sh /usr/local/bin/r-packages-connect
user=${_REMOTE_USER:-root}
if [[ ! -e /r-packages ]]; then
    install -d -m 0700 -o "$user" /r-packages
fi
# Record inherited library choices before R expands its own user default.
envfile=$(realpath "$etc/Renviron")
if ! grep -q '^R_PACKAGES_INITIAL=' "$envfile"; then
    grep -q '^R_LIBS_USER=' "$envfile"
    # shellcheck disable=SC2016
    sed -i '/^R_LIBS_USER=/i R_PACKAGES_INITIAL=${R_LIBS_USER-${R_LIBS-__automatic__}}' "$envfile"
fi
line='source("/usr/local/share/r-packages/profile.R", local = TRUE)'
if ! grep -Fqx "$line" "$etc/Rprofile.site" 2>/dev/null; then
    printf '\n%s\n' "$line" >> "$etc/Rprofile.site"
fi
