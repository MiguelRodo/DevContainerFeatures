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
if [[ ! -e /r-packages && ! -L /r-packages ]]; then
    if [[ $user =~ ^[0-9]+$ || $(id -u "$user") == 0 ]]; then
        install -d -m 0700 -o "$user" /r-packages
    else
        # Dev Containers can remap the remote user's UID and primary GID at creation.
        groupadd --system r-packages
        usermod -aG r-packages "$user"
        install -d -m 0770 -g r-packages /r-packages
    fi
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

case ${INSTALLRENV3:-true} in
    true) bash install-renv3.sh ;;
    false) ;;
    *) echo "Expected installRenv3 true or false" >&2; exit 1 ;;
esac

# Only build-time tools and downloaded locks live in this directory.
if [[ -n ${RELEASECATALOGUE:-} && -z ${REPOSITORIES:-} ]]; then
    echo 'releaseCatalogue requires repositories' >&2
    exit 1
fi
if [[ -n ${REPOSITORIES:-} || -d /renv/cache ]]; then
    umask 022
    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT
    mkdir "$work/home"
    export HOME="$work/home" TMPDIR="$work"
    export XDG_CACHE_HOME="$work/cache" R_USER_CACHE_DIR="$work/cache/R"
    export RENV_PATHS_ROOT="$work/state" RENV_PATHS_CACHE=/renv/cache
    if [[ -n ${REPOSITORIES:-} ]]; then
        mkdir "$work/library"
        export R_LIBS="$work/library" R_LIBS_USER="$work/library"
        Rscript --vanilla prewarm.R
    fi
    # Some renv versions create this hierarchy even for secondary caches.
    # Do it before the image becomes read-only, without loading renv at startup.
    Rscript --vanilla prepare-cache.R /usr/local/share/r-packages
fi
