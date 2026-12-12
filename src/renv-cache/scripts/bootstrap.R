source("/usr/local/share/renv-cache/pak.R")

mirror <- Sys.getenv("CRAN_MIRROR", "https://cloud.r-project.org")
repos <- c(CRAN = mirror)

install_tools <- function(dev) {
    libraries <- c(.Library.site, .Library)
    .libPaths(libraries)
    lib <- libraries[dir.exists(libraries) & file.access(libraries, 2L) == 0L][1L]
    if (is.na(lib)) stop("No writable R site or system library for image tools.")

    required <- c("cli", "jsonlite", "remotes", "gitcreds", "BiocManager")
    if (dev) required <- c(required, "callr")
    missing <- required[!vapply(required, function(pkg) length(find.package(pkg, quiet = TRUE)) > 0L,
                                logical(1))]
    if (length(missing)) utils::install.packages(missing, lib = lib, repos = repos)

    # CRAN's standard index filters versions that require a newer R. Reuse a
    # compatible stable site version when the mirror offers no usable upgrade.
    available <- utils::available.packages(repos = repos)
    current <- tryCatch(utils::packageVersion("renv"), error = function(e) NULL)
    stable <- !is.null(current) && grepl("^[0-9]+\\.[0-9]+\\.[0-9]+$", as.character(current))
    candidate <- if ("renv" %in% rownames(available)) available["renv", "Version"]
    if (!is.null(candidate) && (!stable || package_version(candidate) > current))
        utils::install.packages("renv", lib = lib, repos = repos, available = available)
    resolved <- tryCatch(utils::packageVersion("renv"), error = function(e) NULL)
    if (is.null(resolved) || !grepl("^[0-9]+\\.[0-9]+\\.[0-9]+$", as.character(resolved)))
        remotes::install_version("renv", version = "1.3.1", lib = lib, repos = repos,
                                 dependencies = FALSE, upgrade = FALSE)

    pin <- renv_cache_renvvv
    version <- tryCatch(utils::packageVersion("renvvv"), error = function(e) NULL)
    if (!identical(version, package_version(pin[["version"]])))
        utils::install.packages(pin[["url"]], lib = lib, repos = NULL, type = "source")

    if (!requireNamespace("pak", quietly = TRUE) || utils::packageVersion("pak") < "0.11.2") {
        repo <- sprintf("https://r-lib.github.io/p/pak/stable/%s/%s/%s",
                        .Platform$pkgType, R.Version()$os, R.Version()$arch)
        tryCatch(utils::install.packages("pak", lib = lib, repos = repo),
                 error = function(e) message("[WARN] Optional pak bootstrap failed: ", conditionMessage(e)))
    }
    packages <- c("renv", required, "renvvv", "pak")
    paths <- lapply(stats::setNames(packages, packages), function(pkg) {
        path <- find.package(pkg, quiet = TRUE)
        if (length(path)) normalizePath(path, mustWork = TRUE)
    })
    saveRDS(paths, file.path(renv_cache_share, "tools.rds"))

    if (dev) {
        dest <- file.path(renv_cache_share, "provisioning")
        engine <- renvvv::renvvv_provisioner(dest, ref = renv_cache_dev_ref)
        if (!isTRUE(engine$pak_cache)) stop("The pinned development renv lacks pak cache support.")
        saveRDS(engine, file.path(dest, "selected.rds"))
        # renvvv's store defaults to owner-only access. The image copy is
        # root-owned and must be traversable by the runtime user.
        Sys.chmod(list.dirs(dest), mode = "0755")
    }
}

verify_tools <- function() {
    paths <- renv_cache_tool_paths()
    for (package in names(paths)) {
        optional <- package == "pak"
        ns <- tryCatch({
            if (is.null(paths[[package]]) || !requireNamespace(package, quietly = TRUE))
                stop("namespace is unavailable in ordinary R")
            ns <- getNamespace(package)
            if (!identical(normalizePath(getNamespaceInfo(ns, "path")), paths[[package]]))
                stop("namespace is loaded from a different library")
            if (optional && package_version(getNamespaceVersion(ns)) < "0.11.2") stop("requires pak 0.11.2 or newer")
            ns
        }, error = function(e) {
            if (!optional) stop("Image tool ", package, ": ", conditionMessage(e), call. = FALSE)
            message("[WARN] Optional pak unavailable: ", conditionMessage(e),
                    ". renvvv will use native where pak is unsupported.")
            NULL
        })
        if (is.null(ns)) next
        message("[INFO] Image tool ", package, " ", getNamespaceVersion(ns), " at ", paths[[package]])
    }
    if (getNamespaceVersion("renvvv") != renv_cache_renvvv[["version"]])
        stop("The image did not load the pinned renvvv release.")
    lockfile <- tempfile()
    on.exit(unlink(lockfile))
    writeLines('{"Packages":{}}', lockfile)
    stopifnot(is.list(renv::lockfile_read(lockfile)),
              is.data.frame(renvvv::renvvv_cache_list(packages = character())))
    message("[INFO] Native is the default backend. Pak requests use renvvv's capability checks.")
}

fetch_cran_archive <- function(package, pin, path) {
    name <- paste0(package, "_", pin, ".tar.gz")
    root <- paste0(sub("/+$", "", mirror), "/src/contrib/")
    for (url in c(paste0(root, name), paste0(root, "Archive/", package, "/", name))) {
        status <- tryCatch(suppressWarnings(utils::download.file(url, path, mode = "wb", quiet = TRUE)),
                           error = function(e) 1L)
        if (identical(status, 0L)) {
            renv_cache_check_pin_archive(path, pin, package)
            return(invisible(NULL))
        }
        unlink(path)
    }
    stop("source archive was unavailable")
}

bake_renv_pins <- function(locks, dest) {
    for (lock in locks) {
        record <- lock$Packages$renv
        if (is.null(record)) next
        pin <- record$Version
        if (!renv_cache_cran_record(record, lock$R$Repositories)) {
            warning("Cannot bake non-CRAN renv pin ", paste(pin, collapse = ", "),
                    ". Provide its exact bootstrap archive through RENV_BOOTSTRAP_TARBALL.", call. = FALSE)
            next
        }
        name <- paste0("renv_", pin, ".tar.gz")
        file <- file.path(dest, name)
        if (file.exists(file)) next
        downloaded <- tempfile(".renv-", tmpdir = dest, fileext = ".tar.gz")
        valid <- tryCatch({
            fetch_cran_archive("renv", pin, downloaded)
            file.rename(downloaded, file)
        }, error = function(e) {
            warning("Cannot bake renv ", pin, ": ", conditionMessage(e),
                    ". Restore requires network access or an exact bootstrap archive.", call. = FALSE)
            FALSE
        })
        unlink(downloaded)
        if (valid) message("[INFO] Baked renv ", pin, " source archive at ", file)
    }
}

bake_bioc_bootstrap <- function(locks, dest) {
    if (!length(locks)) return(invisible(NULL))
    config <- file.path(dest, "bioconductor-config.yaml")
    staged_config <- tempfile(".bioconductor-", tmpdir = dest)
    tryCatch({
        if (utils::download.file("https://bioconductor.org/config.yaml", staged_config,
                                 mode = "wb", quiet = TRUE) != 0L)
            stop("download failed")
        text <- readLines(staged_config, warn = FALSE)
        if (!all(c("r_ver_for_bioc_ver", "release_version", "devel_version") %in%
                 sub(":.*", "", text)))
            stop("unexpected Bioconductor version map")
        if (file.rename(staged_config, config))
            message("[INFO] Baked the Bioconductor release metadata at ", config)
    }, error = function(e) {
        warning("Cannot bake Bioconductor release metadata: ", conditionMessage(e),
                ". Offline activation needs BIOCONDUCTOR_CONFIG_FILE.", call. = FALSE)
    }, finally = unlink(staged_config))

    pins <- unique(unlist(lapply(locks, function(lock) {
        record <- lock$Packages$BiocManager
        if (renv_cache_bioc_cran_record(record, lock$R$Repositories)) record$Version
    })))
    for (pin in pins) {
        lib <- renv_cache_bioc_manager_dir(pin)
        if (file.exists(file.path(lib, "BiocManager", "DESCRIPTION"))) next
        dir.create(dirname(lib), recursive = TRUE, showWarnings = FALSE)
        stage <- tempfile(".BiocManager-", tmpdir = dirname(lib))
        dir.create(stage, mode = "0700")
        tryCatch({
            archive <- file.path(stage, paste0("BiocManager_", pin, ".tar.gz"))
            fetch_cran_archive("BiocManager", pin, archive)
            install <- file.path(stage, "library")
            dir.create(install)
            utils::install.packages(archive, lib = install, repos = NULL, type = "source")
            stopifnot(utils::packageVersion("BiocManager", lib.loc = install) == pin)
            renv_cache_record_bioc_origin(file.path(install, "BiocManager"), mirror)
            if (file.rename(install, lib))
                message("[INFO] Baked pinned BiocManager ", pin, " at ", lib)
        }, error = function(e) {
            warning("Cannot bake BiocManager ", pin, ": ", conditionMessage(e),
                    ". An exact project installation or network access is required.", call. = FALSE)
        }, finally = unlink(stage, recursive = TRUE))
    }
}

bake_pins <- function(lockfiles) {
    dest <- file.path(renv_cache_share, "bootstrap")
    dir.create(dest, showWarnings = FALSE)
    locks <- lapply(lockfiles, function(path) {
        tryCatch(renv::lockfile_read(path), error = function(e) {
            warning("Unable to read bootstrap pins in ", path, ": ", conditionMessage(e), call. = FALSE)
            NULL
        })
    })
    bake_renv_pins(locks, dest)
    bake_bioc_bootstrap(Filter(renv_cache_bioc, locks), dest)
}

stage_renv_pin <- function(project, destination) {
    renv_cache_load_tool("renv")
    renv_cache_set_profile(project)
    lockfile <- renv::paths$lockfile(project = project)
    if (!file.exists(lockfile)) return(invisible(NULL))
    lock <- renv::lockfile_read(lockfile)
    record <- lock$Packages$renv
    if (!renv_cache_cran_record(record, lock$R$Repositories)) return(invisible(NULL))
    name <- paste0("renv_", record$Version, ".tar.gz")
    archive <- file.path(renv_cache_share, "bootstrap", name)
    if (!file.exists(archive)) return(invisible(NULL))
    installed <- file.path(renv::paths$library(project = project), "renv", "DESCRIPTION")
    if (file.exists(installed) && renv_cache_renv_pin_matches(as.list(read.dcf(installed)[1L, ]),
                                                              record, lock$R$Repositories, cran = TRUE))
        return(invisible(NULL))

    if (!dir.create(destination, mode = "0700") ||
        !file.copy(archive, file.path(destination, name))) {
        unlink(destination, recursive = TRUE)
        stop("Unable to stage the baked renv archive.", call. = FALSE)
    }
}

args <- commandArgs(TRUE)
if (args[[1L]] %in% c("install", "verify"))
    renv_cache_renvvv <- renv_cache_release(Sys.getenv("RENVVVVERSION", renv_cache_renvvv[["version"]]))
switch(args[[1L]],
       install = install_tools(identical(args[[2L]], "true")),
       verify = verify_tools(),
       pins = bake_pins(args[-1L]),
       stage = stage_renv_pin(args[[2L]], args[[3L]]),
       stop("Unknown image bootstrap action."))
