case <- match.arg(commandArgs(TRUE)[1L], c("bioconductor", "python", "relative"))
repo <- "/opt/unification-auto/repo"
contrib <- file.path(repo, "src", "contrib")
dir.create(contrib, recursive = TRUE)
setwd(tempdir())

packages <- c("dcAutoFirst", "dcAutoSecond", "dcAutoExtra", "dcAutoOrphan")
if (case == "relative") packages <- c(packages, "dcAutoLocal")
for (package in packages) {
    dir.create(file.path(package, "R"), recursive = TRUE)
    writeLines(c(paste("Package:", package), "Version: 1.0.0", "Title: Auto Unification Fixture",
                 "Description: Synthetic provisioning fixture.", "Author: Fixture Author",
                 "Maintainer: Fixture Author <fixture@example.invalid>", "License: CC0"),
               file.path(package, "DESCRIPTION"))
    writeLines("export(fixture_value)", file.path(package, "NAMESPACE"))
    writeLines(sprintf('fixture_value <- function() "%s"', package), file.path(package, "R", "fixture.R"))
    status <- system2(file.path(R.home("bin"), "R"), c("CMD", "build", "--no-build-vignettes", package))
    archive <- paste0(package, "_1.0.0.tar.gz")
    stopifnot(status == 0L, file.rename(archive, file.path(contrib, archive)))
}
if (case == "bioconductor") {
    # Standard restore installs BiocManager into its disposable library.
    archive <- "BiocManager_1.30.27.tar.gz"
    dest <- file.path(contrib, archive)
    cran <- "https://cloud.r-project.org/src/contrib/"
    status <- tryCatch(utils::download.file(paste0(cran, archive), dest, mode = "wb"),
                       error = function(error) 1L)
    if (status != 0L) utils::download.file(paste0(cran, "Archive/BiocManager/", archive), dest, mode = "wb")
    checksum <- system2("sha256sum", dest, stdout = TRUE)
    stopifnot(length(checksum) == 1L,
              startsWith(checksum, "acbfdcf09602c8279085556ca54531c2ada0ac3c1775d54ce2c3b9a3dc03fbb5 "))
}
stopifnot(tools::write_PACKAGES(contrib, type = "source") == length(packages) + (case == "bioconductor"))
repositories <- c(CRAN = paste0("file://", repo))

lockfiles <- "/usr/local/share/renv-cache/lockfiles"
for (i in 1:2) {
    package <- packages[i]
    record <- list(Package = package, Version = "1.0.0", Source = "Repository", Repository = "CRAN")
    lock <- list(R = list(Version = as.character(getRversion()), Repositories = repositories),
                 Packages = setNames(list(record), package))
    target <- file.path(lockfiles, c("auto-first", "auto-second")[i])
    dir.create(target, recursive = TRUE)
    if (case == "bioconductor") lock$Bioconductor <- list(Version = c("3.19", "3.20")[i])
    if (case == "python" && i == 2L)
        lock$Python <- list(Version = "3.11.0", Type = "virtualenv", Name = "python")
    if (case == "relative" && i == 2L) {
        archive <- "dcAutoLocal_1.0.0.tar.gz"
        stopifnot(file.copy(file.path(contrib, archive), target))
        lock$Packages$dcAutoLocal <- list(Package = "dcAutoLocal", Version = "1.0.0", Source = "URL",
                                         RemoteType = "url", RemoteUrl = paste0("./", archive))
    }
    renv::lockfile_write(lock, file.path(target, "renv.lock"))
}

# Seed a cache entry outside both lockfiles and the explicit package request.
Sys.setenv(RENV_PATHS_CACHE = "/renv/cache")
library <- tempfile("seed-library-")
dir.create(library)
renv::install("dcAutoOrphan", library = library, repos = repositories, prompt = FALSE)
