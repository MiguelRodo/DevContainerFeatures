FROM ghcr.io/rocker-org/devcontainer/r-ver:4.4
ARG LOCKFILE_CASE=bioconductor
COPY fixture.R /tmp/unification-auto.R
RUN Rscript --vanilla /tmp/unification-auto.R "$LOCKFILE_CASE" \
    && sha256sum /usr/local/share/renv-cache/lockfiles/auto-*/renv.lock > /opt/unification-auto/input.sha256
