FROM ghcr.io/rocker-org/devcontainer/r-ver:4.4
COPY fixture.R /tmp/recovery-fixture.R
RUN Rscript --vanilla -e 'source("/tmp/recovery-fixture.R"); \
    path <- "/opt/recovery-fixture"; dir.create(path); cases <- conflict_fixture(path); \
    cases$build_empty <- cases$build_left; \
    cases$build_empty$Packages <- cases$build_empty$Packages["dcMissing"]; \
    for (id in c("build_empty", "build_right", "build_policy", "project_pak", "legacy_build")) { \
      target <- file.path("/usr/local/share/renv-cache/lockfiles", id); \
      dir.create(target, recursive = TRUE); renv::lockfile_write(cases[[id]], file.path(target, "renv.lock")) \
    }; \
    for (id in c("left", "right", "incompatible", "unavailable", "policy", "project_pak", "legacy")) \
      renv::lockfile_write(cases[[id]], file.path(path, paste0(id, ".lock")))'
