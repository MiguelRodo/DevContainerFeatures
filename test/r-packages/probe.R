phase <- commandArgs(TRUE)[1]
if (phase == "plain") {
    stopifnot(startsWith(.libPaths()[1], "/r-packages/library/"))
    install.packages("ordinary", repos = NULL, type = "source")
}
if (phase %in% c("plain", "warm")) {
    stopifnot(rpPlain::value() == 42L, !requireNamespace("rpProject", quietly = TRUE))
    cat("Plain R:", find.package("rpPlain"), "\n")
} else {
    paths <- strsplit(Sys.getenv("RENV_PATHS_CACHE"), ":", fixed = TRUE)[[1]]
    stopifnot(length(paths) == 2L, startsWith(paths[1], "/r-packages/renv/cache/"),
              paths[2] == "/renv/cache")
    project <- normalizePath("project")
    repo <- paste0("file://", normalizePath("repo"))
    options(repos = c(CRAN = repo))
    if (phase == "restore") {
        tools::write_PACKAGES("repo/src/contrib", type = "source")
        renv::lockfile_write(list(
            R = list(Version = as.character(getRversion()), Repositories = list(CRAN = repo)),
            Packages = list(rpProject = list(Package = "rpProject", Version = "1.0",
                Source = "Repository", Repository = "CRAN", Requirements = "R"))
        ), "project/renv.lock")
    }
    renv::load(project)
    if (phase == "restore") renv::restore(project = project, prompt = FALSE)
    stopifnot(startsWith(.libPaths()[1], "/r-packages/renv/library/"),
              rpProject::value() == 42L, !requireNamespace("rpPlain", quietly = TRUE))
    cat("Project:", find.package("rpProject"), "\nCache:", paste(paths, collapse = ":"), "\n")
}
