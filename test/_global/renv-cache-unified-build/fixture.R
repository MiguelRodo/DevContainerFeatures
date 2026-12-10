repo <- "/opt/unified-fixture/repo"
contrib <- file.path(repo, "src", "contrib")
dir.create(contrib, recursive = TRUE)
setwd(tempdir())

build_package <- function(package, version, destination = contrib) {
    dir.create(file.path(package, "R"), recursive = TRUE, showWarnings = FALSE)
    writeLines(c(paste("Package:", package), paste("Version:", version),
                 "Title: Unified Lockfile Fixture", "Description: Synthetic provisioning fixture.",
                 "Author: Fixture Author", "Maintainer: Fixture Author <fixture@example.invalid>",
                 "License: CC0"), file.path(package, "DESCRIPTION"))
    writeLines("export(fixture_version)", file.path(package, "NAMESPACE"))
    writeLines(sprintf('fixture_version <- function() "%s"', version),
               file.path(package, "R", "fixture.R"))
    status <- system2(file.path(R.home("bin"), "R"), c("CMD", "build", "--no-build-vignettes", package))
    archive <- paste0(package, "_", version, ".tar.gz")
    stopifnot(status == 0L, file.rename(archive, file.path(destination, archive)))
}

packages <- c("dcUnifiedFirst", "dcUnifiedLast", "dcUnifiedExtra")
for (package in packages) {
    archive <- file.path(contrib, "Archive", package)
    dir.create(archive, recursive = TRUE)
    build_package(package, "1.0.0", archive)
    build_package(package, "2.0.0")
}
build_package("dcUnifiedOrphan", "1.0.0")
stopifnot(tools::write_PACKAGES(contrib, type = "source") == 4L)
repositories <- c(CRAN = paste0("file://", repo))

lockfiles <- "/usr/local/share/renv-cache/lockfiles"
for (i in 1:2) {
    package <- packages[i]
    record <- list(Package = package, Version = "1.0.0", Source = "Repository",
                   Repository = "CRAN", Requirements = "R")
    lock <- list(R = list(Version = as.character(getRversion()), Repositories = repositories),
                 Packages = setNames(list(record), package))
    target <- file.path(lockfiles, c("unify-first", "unify-second")[i])
    dir.create(target, recursive = TRUE)
    renv::lockfile_write(lock, file.path(target, "renv.lock"))
}

# Establish an unrelated cache entry before the feature applies its purge policy.
Sys.setenv(RENV_PATHS_CACHE = "/renv/cache")
library <- tempfile("seed-library-")
dir.create(library)
renv::install("dcUnifiedOrphan", library = library, repos = repositories, prompt = FALSE)
stopifnot(length(Sys.glob(file.path(renv::paths$cache(), "dcUnifiedOrphan",
                                   "1.0.0", "*", "dcUnifiedOrphan", "DESCRIPTION"))) == 1L)
