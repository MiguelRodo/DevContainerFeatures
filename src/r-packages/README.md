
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
| installRenv3 | Install the renv3 CLI, renvvv alias and R package on Linux amd64. | boolean | true |
| renvvvVersion | renvvv release version for the CLI and R package. | string | 0.17.0 |
| renvvvSha256 | Trusted bundle SHA-256 for an unlisted version. Must match any built-in pin. | string | - |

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

Use an official Bioconductor image matching the project release when
Bioconductor is required.

## CLI and R package

From Feature 1.1.0, `{}` provides writable storage, the `renv3` command,
its `renvvv` alias and the matching renvvv R package. No utils Feature or
setupmjr configuration is needed. For **storage only**, use
`{"installRenv3": false}` and omit `repositories`. This also lets you
manage the tools yourself or use an unsupported platform.

Feature 1.2.0 defaults to renvvv 0.17.0 on Linux amd64. Feature 1.1.0
defaults to 0.16.0. **Starting with renvvv 0.17.0, `renv3 setup` snapshots
by default. Even a partial run can change the lockfile.** Use
`renv3 setup --no-snapshot` or `renvvv::renv3_setup(snapshot = FALSE)`
to skip the final write. An explicit renv upgrade can still change the pin.
The Feature itself never runs setup.

The build needs a
compatible R image with trusted CA certificates, curl or R with libcurl,
sha256sum, tar, gzip and build tools for missing packages. The Feature verifies the
GitHub release bundle before running its installer under `/opt/renv3`.
The installer copies existing renv, cli and jsonlite packages or installs
missing ones from CRAN. Missing R packages are linked into the site
library. Use a clean image without conflicting commands or versions.
Set `renvvvVersion` to `0.16.0` or `0.15.0` to use an older pinned release.
Other compatible releases require a trusted `renvvvSha256` for
`renv3-linux-amd64.tar.gz`. A supplied digest must agree with built-in pins.

After connecting storage, run `renv3 doctor` to inspect versions and caches,
then `renv3 status` in the project directory. Run `renv3 restore --exact` for
a locked analysis. The launcher reads this Feature's storage defaults and
passes them to the CLI's isolated R process. Explicit storage paths take
precedence. Set `R_PACKAGES_MODE=off` to skip the defaults while retaining
the tools.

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
can execute their installation code. Prewarming downloads lockfiles only,
logs their SHA-256 digests and uses a temporary build library. It reuses the
runtime package when enabled and otherwise installs verified tool archives
temporarily. It does not run repository setup scripts. Supply system
dependencies in the base image as needed.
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
restore policy. With renvvv 0.17.0, `exact_then_newer` tries the locked
versions first and allows compatible newer versions for unresolved
packages. Older renvvv versions keep their own defaults.

An explicit argument wins, followed by the R option
`options(renvvv.restore_policy = "exact")`, then the environment. For
reproducible runs set `RENVVV_RESTORE_POLICY=exact` before R starts, for
example with `"containerEnv": {"RENVVV_RESTORE_POLICY": "exact"}` in
devcontainer.json. The Feature does not run a project restore or change
`renv::restore()`. Build-time warming is separate.

For a locked project, review `renvvv::renv3_restore(details = TRUE)`
before analysis. The separate `prefer_cache = TRUE` restore mode can
accept older cached versions, so it is off by default for locked restores.

If the project has **no lockfile** and renvvv is available, run
`renvvv::renv3_init(snapshot = FALSE, details = TRUE)`. This initializes
the project, prefers cached packages and reports the result without
requesting a snapshot. Review the installed versions before choosing to
create a lockfile.

## Workspace storage

The create hook runs in the workspace, creates a private .r-packages directory with
its own Git ignore file and links its library and renv subdirectories into
/r-packages. Rebuilding reconnects the same checkout. Removing the checkout
removes its storage. An existing mount takes priority. Run r-packages-connect
from the workspace to repeat the hook. Native WSL needs no Feature.

R uses /r-packages/library for ordinary installs. When opting out of the CLI,
provide renv in the image or activate it in the project. The Feature supplies
separate state,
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
