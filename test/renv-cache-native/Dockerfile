FROM ghcr.io/rocker-org/devcontainer/r-ver:4.4@sha256:4e73f112147c9befd417b926e988a68f47128eb0827c582189e7eff1cc86d72f
COPY fixture.R /tmp/fixture.R
RUN sed -i 's|http://|https://|g' /etc/apt/sources.list.d/ubuntu.sources && \
    Rscript --vanilla -e 'source("/tmp/fixture.R"); path <- "/opt/native"; dir.create(path); \
    cases <- conflict_fixture(path); renv::lockfile_write(cases$failures, file.path(path, "expected.lock")); \
    update <- file.path(path, "update", "project"); dir.create(update, recursive = TRUE); \
    old <- cases$left; old$Packages <- old$Packages["dcDep"]; \
    renv::lockfile_write(old, file.path(update, "renv.lock"))'
COPY --chmod=755 curl.sh /usr/local/bin/curl
