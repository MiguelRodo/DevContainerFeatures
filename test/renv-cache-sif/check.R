args <- commandArgs(TRUE)
command <- args[1L]
versions <- c(renv = "1.0.3", digest = "0.6.37", R.utils = "2.13.0",
              R.oo = "1.27.1", R.methodsS3 = "1.8.2")
record <- function(package, version, requires = "R") {
    list(Package = package, Version = version, Source = "Repository",
         Repository = "CRAN", Requirements = requires)
}
if (command == "create") {
    packages <- Map(function(pkg, version) {
        requirements <- switch(pkg, R.utils = c("R.oo", "R.methodsS3"), R.oo = "R.methodsS3", "R")
        record(pkg, version, requirements)
    }, names(versions), versions)
    names(packages) <- names(versions)
    renv::lockfile_write(list(
        R = list(Version = as.character(getRversion()), Repositories = c(CRAN = "https://cloud.r-project.org")),
        Packages = packages
    ), "renv.lock")
    # Use the locked release's stock activation script without preinstalling it.
    archive <- file.path("/usr/local/share/renv-cache/bootstrap", paste0("renv_", versions[["renv"]], ".tar.gz"))
    member <- "renv/inst/resources/activate.R"
    utils::untar(archive, files = member, exdir = tempdir())
    activate <- readLines(file.path(tempdir(), member))
    activate <- sub("..version..", deparse(versions[["renv"]]), activate, fixed = TRUE)
    dir.create("renv")
    writeLines(sub("..sha..", "NULL", activate, fixed = TRUE), "renv/activate.R")
    writeLines('source("renv/activate.R")', ".Rprofile")
} else if (command == "add-miss") {
    lock <- renv::lockfile_read("renv.lock")
    lock$Packages$assertthat <- record("assertthat", "0.2.1")
    if (length(args) > 1L && nzchar(args[2L])) {
        lock$R$Repositories <- c(lock$R$Repositories, Fixture = args[2L])
        lock$Packages$assertthat$Repository <- "Fixture"
        # Resolve the miss against only this repository. The fresh offline
        # restore still verifies the complete lockfile and both cache origins.
        miss <- lock
        miss$R$Repositories <- c(Fixture = args[2L])
        miss$Packages <- lock$Packages["assertthat"]
        renv::lockfile_write(miss, "sif-online-miss.lock")
    }
    renv::lockfile_write(lock, "renv.lock")
} else if (command == "startup") {
    cache <- renv::paths$cache()
    stopifnot(as.character(getNamespaceVersion("renv")) == versions[["renv"]],
              length(cache) == 2L,
              all(startsWith(cache, paste0(c(args[2L], "/renv/cache"), "/"))),
              renv::paths$root() == file.path(args[3L], "state"),
              startsWith(.libPaths()[1L], paste0(args[3L], "/library/")),
              Sys.getenv("RENV_SIF_HOME") == args[4L],
              Sys.getenv("RENV_SIF_PROJECT") == args[5L])
    cat("Startup cache:", paste(cache, collapse = ":"),
        "home:", args[4L], "project:", args[5L], "\n")
} else {
    stopifnot(as.character(getNamespaceVersion("renv")) == versions[["renv"]],
              startsWith(.libPaths()[1L], args[2L]),
              !any(file.exists(file.path(.libPaths()[1L], c("cli", "gitcreds", "BiocManager", "pak", "renvvv")))),
              nchar(digest::digest("SIF fixture")) == 32L, "digest" %in% names(getLoadedDLLs()),
              R.utils::isAbsolutePath("/tmp"))
    for (pkg in setdiff(names(versions), "renv")) {
        path <- file.path(.libPaths()[1L], pkg)
        stopifnot(as.character(packageVersion(pkg)) == versions[[pkg]],
                  nzchar(Sys.readlink(path)), startsWith(normalizePath(path), "/renv/cache/"))
    }
    if (command == "miss") {
        path <- file.path(.libPaths()[1L], "assertthat")
        stopifnot(as.character(packageVersion("assertthat")) == "0.2.1",
                  assertthat::is.string("SIF fixture"),
                  nzchar(Sys.readlink(path)), startsWith(normalizePath(path), args[3L]))
    }
    cat(R.version.string, "- active renv:", as.character(getNamespaceVersion("renv")), "\n")
}
