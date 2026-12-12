FROM ghcr.io/rocker-org/devcontainer/r-ver:4.4
RUN Rscript --vanilla -e ' \
    dir <- "/usr/local/share/renv-cache/lockfiles/bootstrap"; \
    profile <- file.path(dir, "renv/profiles/legacy"); \
    dir.create(profile, recursive = TRUE); \
    record <- function(package, version) list(Package = package, Version = version, Source = "Repository", Repository = "CRAN"); \
    lock <- list(R = list(Version = "4.4.3", Repositories = list(CRAN = "https://cloud.r-project.org")), \
                 Packages = list(renv = record("renv", "1.3.1"), assertthat = record("assertthat", "0.2.1"))); \
    renv::lockfile_write(lock, file.path(dir, "renv.lock")); \
    for (pin in c("1.1.4", "1.1.5")) { \
        historical <- file.path(dir, "renv/profiles", pin); \
        dir.create(historical); \
        lock$Packages$renv <- record("renv", pin); \
        renv::lockfile_write(lock, file.path(historical, "renv.lock")); \
    }; \
    lock$Packages <- list(renv = record("renv", "1.0.3")); \
    legacy <- lock; \
    legacy$R$Repositories$posit <- "https://packagemanager.posit.co/cran/latest"; \
    legacy$Packages$renv$Repository <- "posit"; \
    renv::lockfile_write(legacy, file.path(profile, "renv.lock")); \
    private <- file.path(dir, "renv/profiles/private"); \
    dir.create(private); \
    private_lock <- lock; \
    private_lock$Packages$renv$Version <- "1.0.1"; \
    private_lock$R$Repositories <- list(private = "https://example.invalid/r-packages"); \
    private_lock$Packages$renv$Repository <- "private"; \
    renv::lockfile_write(private_lock, file.path(private, "renv.lock")); \
    private_cran <- file.path(dir, "renv/profiles/private-cran"); \
    dir.create(private_cran); \
    private_lock$Packages$renv$Version <- "1.0.2"; \
    private_lock$Packages$renv$Repository <- "CRAN"; \
    private_lock$R$Repositories <- list(CRAN = "https://example.invalid/r-packages"); \
    renv::lockfile_write(private_lock, file.path(private_cran, "renv.lock")); \
    bioc <- file.path(dirname(dir), "bioconductor"); \
    dir.create(bioc); \
    lock$Packages$renv <- record("renv", "1.3.1"); \
    lock$Bioconductor <- list(Version = "3.20"); \
    lock$R$Repositories$BioCsoft <- "https://bioconductor.org/packages/3.20/bioc"; \
    lock$Packages$BiocManager <- record("BiocManager", "1.30.25"); \
    lock$Packages$BiocVersion <- list(Package = "BiocVersion", Version = "3.20.0", \
        Source = "Bioconductor", Repository = "Bioconductor 3.20"); \
    renv::lockfile_write(lock, file.path(bioc, "renv.lock"))'
