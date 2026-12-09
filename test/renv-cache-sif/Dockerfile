FROM ghcr.io/rocker-org/devcontainer/r-ver:4.4

USER root
COPY renv.lock /usr/local/share/renv-cache/lockfiles/input/renv.lock
RUN cd /usr/local/share/renv-cache/lockfiles/input \
    && printf '%s\n' 'RENV_PATHS_CACHE=/opt/renv-test-redirect/cache' \
        'RENV_PATHS_ROOT=/opt/renv-test-redirect/state' \
        'RENV_PATHS_LIBRARY_ROOT=/opt/renv-test-redirect/library' \
        'RENV_PATHS_SANDBOX=/opt/renv-test-redirect/sandbox' > .Renviron \
    && printf '%s\n' 'stop("build provisioning sourced the input project profile")' > .Rprofile \
    && sha256sum "$PWD"/.Renviron "$PWD"/.Rprofile "$PWD"/renv.lock > /opt/renv-input.sha \
    && printf '\n%s\n' 'if (startsWith(Sys.getenv("RENV_PATHS_ROOT"), "/renv/local/build.")) stop("unscoped R site profile")' \
        >> "$(R RHOME)/etc/Rprofile.site"
USER rstudio
