# Retained workspace and R minor upgrade

Run the same test as the full renv-cache CI lane from the repository root. Use
an amd64 Linux host with a non-root Docker user, Dev Container CLI 0.89.0,
Bash, curl and Python 3.

```bash
bash test/renv-cache-rebuild/test.sh
```

Initial image builds and pin retrieval use the network. The test builds its own
compiled package in a container and exposes it only through a mounted file
repository. Each development container runs with Docker networking disabled.
The workspace and writable `/renv/runtime` bind stay the same across actual
`devcontainer up --remove-existing-container` rebuilds. R runs as `rstudio`.

| Image | R | OS | Architecture | Project renv |
| --- | --- | --- | --- | --- |
| `ghcr.io/rocker-org/devcontainer/r-ver:4.4` | 4.4.3 | Ubuntu 24.04 | amd64 | 1.0.3 |
| `rocker/r-ver:4.6.2` | 4.6.2 | Ubuntu 26.04 | amd64 | 1.0.3 |

The script pins both image digests and the released 1.16.0 feature artifact.
It supplies a checksum-verified renv bootstrap archive to the older image and
populates the workspace with native renv. It then rebuilds on R 4.4 with the
feature under test. After the package repository is hidden, ordinary R,
Rscript and the exact restore CLI reuse the original package. The test compares
its library and cache paths, compiled file hash, inode and mtime.

The R 4.6 rebuild initially has its own empty library and cannot use the old
compiled package. The CLI reports a partial restore while the fixture repository
and portable download caches are unavailable. Once the local repository is
visible, an exact restore compiles the fixture for R 4.6 and a repeat restore
reuses that build with the repository hidden again. Returning to R 4.4 with
the current feature recovers the original compiled package. Both builds report
their compile-time R version and resolve through the appropriate runtime cache.
The lockfile, renv pin, activation script and user startup files are checked at
every stage.

This exercises one native renv upgrade path with the legacy cache layout
(`RENV_PATHS_PREFIX_AUTO=FALSE`). The base and R minor change together.
Bioconductor, other Linux architectures, pak and isolation from an OS-only
change are outside this test. The script prints the location of its evidence
directory, including per-phase container IDs and restore logs.
