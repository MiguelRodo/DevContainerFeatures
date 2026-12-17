# Only trusted public locks and HTTPS catalogues belong in an image build.
spec <- Sys.getenv("REPOSITORIES")
repositories <- trimws(strsplit(spec, ",", fixed = TRUE)[[1L]])
pattern <- paste0("^([A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_][A-Za-z0-9._-]*)",
                  "(?:@([a-fA-F0-9]{40}))?(?::((?:[A-Za-z0-9_.-]+/)*renv[.]lock))?$")
parts <- regmatches(repositories, regexec(pattern, repositories, perl = TRUE))
if (!length(parts) || any(!lengths(parts)) || endsWith(spec, ",") ||
    any(grepl("[:/][.]{1,2}/", repositories)))
    stop("Expected owner/repo[@40-hex-commit][:path/to/renv.lock] in repositories.")
catalogue <- Sys.getenv("RELEASECATALOGUE")
if (!nzchar(catalogue)) catalogue <- NULL
if (!is.null(catalogue) && !grepl("^https://[A-Za-z0-9][A-Za-z0-9.-]*/[^?#[:space:]]+$", catalogue))
    stop("Expected a trusted public HTTPS releaseCatalogue URL.")
relaxed <- Sys.getenv("RELAXEDPREWARM", "true")
stopifnot(relaxed %in% c("true", "false"))

setwd(tempdir())
options(timeout = max(300, getOption("timeout")))
fetch <- function(url, path) {
    if (utils::download.file(url, path, method = "libcurl", mode = "wb", quiet = TRUE) != 0L)
        stop("Download failed for ", url)
}
sha256 <- function(path) {
    strsplit(system2("sha256sum", shQuote(path), stdout = TRUE), " ", fixed = TRUE)[[1L]][1L]
}
locks <- vapply(seq_along(parts), function(i) {
    ref <- parts[[i]]
    revision <- if (nzchar(ref[3L])) ref[3L] else "HEAD"
    name <- if (nzchar(ref[4L])) ref[4L] else "renv.lock"
    url <- paste("https://raw.githubusercontent.com", ref[2L], revision, name, sep = "/")
    dest <- file.path(getwd(), paste0(i, ".lock"))
    fetch(url, dest)
    message("Downloaded ", url, " SHA-256 ", sha256(dest))
    dest
}, "")

# Install verified source archives only into the disposable build library.
library <- Sys.getenv("R_LIBS_USER")
install_tool <- function(package, url, checksum, archive = NULL) {
    dest <- paste0(package, ".tar.gz")
    tryCatch(fetch(url, dest), error = function(e) {
        if (is.null(archive)) stop(e)
        message("Trying the CRAN archive for ", package)
        fetch(archive, dest)
    })
    if (!identical(sha256(dest), checksum)) stop("SHA-256 mismatch for ", package)
    utils::install.packages(dest, lib = library, repos = NULL, type = "source",
                            INSTALL_opts = c("--no-docs", "--no-html", "--no-help"))
    stopifnot(length(find.package(package, lib.loc = library)) == 1L)
}
cran <- function(package, version, checksum) {
    if (length(find.package(package, quiet = TRUE)) &&
        (package != "renv" || utils::packageVersion(package) >= version)) return(invisible(NULL))
    file <- paste0(package, "_", version, ".tar.gz")
    root <- "https://cloud.r-project.org/src/contrib/"
    install_tool(package, paste0(root, file), checksum, paste0(root, "Archive/", package, "/", file))
}
cran("cli", "3.6.6", "b2b58d6dd82f5798b335e39c00591686a01fd3e94399ef898e146173e36f18f9")
cran("jsonlite", "2.0.0", "75eb910c82b350ec33f094779da0f87bff154c232e4ae39c9896a9b89f3ac82d")
cran("renv", "1.3.1", "e16281908ddf0ed6f8f6f8ad3f2cc4788af6de04c1ab223517aa1cc9acb30731")
if (Sys.getenv("INSTALLRENV3", "true") == "false")
    install_tool("renvvv",
                 "https://codeload.github.com/MiguelRodo/renvvv/tar.gz/3898ae719b3d669ed3d8ed512eddade40c18a2ae",
                 "44caccf1163cdc34ebbea4c5184914f2777a22ccab4075bb401469d499c0a5cb")
result <- renvvv::renvvv_prewarm_github_release_binaries(
    locks, catalogue = catalogue, cache = Sys.getenv("RENV_PATHS_CACHE"), relaxed = relaxed == "true")
for (i in seq_along(locks)) {
    rows <- result$results[[i]]$packages
    states <- vapply(rows, `[[`, "", "state")
    message(repositories[i], ": ", sum(states == "exact"), " exact, ",
            sum(states != "exact" & states != "missing"), " alternatives, ",
            sum(states == "missing"), " missing.")
    for (row in rows[states != "exact"])
        message("  ", row$package, " ", row$requested, " -> ", row$state)
    if (any(states == "missing"))
        warning("Partial cache for ", repositories[i], ". See unresolved versions above.", call. = FALSE)
}
