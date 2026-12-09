conflict_fixture <- function(workspace, wide = FALSE) {
    old <- setwd(workspace)
    on.exit(setwd(old))
    contrib <- file.path(workspace, "repo", "src", "contrib")
    archive <- file.path(contrib, "Archive", "dcDep")
    dir.create(archive, recursive = TRUE)
    repo <- paste0("file://", file.path(workspace, "repo"))
    imports_by_package <- list()
    make <- function(name, version = "1.0.0", imports = NULL, c_body = NULL, directory = contrib,
                     linking = NULL, r_extra = NULL) {
        dir.create(file.path(name, "R"), recursive = TRUE, showWarnings = FALSE)
        writeLines(c(paste("Package:", name), paste("Version:", version),
                     "Title: Test Fixture", "Description: Synthetic provisioning fixture.",
                     "Author: Fixture Author", "Maintainer: Fixture Author <fixture@example.invalid>",
                     "License: CC0", if (!is.null(imports)) paste("Imports:", paste(imports, collapse = ", ")),
                     if (!is.null(linking)) paste("LinkingTo:", paste(linking, collapse = ", "))),
                   file.path(name, "DESCRIPTION"))
        dep <- sub(" .*", "", imports)
        imports_by_package[[name]] <<- c(dep, sub(" .*", "", linking))
        writeLines(c("export(fixture)", if (length(dep)) paste0("import(", dep, ")"),
                     if (!is.null(c_body)) paste0("useDynLib(", name, ")")), file.path(name, "NAMESPACE"))
        body <- if (!is.null(c_body)) '.Call("fixture_version")' else
            if (length(dep)) sprintf('{ %s; "%s" }', paste(paste0(dep, "::fixture()"), collapse = "; "), version) else shQuote(version)
        writeLines(c(paste("fixture <- function()", body), r_extra), file.path(name, "R", "fixture.R"))
        if (!is.null(c_body)) {
            dir.create(file.path(name, "src"), showWarnings = FALSE)
            writeLines(c("#include <Rinternals.h>", c_body), file.path(name, "src", "fixture.c"))
        }
        stopifnot(system2(file.path(R.home("bin"), "R"), c("CMD", "build", "--no-build-vignettes", name),
                          stdout = FALSE, stderr = FALSE) == 0L)
        tarball <- paste0(name, "_", version, ".tar.gz")
        stopifnot(file.rename(tarball, file.path(directory, tarball)))
    }
    for (v in c("1.0.0", "2.0.0"))
        make("dcDep", v, c_body = sprintf('SEXP fixture_version(void) { return mkString("%s"); }', v),
             directory = if (v == "1.0.0") archive else contrib)
    make("dcABefore")
    make("dcZAfter")
    make("dcLeft", imports = "dcDep (== 1.0.0)")
    make("dcRight", imports = "dcDep (== 2.0.0)")
    make("pak")
    make("dcPakClient", imports = "pak (== 1.0.0)")
    make("dcPakIndependent")
    make("dcLegacy", imports = "dcDep (== 2.0.0)")
    make("dcBlocked", imports = "dcMissing")
    make("dcBroken", c_body = '#error "intentional fixture compilation failure"')
    make("dcLeftUser", imports = "dcLeft")
    # Header-only coupling: the namespace loads whatever dcDep version is present.
    make("dcLinker", linking = "dcDep (== 1.0.0)")
    # Records the origin of every load, so a test can prove a wrong-origin copy was never executed.
    make("dcProbe", r_extra = c(".onLoad <- function(lib, pkg) {",
        "    marker <- Sys.getenv('DC_PROBE_MARKER')",
        "    origin <- read.dcf(file.path(lib, pkg, 'DESCRIPTION'), c('RemoteRepos', 'Repository'))",
        "    if (nzchar(marker)) cat(origin, '\\n', file = marker, append = TRUE)",
        "}"))
    make("dcProbeUser", imports = "dcProbe (>= 1.0.0)")
    # A known LinkingTo conflict must not mask an unverified imported origin.
    make("dcMixed", imports = "dcProbe (>= 1.0.0)", linking = "dcDep (== 1.0.0)")
    extra <- if (wide) sprintf("dcTree%02d", seq_len(12L)) else character()
    for (i in seq_along(extra))
        make(extra[[i]], imports = if (i <= 3L) "dcRight (>= 1.0)" else
            paste(extra[[(i - 1L) %/% 3L]], "(>= 1.0)"))
    split_packages <- c("dcCFree", "dcDFree", "dcYFree")
    shared <- sprintf("dcShare%02d", seq_len(8L))
    if (wide) {
        for (pkg in split_packages)
            make(pkg)
        for (pkg in shared)
            make(pkg, imports = "dcDep (>= 2.0.0)")
        make("dcOther")
        make("dcOtherBad", imports = "dcOther (>= 2.0.0)")
        make("dcOverlap", imports = c("dcDep (== 1.0.0)", "dcOther (>= 2.0.0)"))
        make("dcBlockedBoth", imports = c("dcLeft", "dcOtherBad"))
        make("dcGoodBoth", imports = c("dcDep (== 2.0.0)", "dcOther (>= 1.0.0)"))
    }
    tools::write_PACKAGES(contrib)

    lock <- function(pkgs, dep_version = "2.0.0") {
        records <- setNames(lapply(pkgs, function(pkg) {
            deps <- imports_by_package[[pkg]]
            list(Package = pkg, Version = if (pkg == "dcDep") dep_version else "1.0.0",
                 Source = "Repository", Repository = "CRAN", Requirements = if (length(deps)) deps else "R")
        }), pkgs)
        list(R = list(Version = as.character(getRversion()), Repositories = c(CRAN = repo)), Packages = records)
    }
    consistent <- c("dcABefore", "dcDep", "dcRight", "dcZAfter")
    cases <- list(consistent = lock(consistent), stale_pin = lock(consistent, "1.0.0"),
         incompatible = lock(c(consistent, "dcLeft")),
         failures = lock(c("dcABefore", "dcMissing", "dcBlocked", "dcBroken", "dcZAfter")),
         left = lock(c("dcDep", "dcLeft"), "1.0.0"), right = lock(c("dcDep", "dcRight")),
         build_left = lock(c("dcDep", "dcLeft", "dcRight", "dcMissing"), "1.0.0"),
         build_right = lock(c(consistent, "dcLeft", "dcMissing")),
         wide = lock(c(consistent, extra)),
         split = lock(c(consistent, split_packages, "dcAMissing", "dcNMissing")),
         shared = lock(c("dcDep", "dcLeft", shared)),
         multiple = lock(c("dcDep", "dcLeft", "dcOther", "dcOtherBad", "dcOverlap",
                           "dcBlockedBoth", "dcGoodBoth", shared)))
    cases$unavailable <- lock("dcABefore")
    cases$unavailable$Packages$dcABefore$Version <- "9.0.0"
    # Runtime publication policy: substitute, missing, transitive, LinkingTo-only and wrong-origin cases.
    cases$policy <- lock(c("dcABefore", "dcDep", "dcRight", "dcLeft", "dcLeftUser", "dcLinker",
                           "dcProbe", "dcProbeUser", "dcMixed", "dcMissing"))
    cases$policy$Packages$dcABefore$Version <- "9.0.0"
    cases$build_policy <- lock(c("dcDep", "dcLeft", "dcLeftUser", "dcLinker", "dcProbe", "dcProbeUser", "dcMixed"))
    cases$project_pak <- lock(c("pak", "dcPakClient", "dcPakIndependent"))
    cases$legacy_build <- lock("dcLegacy")
    cases$legacy <- lock(c("dcLegacy", "dcDep"))
    if (wide) {
        alternate <- file.path(workspace, "variants")
        stopifnot(dir.create(alternate), file.copy("repo", alternate, recursive = TRUE))
        index <- file.path(alternate, "repo", "src", "contrib")
        archive <- file.path(index, "Archive", "dcOther")
        stopifnot(dir.create(archive), file.rename(file.path(index, "dcOther_1.0.0.tar.gz"),
                                                   file.path(archive, "dcOther_1.0.0.tar.gz")))
        make("dcOther", "2.0.0", directory = index)
        tools::write_PACKAGES(index)
        cases$variants <- cases$multiple
        cases$variants$R$Repositories <- c(CRAN = paste0("file://", alternate, "/repo"))
    }
    cases
}
