# The released renvvv provisioner baked into the image. `minimum` is the oldest
# project copy the feature can reuse.
renv_cache_release <- function(version) {
    minimum <- "0.9.0"
    if (!grepl("^[0-9]+[.][0-9]+[.][0-9]+$", version) || package_version(version) < minimum)
        stop("renvvvVersion requires a released X.Y.Z version >= ", minimum, call. = FALSE)
    c(version = version, minimum = minimum,
      url = paste0("https://github.com/MiguelRodo/renvvv/releases/download/v", version,
                   "/renvvv_", version, ".tar.gz"))
}
renv_cache_renvvv <- renv_cache_release("0.10.2")
renv_cache_share <- "/usr/local/share/renv-cache"
renv_cache_dev_ref <- "f7cc5022e8d17558d9f4fa4840365e8339a11964"

renv_cache_tool_paths <- function() {
    file <- file.path(renv_cache_share, "tools.rds")
    if (!file.exists(file))
        stop("Provisioning tools are missing; rebuild the image with the renv-cache feature.", call. = FALSE)
    readRDS(file)
}

# Expose only the namespace requested by the feature, without adding the site
# library to an activated project's package search path.
renv_cache_load_tool <- function(package, paths = renv_cache_tool_paths(), optional = FALSE) {
    if (isNamespaceLoaded(package)) return(getNamespace(package))
    path <- paths[[package]]
    if (is.null(path) || !file.exists(file.path(path, "DESCRIPTION"))) {
        if (optional) return(invisible(NULL))
        stop("Image tool ", package, " is unavailable; rebuild the image with the renv-cache feature.", call. = FALSE)
    }
    tryCatch(loadNamespace(package, lib.loc = dirname(path)), error = function(e) {
        if (!optional) stop(e)
        message("[WARN] Optional image tool ", package, " is unavailable: ", conditionMessage(e))
        NULL
    })
}

renv_cache_require_renvvv <- function(use_pak = FALSE) {
    paths <- renv_cache_tool_paths()
    for (package in c("renv", "cli", "gitcreds"))
        renv_cache_load_tool(package, paths)
    if (use_pak) {
        renv_cache_pak_dir()
        renv_cache_load_tool("pak", paths, optional = TRUE)
    }

    # Preserve a compatible tool explicitly installed by an existing project.
    # An older project copy remains installed and the feature uses its image copy.
    minimum <- renv_cache_renvvv[["minimum"]]
    existing <- find.package("renvvv", quiet = TRUE)
    if (length(existing) && utils::packageVersion("renvvv") >= minimum)
        loadNamespace("renvvv")
    else
        renv_cache_load_tool("renvvv", paths)
    version <- getNamespaceVersion("renvvv")
    if (package_version(version) < minimum)
        stop("Loaded renvvv ", version, " is older than ", minimum,
             "; unload it in project startup before running the feature.", call. = FALSE)
    invisible(version)
}

renv_cache_check_pin_archive <- function(archive, version, package = "renv") {
    scratch <- tempfile()
    stopifnot(dir.create(scratch))
    on.exit(unlink(scratch, recursive = TRUE))
    member <- file.path(package, "DESCRIPTION")
    utils::untar(archive, files = member, exdir = scratch)
    desc <- read.dcf(file.path(scratch, member), c("Package", "Version"))
    if (!identical(unname(desc[1L, ]), c(package, version)))
        stop("Bootstrap archive ", archive, " does not contain ", package, " ", version, ".", call. = FALSE)
}

renv_cache_repository_url <- function(repository, repositories) {
    if (length(repository) == 1L && repository %in% names(repositories))
        repositories[[repository]]
    else
        repository
}

renv_cache_cran_repository <- function(repository, repositories) {
    if (identical(repository, "CRAN") && !"CRAN" %in% names(repositories)) return(TRUE)
    url <- renv_cache_repository_url(repository, repositories)
    if (!is.character(url) || length(url) != 1L || is.na(url)) return(FALSE)
    if (grepl(paste0("^https?://((cloud|cran)\\.r-project\\.org(/|$)|",
        "cran\\.rstudio\\.com(/|$)|(p3m\\.dev|(public\\.)?packagemanager\\.(posit\\.co|rstudio\\.com))/cran(/|$))"), url))
        return(TRUE)

    normalize <- function(x) sub("^https?://", "", sub("/+$", "", x))
    normalize(url) %in% normalize(utils::getCRANmirrors(local.only = TRUE)$URL)
}

# Recognize a CRAN record even when its public mirror has a different name.
# A private repository or Git commit cannot be substituted by version alone.
renv_cache_cran_record <- function(record, repositories) {
    pin <- record$Version
    if (!is.character(pin) || length(pin) != 1L || is.na(pin) || !grepl("^[0-9]+(\\.[0-9]+)+$", pin) ||
        !(is.null(record$Source) || identical(record$Source, "Repository")) ||
        !(is.null(record$RemoteType) || identical(record$RemoteType, "standard") || identical(record$RemoteType, "cran")) ||
        !(is.null(record$RemoteSha) || identical(record$RemoteSha, pin)) ||
        !is.null(record$RemoteUrl)) return(FALSE)

    repository <- record$Repository
    if (is.null(repository)) repository <- "CRAN"
    renv_cache_cran_repository(repository, repositories) &&
        (is.null(record$RemoteRepos) || renv_cache_cran_repository(record$RemoteRepos, repositories))
}

renv_cache_renv_pin_matches <- function(installed, record, repositories, cran) {
    if (!identical(installed$Version, record$Version)) return(FALSE)
    if (cran) return(renv_cache_cran_record(installed, NULL))
    if (!is.null(record$RemoteSha) && !identical(record$RemoteSha, record$Version))
        return(identical(installed$RemoteSha, record$RemoteSha))
    if ((!is.null(record$Source) && !identical(record$Source, "Repository")) ||
        !is.null(record$RemoteUrl)) return(FALSE)
    repository <- renv_cache_repository_url(record$Repository, repositories)
    if (!is.null(record$RemoteRepos) &&
        (is.null(repository) || identical(repository, record$Repository) && !grepl("://", repository)))
        repository <- record$RemoteRepos
    origin <- installed$RemoteRepos
    if (is.null(origin)) origin <- installed$Repository
    length(repository) == 1L && identical(sub("/+$", "", origin), sub("/+$", "", repository))
}

renv_cache_sync_pin <- function(lib, target, lock) {
    paths <- renv_cache_tool_paths()
    renv_cache_load_tool("renv", paths)
    record <- lock$Packages$renv
    record$Version <- target
    repositories <- lock$R$Repositories
    cran <- renv_cache_cran_record(record, repositories)
    path <- file.path(lib, "renv")
    if (file.exists(file.path(path, "DESCRIPTION")) && renv_cache_renv_pin_matches(
        as.list(read.dcf(file.path(path, "DESCRIPTION"))[1L, ]), record, repositories, cran)) {
        message("[OK] Project renv ", target, " already matches target.")
        return(invisible(NULL))
    }
    if (!cran)
        stop("Project renv ", target, " has a non-CRAN pin. Install the exact pin into ", lib,
             " with the project's activation script before restoring.", call. = FALSE)

    bootstrap <- Sys.getenv("RENV_BOOTSTRAP_TARBALL", unset = NA_character_)
    baked <- file.path(renv_cache_share, "bootstrap")
    if (is.na(bootstrap)) bootstrap <- baked
    archive <- if (dir.exists(bootstrap)) file.path(bootstrap, paste0("renv_", target, ".tar.gz")) else bootstrap
    has_archive <- nzchar(archive) && file.exists(archive)
    if (has_archive) renv_cache_check_pin_archive(archive, target)
    dir.create(lib, recursive = TRUE, showWarnings = FALSE)
    if (has_archive) {
        message("[INFO] Installing pinned renv ", target, " from ", archive, ".")
        utils::install.packages(archive, lib = lib, repos = NULL, type = "source")
    } else if (identical(bootstrap, baked) && !file.exists(path) && is.na(Sys.readlink(path)) &&
               renv_cache_renv_pin_matches(as.list(read.dcf(file.path(paths[["renv"]], "DESCRIPTION"))[1L, ]),
                                          record, repositories, cran)) {
        stage <- tempfile(".renv-pin-", tmpdir = lib)
        if (!dir.create(stage)) stop("Cannot stage pinned renv in ", lib, ".", call. = FALSE)
        on.exit(unlink(stage, recursive = TRUE), add = TRUE)
        if (!isTRUE(file.copy(paths[["renv"]], stage, recursive = TRUE)))
            stop("Cannot copy the image renv into ", lib, ".", call. = FALSE)
        # Publish the copy atomically so the project pin survives an image rebuild.
        if (!suppressWarnings(file.rename(file.path(stage, "renv"), path)) &&
            !file.exists(file.path(path, "DESCRIPTION")))
            stop("Cannot publish pinned renv in ", lib, ".", call. = FALSE)
        message("[INFO] Seeded pinned renv ", target, " from the image into ", lib, ".")
    } else {
        renv_cache_load_tool("remotes", paths)
        message("[INFO] No baked archive for renv ", target, "; attempting the exact CRAN version.")
        remotes::install_version("renv", version = target, lib = lib, dependencies = FALSE,
                                 upgrade = FALSE, repos = "https://cloud.r-project.org")
    }
    if (utils::packageVersion("renv", lib.loc = lib) != target)
        stop("Failed to install pinned renv ", target, " into ", lib, ".", call. = FALSE)
}

renv_cache_bioc <- function(lock) {
    version <- lock$Bioconductor$Version
    is.character(version) && length(version) == 1L && !is.na(version) && nzchar(version)
}

# Historical locks sometimes retain a Posit label on BiocManager while
# declaring only its public CRAN mirror. Never override a named repository.
renv_cache_bioc_cran_record <- function(record, repositories) {
    label <- record$Repository
    if (isTRUE(label %in% c("RSPM", "PPM")) && !label %in% names(repositories) &&
        "CRAN" %in% names(repositories))
        record$Repository <- "CRAN"
    renv_cache_cran_record(record, repositories)
}

# Source installs from a tarball retain only "Repository: CRAN". Record the
# public mirror we actually used so a staged restore can verify provenance.
# Only call this on the fresh installation, never a cache or existing copy.
renv_cache_record_bioc_origin <- function(path, mirror) {
    if (!grepl("^https://[a-zA-Z0-9.-]+(/[a-zA-Z0-9._/-]*)?$", mirror) ||
        !renv_cache_cran_repository(mirror, NULL) || nzchar(Sys.readlink(path))) return(invisible(NULL))
    file <- file.path(path, "DESCRIPTION")
    meta <- file.path(path, "Meta", "package.rds")
    desc <- read.dcf(file)[1L, ]
    if (!identical(unname(desc["Repository"]), "CRAN") || !is.na(desc["RemoteRepos"]))
        return(invisible(NULL))
    package <- readRDS(meta)
    package$DESCRIPTION["RemoteRepos"] <- mirror
    saveRDS(package, meta)
    cat("RemoteRepos: ", mirror, "\n", sep = "", file = file, append = TRUE)
}

renv_cache_bioc_manager_dir <- function(pin) {
    file.path(renv_cache_share, "bootstrap", "BiocManager", pin)
}

# Stock renv checks its active library even when the namespace is loaded.
# Seed just that package before activation. Existing target packages still
# belong to renv's normal restore or update flow.
renv_cache_seed_bioc <- function(lock, lib) {
    if (!renv_cache_bioc(lock)) return(invisible(NULL))
    path <- file.path(lib, "BiocManager")
    if (file.exists(file.path(path, "DESCRIPTION"))) return(invisible(NULL))
    if (file.exists(path) || !is.na(Sys.readlink(path)))
        stop("Existing BiocManager path is incomplete: ", path, ". Repair the project package first.", call. = FALSE)
    paths <- renv_cache_tool_paths()
    record <- lock$Packages$BiocManager
    if (!is.null(record) && !renv_cache_bioc_cran_record(record, lock$R$Repositories))
        stop("Install the project's exact non-CRAN BiocManager pin into ", lib,
             " before activating the Bioconductor project.", call. = FALSE)
    pin <- record$Version
    source <- if (is.null(pin)) paths[["BiocManager"]] else
        file.path(renv_cache_bioc_manager_dir(pin), "BiocManager")
    dir.create(lib, recursive = TRUE, showWarnings = FALSE)
    if (!is.null(source) && file.exists(file.path(source, "DESCRIPTION"))) {
        version <- utils::packageVersion("BiocManager", lib.loc = dirname(source))
        if (!is.null(pin) && version != pin)
            stop("The baked BiocManager installation does not contain version ", pin, ".", call. = FALSE)
        if (!file.symlink(source, path) && !file.exists(file.path(path, "DESCRIPTION")))
            stop("Cannot link the baked BiocManager into ", lib, ".", call. = FALSE)
        message("[INFO] Reusing image BiocManager ", version, " in the Bioconductor project library.")
    } else if (!is.null(pin)) {
        renv_cache_load_tool("remotes", paths)
        message("[INFO] No baked BiocManager ", pin, "; attempting the exact CRAN version.")
        mirror <- "https://cloud.r-project.org"
        remotes::install_version("BiocManager", version = pin, lib = lib, dependencies = FALSE,
                                 upgrade = FALSE, repos = mirror)
        if (utils::packageVersion("BiocManager", lib.loc = lib) != pin)
            stop("Failed to install pinned BiocManager ", pin, " into ", lib, ".", call. = FALSE)
        renv_cache_record_bioc_origin(path, mirror)
    } else {
        stop("Image tool BiocManager is unavailable; rebuild the image with the renv-cache feature.", call. = FALSE)
    }
}

renv_cache_pak_cache_supported <- function() {
    ns <- asNamespace("renv")
    # No released capability flag yet; check for both upstream implementations without calling them.
    all(vapply(c("renv_pak_cache_synchronize", "renv_pak_restore_cache"), exists,
               logical(1), envir = ns, mode = "function", inherits = FALSE))
}

renv_cache_set_profile <- function(project) {
    profile <- Sys.getenv("RENV_PROFILE")
    if (!nzchar(profile)) {
        path <- file.path(dirname(renv::paths$settings(project = project)), "profile")
        if (file.exists(path)) {
            value <- readLines(path, n = 1L, warn = FALSE)
            if (length(value))
                profile <- value
        }
    }
    if (!profile %in% c("", "default"))
        Sys.setenv(RENV_PROFILE = profile)
}

# renv can refresh activate.R as part of a successful restore. Give that
# operation private metadata while keeping the project's lockfile and settings.
renv_cache_preserve_activation <- function() {
    project <- getwd()
    metadata <- path.expand(Sys.getenv("RENV_PATHS_RENV", unset = "renv"))
    if (!startsWith(metadata, "/")) metadata <- file.path(project, metadata)
    if (!file.exists(file.path(metadata, "activate.R"))) return(invisible())

    lockfile <- renv::paths$lockfile(project = project)
    library <- normalizePath(renv::paths$library(project = project), mustWork = TRUE)
    scratch <- tempfile("renv-cache-metadata-")
    if (!dir.create(scratch, mode = "0700"))
        stop("Cannot create private renv metadata for restore.", call. = FALSE)
    paths <- list.files(metadata, all.files = TRUE, no.. = TRUE, full.names = TRUE)
    paths <- paths[basename(paths) != "activate.R"]
    if (!all(file.symlink(paths, file.path(scratch, basename(paths)))))
        stop("Cannot make the project metadata available for restore.", call. = FALSE)
    Sys.setenv(RENV_PATHS_RENV = scratch, RENV_PATHS_LOCKFILE = lockfile)
    if (!identical(normalizePath(renv::paths$library(project = project), mustWork = TRUE), library))
        stop("Private renv metadata changed the project library.", call. = FALSE)
}

renv_cache_load_dev <- function(isolate = FALSE, recover = FALSE, use_pak = FALSE) {
    descriptor <- file.path(renv_cache_share, "provisioning", "selected.rds")
    if (!file.exists(descriptor))
        stop("The pinned development renv is not available; rebuild with devProvisioningRenv enabled.")
    engine <- readRDS(descriptor)
    if (!identical(engine$commit, renv_cache_dev_ref))
        stop("The development renv descriptor does not match the pinned revision.")
    loadNamespace("renv", lib.loc = engine$library)
    if (!identical(normalizePath(getNamespaceInfo("renv", "path")),
                   normalizePath(file.path(engine$library, "renv"))) ||
        !renv_cache_pak_cache_supported())
        stop("The loaded renv does not match the pinned provisioning installation.")
    renv_cache_require_renvvv(use_pak)
    options(renv.config.user.profile = FALSE)
    if (isolate) {
        project <- getwd()
        renv_cache_set_profile(project)
        if (!grepl("^[A-Za-z0-9_-]*$", Sys.getenv("RENV_PROFILE")))
            stop("Unsupported renv profile name for isolated provisioning.")
        lock <- renv::lockfile_read(renv::paths$lockfile(project = project))
        if (recover && !is.null(lock$Python))
            stop("Pak recovery does not support Python lockfile sections.", call. = FALSE)
        pin <- lock$Packages$renv$Version
        if (getRversion() >= "4.4.0" && length(pin) && numeric_version(pin) < "1.1.0" &&
            all(is.na(Sys.getenv(c("RENV_PATHS_PREFIX", "RENV_PATHS_PREFIX_AUTO"), unset = NA)))) {
            stop("Set RENV_PATHS_PREFIX or RENV_PATHS_PREFIX_AUTO to match the library layout of the project pin (renv ", pin, ").")
        }
        library <- renv::paths$library(project = project)
        renv_cache_seed_bioc(lock, library)
        settings <- renv::paths$settings(project = project)
        sandbox <- tempfile("renv-provisioning-")
        stopifnot(dir.create(sandbox, mode = "0700"))
        # Keep upstream activation writes in the scratch project, not the analysis project.
        lock$Python <- NULL
        Sys.setenv(RENV_PATHS_LIBRARY = file.path(sandbox, "library"),
                   RENV_PATHS_RENV = "renv", RENV_PATHS_LOCKFILE = file.path(sandbox, "renv.lock"))
        link <- renv::paths$library(project = sandbox)
        dir.create(library, recursive = TRUE, showWarnings = FALSE)
        stopifnot(dir.create(dirname(link), recursive = TRUE), file.symlink(library, link))
        # R normalizes .libPaths() through the link; keep renv's normal Linux cache linking.
        options(renv.cache.linkable = TRUE)
        renv::lockfile_write(lock, Sys.getenv("RENV_PATHS_LOCKFILE"))
        if (file.exists(settings)) {
            destination <- renv::paths$settings(project = sandbox)
            dir.create(dirname(destination), recursive = TRUE, showWarnings = FALSE)
            stopifnot(file.copy(settings, destination))
        }
        setwd(sandbox)
    }
    renv::load(project = getwd(), quiet = TRUE)
    message("[INFO] Isolated provisioning renv ", getNamespaceVersion("renv"), " (", engine$commit, ")")
}

# Keep package downloads and pak's persistent cache with the runtime state.
renv_cache_pak_dir <- function() {
    if (!nzchar(Sys.getenv("RENV_PATHS_ROOT"))) return(invisible())
    cache <- Sys.getenv("PKG_CACHE_DIR", unset = NA)
    if (is.na(cache)) {
        cache <- renv::paths$root("pak")
        Sys.setenv(PKG_CACHE_DIR = cache)
    }
    if (all(is.na(Sys.getenv(c("R_PKG_CACHE_DIR", "R_USER_CACHE_DIR", "XDG_CACHE_HOME"), unset = NA))))
        Sys.setenv(R_PKG_CACHE_DIR = cache)
}

# A historical project pin may not expose the staged restore API. Load the
# released image tools in a fresh process, never over the project's namespace.
renv_cache_image_restore <- function(request) {
    paths <- renv_cache_tool_paths()
    for (pkg in c("renv", "cli", "renvvv"))
        renv_cache_load_tool(pkg, paths)
    args <- renv_cache_development_args(request$args, renvvv::renvvv_restore, request$policy)
    if (is.null(args$binary_policy)) return(NULL)

    args$args_restore <- request$target
    args$skip <- union(args$skip, "renv")
    args$backend <- "native"
    options(repos = request$repos, renv.config.user.profile = FALSE)
    metadata <- tempfile("renv-cache-image-")
    stopifnot(dir.create(metadata, mode = "0700"))
    Sys.unsetenv("RENV_PROJECT")
    Sys.setenv(RENV_PATHS_RENV = metadata, RENV_PATHS_LOCKFILE = request$target$lockfile)
    if (file.exists(request$settings)) {
        destination <- renv::paths$settings(project = request$target$project)
        if (!startsWith(destination, paste0(metadata, "/")))
            stop("Cannot isolate the project settings file.", call. = FALSE)
        dir.create(dirname(destination), recursive = TRUE, showWarnings = FALSE)
        stopifnot(file.copy(request$settings, destination))
    }
    message("[INFO] Provisioning with image renv ", getNamespaceVersion("renv"),
            " and renvvv ", getNamespaceVersion("renvvv"), "; project renv remains ", request$pin)
    do.call(renvvv::renvvv_restore, args)
}

renv_cache_development_restore <- function(args, policy) {
    if (all(c("strict", "retry") %in% names(formals(renv::restore)))) {
        args <- renv_cache_development_args(args, renvvv::renvvv_restore, policy)
    } else {
        request <- tempfile("renv-cache-request-")
        result <- tempfile("renv-cache-result-")
        target <- list(project = getwd(), library = Sys.getenv("RENV_PROJECT_LIBRARY"),
                       lockfile = Sys.getenv("RENV_PROJECT_LOCKFILE"))
        saveRDS(list(args = args, policy = policy, target = target, pin = getNamespaceVersion("renv"),
                     repos = getOption("repos"), settings = renv::paths$settings(project = getwd())), request)
        worker <- 'source("/usr/local/share/renv-cache/pak.R")
            files <- commandArgs(TRUE)
            saveRDS(renv_cache_image_restore(readRDS(files[[1L]])), files[[2L]])'
        status <- system2(file.path(R.home("bin"), "Rscript"),
                          c("--vanilla", "-e", shQuote(worker), shQuote(c(request, result))))
        if (status != 0L) stop("Image provisioning failed.", call. = FALSE)
        details <- readRDS(result)
        if (!is.null(details)) return(details)
    }
    do.call(renvvv::renvvv_restore, args)
}

renv_cache_development_args <- function(args, restore, policy, engine = renv::restore) {
    if ("binary_policy" %in% names(formals(restore)) &&
        all(c("strict", "retry") %in% names(formals(engine)))) {
        args$binary_policy <- policy
        args$prefer_binaries <- TRUE
        message("[INFO] Development binary policy: ", args$binary_policy)
    } else {
        message("[WARN] The selected renv/renvvv pair lacks binary_policy support. Restoring exact versions with existing repositories.")
    }
    args
}

# A source install can be pure R. Count packages with native output once,
# independently of the number of libraries they install.
renv_cache_compiled <- function(row) {
    if (!identical(row$acquisition, "source") || !length(row$library)) return(FALSE)
    libs <- file.path(row$library, row$package, "libs", .Platform$r_arch)
    any(endsWith(list.files(libs), .Platform$dynlib.ext))
}

# Report exact and explicitly accepted alternatives separately.
renv_cache_summary <- function(result, hint = FALSE, substitutions = FALSE) {
    if (!is.list(result))
        stop("renvvv returned no provisioning details.", call. = FALSE)
    rows <- result$packages
    skipped <- sum(vapply(rows, function(row) identical(row$outcome, "skipped"), TRUE))
    rows <- Filter(function(row) !identical(row$outcome, "skipped"), rows)
    # Updates and init installs: renvvv's successful outcomes (see its provisioning results) are resolved.
    by_outcome <- !result$operation %in% c("restore", "prewarm")
    states <- vapply(rows, function(row) {
        if (by_outcome)
            return(if (row$outcome %in% c("installed", "updated", "already_satisfied", "already_current",
                                          "update_unavailable", "cache_hit_exact", "cache_hit_alternative", "cache_hit_unverified")) "exact"
                   else paste0(row$outcome, if (length(row$reason)) paste0(" (", row$reason, ")")))
        if (!is.null(row$recovery$state)) return(row$recovery$state)
        if (!is.null(row$state)) return(row$state)
        # Standard (non-staged) restore rows: renvvv requires compatible dependencies in the
        # final library as well as the version, so an exact but unusable package is unresolved.
        dependencies <- row$usability$dependencies
        if (!is.null(row$after) && length(dependencies) && !identical(dependencies, "compatible"))
            return(paste0("dependencies-", dependencies))
        if (identical(row$usability$loadability, "unloadable")) return("unloadable")
        if (identical(row$lockfile_match, "match")) return("exact")
        if (row$outcome %in% c("cache_hit_alternative", "cache_hit_unverified") && length(row$after$version))
            return(paste0("cached@", row$after$version))
        paste0(row$outcome, "/", row$lockfile_match)
    }, "")
    names(states) <- vapply(rows, function(row) row$package, "")
    selected <- result$selected_backend
    reason <- result$backend_reason
    message("[INFO] renvvv ", getNamespaceVersion("renvvv"), " ", result$operation, ": ", result$status,
            "; backend ", if (length(selected)) selected else "inherited",
            if (length(reason)) paste0(" (", reason, ")"),
            "; renv ", result$versions$renv,
            if (length(result$versions$pak)) paste0(" and pak ", result$versions$pak), ";")
    recovery <- result$recovery
    counts <- function(x) paste(names(x), unlist(x), sep = "=", collapse = ", ")
    if (length(recovery$cache))
        message("[INFO] Cache entries (same origin, not verified builds): ", recovery$cache$identities, "/",
                recovery$cache$total, " identities; ", recovery$cache$locked, " at locked versions.")
    if (length(recovery$publication))
        message("[INFO] Target library: ", counts(recovery$publication), "; namespaces: ", counts(recovery$loadability))
    unresolved <- states[states != "exact"]
    # Only verified upgrades can satisfy development without an exact match.
    upgrades <- vapply(rows, function(row) {
        identical(recovery$mode, "exact_or_newer") && identical(row$outcome, "substituted") &&
            identical(row$recovery$origin, "verified") &&
            identical(row$usability$dependency_origins, "verified") &&
            identical(row$usability$dependencies, "compatible") &&
            identical(row$usability$loadability, "loadable") &&
            isTRUE(utils::compareVersion(row$actual_version, row$requested_version) > 0L)
    }, TRUE)
    development <- identical(result$status, "partial") && any(upgrades) && all(states == "exact" | upgrades)
    if (identical(result$operation, "restore")) {
        methods <- vapply(rows, function(row) {
            if (length(row$acquisition)) return(row$acquisition)
            if (startsWith(row$outcome, "cache_hit_")) return("cache")
            if (identical(row$outcome, "already_satisfied")) return("installed")
            "unknown"
        }, "")
        deviations <- vapply(rows, function(row) {
            requested <- c(row$requested_version, row$lockfile$version)[1L]
            actual <- c(row$actual_version, row$after$version)[1L]
            if (!length(requested) || !length(actual) || is.na(requested) || is.na(actual) || requested == actual)
                return("")
            paste0(row$package, " ", requested, " -> ", actual)
        }, "")
        deviations <- deviations[nzchar(deviations)]
        message("[INFO] Restore: installed=", sum(methods == "installed"),
                " cache=", sum(methods == "cache"), " binary=", sum(methods == "binary"),
                " source=", sum(methods == "source"), " compiled=", sum(vapply(rows, renv_cache_compiled, TRUE)),
                " unknown=", sum(methods == "unknown"),
                " failures=", sum(states != "exact" & !upgrades & !(substitutions & startsWith(states, "cached@"))),
                " skipped=", skipped, " deviations=", length(deviations),
                if (length(deviations)) paste0(" (", paste(deviations, collapse = ", "), ")"))
    }
    complete <- development || identical(result$status, "complete") ||
        (substitutions && identical(result$status, "partial") && length(unresolved) &&
         all(startsWith(unresolved, "cached@")))
    if (length(unresolved) || !complete) {
        message("[WARN] ", if (identical(result$operation, "prewarm")) "Cache deviations: "
                else if (development) "Usable development upgrades (lockfile unchanged): "
                else if (complete) "Cached substitutions (lockfile unchanged): "
                else paste0("Partial ", result$operation, "; unresolved: "),
                paste(names(unresolved), unresolved, sep = "=", collapse = "; "))
        if (hint && !complete)
            message("[INFO] For best-effort installation, use an image built with devProvisioningRenv=true ",
                    "and compatible pak, then run renv-cache-restore --restore --relaxed.")
    }
    complete
}

