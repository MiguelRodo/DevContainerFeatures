
# R package storage (r-packages)

Keep ordinary R libraries and isolated renv projects on writable storage.

## Example Usage

```json
"features": {
    "ghcr.io/MiguelRodo/DevContainerFeatures/r-packages:1": {}
}
```

## Options

| Options Id | Description | Type | Default Value |
|-----|-----|-----|-----|
| bioconductor | Bioconductor release, e.g. 3.20. Auto detects BiocVersion or BIOCONDUCTOR_VERSION, otherwise uses plain R. | string | auto |
| repositories | Comma-separated trusted public GitHub repositories to prewarm at build time. Use owner/repo, optionally @full-commit and :path/to/renv.lock. | string | - |
| releaseCatalogue | Optional trusted HTTPS release catalogue for prewarming compatible locked binaries. Requires repositories. | string | - |
| relaxedPrewarm | Allow relaxed recovery after exact prewarming. Set false to warm only exact matches. | boolean | true |

## One file for Dev Containers, Docker on WSL and Codespaces

Use `.devcontainer/devcontainer.json` with a base image containing R. This
example uses a small, pinned public lockfile to prewarm digest 0.6.37. It
needs the published Feature and no project Dockerfile.

```json
{
  "image": "rocker/r-ver:4.4.3",
  "features": {
    "ghcr.io/miguelrodo/devcontainerfeatures/r-packages:1": {
      "repositories": "MiguelRodo/DevContainerFeatures@78f889ae2ee50b88a06459a85281263898e5444e:test/renv-cache-sif/renv.lock",
      "relaxedPrewarm": true
    }
  }
}
```

For storage alone, replace the Feature options with `{}`. That path does
not download lockfiles or install tools. Use an official Bioconductor
image matching the project release when Bioconductor is required.

## Choose which lockfile to use

* **Remote at image build.** Set `repositories` to comma-separated public
  GitHub references. Each `owner/repo` selects `renv.lock` at the default
  branch tip. Append `@<40-hex-commit>` to pin it and optionally
  `:path/to/renv.lock` to select a nested lock. Pin every input for a
  repeatable build. A moving tip can change between builds or stay cached
  until a no-cache rebuild.
* **Checkout at creation.** The Feature's create hook connects storage to
  the mounted workspace. It does not restore, update or snapshot the
  checkout. If the project supplies renv and should restore automatically,
  add `"postCreateCommand": ["Rscript", "-e", "renv::restore(prompt = FALSE)"]`
  at the top level. Otherwise restore explicitly when ready.
* **Local files baked into an image.** The Feature cannot see the future
  checkout during a build. A custom Dockerfile or image pipeline can
  `COPY` a local lock or use a build-time bind, then run its own prewarm
  step before adding this Feature. Keep the image cache at `/renv/cache`
  and provide renv in that image so the Feature can prepare its paths.

Use only trusted lockfiles, repositories and catalogues. Building packages
can execute their installation code. The Feature downloads lockfiles only,
logs their SHA-256 digests and uses a temporary build library with verified
tool archives. It does not run repository setup scripts or install renvvv
into the runtime. Supply system dependencies in the base image as needed.
Project renv installation and activation remain separate.

The default build tries exact packages first. It can try compatible newer
binaries for unresolved records. Set `relaxedPrewarm` to `false` for exact
warming only. Both settings keep useful partial caches and report missing
packages and version differences in the build log. Review these before
use. A failed input download, invalid catalogue or failed integrity check
stops the build. Warming never changes the lock or commits a project to
the cached alternatives.

Optionally set `releaseCatalogue` to a trusted public HTTPS URL for a
[renvvv release catalogue](https://github.com/MiguelRodo/renvvv).
This requires `repositories`. Only compatible locked assets participate,
and the catalogue is scoped to the build. No provider or registry settings
are added to R startup.

## Development restores

From Feature 1.0.1, the installed version of renvvv chooses the default
restore policy. With renvvv 0.11.0, `exact_then_newer` tries the locked
versions first and allows compatible newer versions for unresolved
packages. Older renvvv versions keep their own defaults.

An explicit argument wins, followed by the R option
`options(renvvv.restore_policy = "exact")`, then the environment. For
reproducible runs set `RENVVV_RESTORE_POLICY=exact` before R starts, for
example with `"containerEnv": {"RENVVV_RESTORE_POLICY": "exact"}` in
devcontainer.json. The Feature does not install renvvv for runtime use,
run a restore or change `renv::restore()`. Build-time warming is separate.

For a locked project, review `renvvv::renvvv_restore(details = TRUE)`
before analysis. The separate `prefer_cache = TRUE` restore mode can
accept older cached versions, so it is off by default for locked restores.

If the project has **no lockfile** and renvvv is available, run
`renvvv::renvvv_init(snapshot = FALSE, details = TRUE)`. This initializes
the project, prefers cached packages and reports the result without
requesting a snapshot. Review the installed versions before choosing to
create a lockfile.

## Workspace storage

The create hook runs in the workspace, creates a private .r-packages directory with
its own Git ignore file and links its library and renv subdirectories into
/r-packages. Rebuilding reconnects the same checkout. Removing the checkout
removes its storage. An existing mount takes priority. Run r-packages-connect
from the workspace to repeat the hook. Native WSL needs no Feature.

R uses /r-packages/library for ordinary installs. Install renv in the image
or activate it as usual in the project. The Feature supplies separate state,
sandbox, project library root and writable cache under /r-packages/renv.
A prepared, readable `/renv/cache` comes second. The build initializes the
versioned cache directory when renv is available. Startup ignores uninitialized
empty roots and does not load renv to discover the cache. Keep writable
storage on `/r-packages`. Never mount over the baked cache.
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


---

_Note: This file was auto-generated from the [devcontainer-feature.json](https://github.com/MiguelRodo/DevContainerFeatures/blob/main/src/r-packages/devcontainer-feature.json).  Add additional notes to a `NOTES.md`._
