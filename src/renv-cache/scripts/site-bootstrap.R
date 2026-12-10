local({
    tarball <- Sys.getenv("RENV_BOOTSTRAP_TARBALL", unset = NA_character_)
    staged <- Sys.getenv("RENV_CACHE_BOOTSTRAP_STAGE", unset = NA_character_)
    if (!identical(tarball, staged)) return(invisible(NULL))
    Sys.unsetenv(c("RENV_BOOTSTRAP_TARBALL", "RENV_CACHE_BOOTSTRAP_STAGE"))

    project <- Sys.getenv("RENV_PROJECT")
    if (!nzchar(project)) project <- getwd()
    project <- path.expand(project)
    metadata <- path.expand(Sys.getenv("RENV_PATHS_RENV", unset = "renv"))
    if (!startsWith(metadata, "/")) metadata <- file.path(project, metadata)
    if (!nzchar(Sys.getenv("RENV_PATHS_LOCKFILE")) && !nzchar(Sys.getenv("RENV_PROFILE")) &&
        !any(file.exists(file.path(project, "renv.lock"), file.path(dirname(metadata), "renv.lock"),
                         file.path(metadata, "profile")))) return(invisible(NULL))

    # Reading the lock in another process keeps image tool namespaces out of
    # the user's session. Stock renv may remove the archive it installs from.
    destination <- tempfile("renv-cache-bootstrap-")
    args <- c("--vanilla", "/usr/local/share/renv-cache/bootstrap.R", "stage",
              shQuote(project), shQuote(destination))
    status <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"), args,
                                       stdout = FALSE, stderr = FALSE))
    if (identical(status, 0L) && dir.exists(destination))
        Sys.setenv(RENV_BOOTSTRAP_TARBALL = destination, RENV_CACHE_BOOTSTRAP_STAGE = destination)
})
