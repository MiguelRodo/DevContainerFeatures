## Dev Containers, Docker on WSL and Codespaces

Add this Feature to an image with R installed. Use a single devcontainer.json.
This example assumes the first release has been published.

```json
{
  "image": "rocker/r-ver:4.4.3",
  "features": {
    "ghcr.io/miguelrodo/devcontainerfeatures/r-packages:1": {}
  }
}
```

The create hook runs in the workspace, creates a private .r-packages directory with
its own Git ignore file and links its library and renv subdirectories into
/r-packages. Rebuilding reconnects the same checkout. Removing the checkout
removes its storage. An existing mount takes priority. Run r-packages-connect
from the workspace to repeat the hook. Native WSL needs no Feature.

R uses /r-packages/library for ordinary installs. Install renv in the image
or activate it as usual in the project. The Feature supplies separate state,
sandbox, project library root and writable cache under /r-packages/renv.
A readable /renv/cache comes second. It never restores or updates a lockfile.
Use this Feature on its own, outside images already configured by renv-cache.

The storage key includes the OS release, R platform and major.minor version,
and Bioconductor release. Set the bioconductor option explicitly on custom
images without BiocVersion or a release variable. A compatible shared cache
can be supplied via RENV_PATHS_CACHE. Keep project libraries and state private.

## HPC with Apptainer

Build with the Feature and add the image label
`LABEL io.github.miguelrodo.r-packages="1"` in the Dockerfile, or set
`io.github.miguelrodo.r-packages 1` in the definition's %labels.
An install script cannot set OCI labels. Check with `apptainer inspect --labels image.sif`.

```bash
# With a launcher supporting the version 1 label
apptainer-run -f image
# Or use a private writable directory directly
apptainer shell --bind /path/to/writable-dir:/r-packages image.sif
```

Never mount over /renv/cache. Scratch can be purged. Keep locks and scientific
outputs in durable storage. On an account with existing shell-wide R exports,
deliberate paths and cache lists win, even if they point elsewhere.
Use the separate setupmjr migration for managed settings.

## Opt out

Set R_PACKAGES_MODE=off before startup (containerEnv for Dev Containers) to
skip both the hook and the R defaults. Set R_LIBS_USER or individual RENV_PATHS_*
settings to override only those choices. Normal R site startup is required.
R --vanilla and --no-site-file intentionally skip this profile.
