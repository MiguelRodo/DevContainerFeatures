FROM ghcr.io/rocker-org/devcontainer/r-ver:4.4
COPY fixture.R /tmp/unified-fixture.R
RUN Rscript --vanilla /tmp/unified-fixture.R \
    && sha256sum /usr/local/share/renv-cache/lockfiles/unify-*/renv.lock > /opt/unified-fixture/input.sha256
