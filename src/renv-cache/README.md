### **IMPORTANT NOTE**
- **This Feature is deprecated, and will no longer receive any further updates/support.**

# renv cache (renv-cache)

Deprecated. Use r-packages for new images. Retained for existing renv-cache builds.

## Example Usage

```json
"features": {
    "ghcr.io/MiguelRodo/DevContainerFeatures/renv-cache:1": {}
}
```

## Options

| Options Id | Description | Type | Default Value |
|-----|-----|-----|-----|
| repositories | Comma-separated list of GitHub repos whose `renv.lock` files it will restore, e.g. `myUsername/repo1,myUsername/repo2`. By default, uses the `renv.lock` file at the root of the repository. Can specify branch (e.g., `myUsername/repo1@branch`), `renv` profile (e.g., `myUsername/repo1:renvProfile`) or both (e.g., `myUsername/repo1@branch:renvProfile`) | string | - |
| pkg | Comma-separated list of specific packages to cache explicitly. | string | - |
| pkgExclude | Comma-separated list of packages to exclude from the renv snapshot restore process. | string | - |
| restore | Whether to run package restoration using renvvv::renvvv_restore(). Default is true. | boolean | true |
| update | Whether to run package update using renvvv::renvvv_update(). If both restore and update are true, renvvv::renvvv_restore_and_update() is used. Default is false. | boolean | false |
| createUnifiedLockfile | Whether to create a unified `renv.lock` with renvvv. The last input lockfile takes precedence when packages conflict. 'auto' tries when multiple lockfiles or explicit packages are provided and skips incompatible inputs with a warning. 'true' requires a unified lockfile. 'false' skips creation. | string | auto |
| purgePostUnification | Determines which package versions to keep when purging the global cache to save disk space (if a unified lockfile is created). 'none' disables purging. 'keep-one' retains the update-based lockfile packages if `update` is true and the restore-based lockfile otherwise. 'keep-both' retains both. This option is ignored when no unified lockfile is created. | string | none |
| renvvvVersion | Exact published MiguelRodo/renvvv release to install as an image tool (X.Y.Z, minimum 0.9.0). Does not change project pins. | string | 0.10.2 |
| partitionRuntime | Separate writable renv storage by Linux distribution, architecture, R series and installed Bioconductor release. Enable for new shared runtimes. Existing unpartitioned paths remain the default. | boolean | false |
| setRLibPaths | Set image-owned renv path defaults without changing R library variables or user/project startup files. False removes any inherited feature-owned defaults. | boolean | true |
| overrideTokensAtInstall | If true, temporarily override GITHUB_TOKEN and set GITHUB_PAT from the best available token (priority: GITHUB_PAT > GH_TOKEN > GITHUB_TOKEN) during the renv package install phase. Tokens are reset to their original values after install completes. Disable if you want to manage tokens manually. | boolean | true |
| lockfileDir | Path to the directory containing subdirectories with `renv.lock` files. Defaults to `/usr/local/share/renv-cache/lockfiles`. | string | /usr/local/share/renv-cache/lockfiles |
| usePak | Request pak for image-build package installation. Native renv is the default and is used if the selected renv lacks pak cache support or a compatible pak is unavailable. | boolean | false |
| pakRecovery | Require the isolated cache-aware pak prewarmer. Eligible single-repository locks otherwise prewarm best-effort with the selected build backend. Requires usePak and devProvisioningRenv; incompatible with updates, exclusions or cache purging. | boolean | false |
| pakRecoverySplitDepth | Maximum pak split rounds per unresolved branch when pakRecovery is enabled. Use 0 to go directly to native renv after the first pak attempt. | string | 3 |
| devProvisioningRenv | Use an experimental, commit-pinned renv from a separate tool library for image provisioning. At runtime opt in with renv-cache-restore --dev-renv; select pak separately. | boolean | false |
| debugRenv | Whether to use verbose renv output. Sets `RENV_CONFIG_INSTALL_VERBOSE` and `RENV_VERBOSE` to true when enabled. | boolean | false |
| installSystemRequirements | Uses the Posit API to install apt-dependencies. | boolean | true |
| cranMirror | - | string | https://cloud.r-project.org |

## Deprecated

Use [r-packages](https://miguelrodo.github.io/DevContainerFeatures/features/r-packages.html)
for new images. The final renv-cache version is 1.19.1. Existing GHCR
versions remain available for rebuilds. Use only one R storage Feature per
image. See the [migration guide](https://miguelrodo.github.io/DevContainerFeatures/features/renv-cache.html).

## renv Global Cache Configuration

This feature configures the container to use renv's global package cache, which allows packages to be installed once during the image build and reused when the container runs.
This significantly speeds up container rebuilds by avoiding repeated package downloads and installations.

### Development startup

Use one `.devcontainer/devcontainer.json` with renv-cache 1.19.1.

```json
{
  "image": "ghcr.io/rocker-org/devcontainer/r-ver:4.4",
  "features": {
    "ghcr.io/miguelrodo/devcontainerfeatures/renv-cache:1.19.1": {
      "partitionRuntime": true
    }
  },
  "mounts": ["source=renv-runtime,target=/renv/runtime,type=volume"],
  "remoteEnv": {
    "RENV_CACHE_RUNTIME": "${localEnv:RENV_CACHE_RUNTIME:/workspaces/.renv-runtime}"
  },
  "postCreateCommand": ["renv-cache-restore", "--development"]
}
```

* On Docker and WSL, export `RENV_CACHE_RUNTIME=/renv/runtime` in the host environment that launches the editor or CLI. Keep the named volume private to one trusted user. Reuse it across rebuilds on that Docker host. The image development UID must own the volume.
* On Codespaces, leave that host variable unset. The workspace drive keeps `/workspaces/.renv-runtime` outside the checkout across rebuilds of the same codespace. A new codespace or a new machine starts without that data. Run R through the editor or Dev Container CLI so `remoteEnv` applies.
* On Apptainer use [apptainermjr](https://github.com/MiguelRodo/apptainermjr#use-a-private-renv-runtime) with private persistent scratch and the same startup command. Keep `/renv/cache` visible on all platforms.

`RENV_CACHE_RUNTIME` is an absolute directory supplied before R starts. Explicit `RENV_PATHS_*` settings take precedence. For a new shared runtime, `partitionRuntime` separates writable storage by distribution and release, R platform and series, and the BiocVersion release detected at build time (or `BIOCONDUCTOR_VERSION`, otherwise plain R). renv keeps project libraries separate by path and profile. Keep the project path stable and use separate volumes when system library ABIs differ. Existing unpartitioned layouts remain the default. Enabling partitioning starts with fresh writable storage and leaves older entries intact.

`--development` requests `exact_or_newer`. Set `RENVVV_BINARY_POLICY=exact` for a locked run. CI, bare `renv-cache-restore` and `--restore` stay exact. The policy needs renvvv with `binary_policy` and renv with `restore(strict, retry)`.

For older pins such as renv 1.1.4 and 1.1.5, the CLI first verifies the project namespace and library. A fresh R process uses the released image tools for development provisioning with the explicit project library and lockfile, skips renv itself and isolates activation metadata. Ordinary R still loads the project pin. If the image tools also lack policy support, the CLI reports an exact fallback in the project process. Worker errors stop the operation. Explicit `--restore` continues to use the project pin directly.

Image builds install [renvvv 0.10.2](https://github.com/MiguelRodo/renvvv/releases/tag/v0.10.2) by default. To use another published X.Y.Z version, set `renvvvVersion` and rebuild. The CLI checks the loaded versions for policy support. With renvvv 0.9.0 it warns and restores exactly.

The summary counts existing installations, cache hits, binary and source installs, unresolved packages and version deviations. Of the successful source installs, `compiled` counts packages containing a native shared library in their installed `libs` directory. This excludes pure R packages and counts each package once. It does not count compiler invocations or failed builds. Older tools can leave the acquisition method unknown. Development startup exits 0 for an exact result or verified usable upgrades. Upgrades remain visible as a partial lockfile match. Exact mode requires an exact result. Other partial results exit 2 and may stop later lifecycle commands. Inspect the report before analysis. No restore writes the lockfile.

For provider-aware renvvv, set `RENVVV_PROVIDER_PROFILE=none` to disable optional providers, or choose `custom` with comma-separated `RENVVV_PROVIDER_URLS`. See [renvvv](https://miguelrodo.github.io/renvvv/) for compatibility and [the optional SATVI catalogue](https://github.com/SATVILab/r-binaries) for availability.

### Configuration and storage

At build time, the feature adds a marked block to `file.path(R.home(), "etc", "Renviron.site")`. It preserves the base file and uses these defaults only if each variable is unset after the preceding site settings:

| Variable | Default |
| --- | --- |
| `RENV_PATHS_CACHE` | `/renv/runtime/cache:/renv/cache` |
| `RENV_PATHS_ROOT` | `/renv/runtime/state` |
| `RENV_PATHS_LIBRARY_ROOT` | `/renv/runtime/library` |
| `RENV_PATHS_SANDBOX` | `/renv/runtime/sandbox` |
| `RENV_CONFIG_USER_ENVIRON` | `FALSE` |

Build provisioning uses `/renv/cache` and temporary state under `/renv/local`, independently of R startup files. It works with a staging copy of each input lockfile, not the input project's startup files. It installs the provisioner and CLI in the image and copies or generates cached lockfiles there. It does not prewarm project directories on the host. After provisioning, the baked cache is readable but not writable by non-root users.

At normal startup, `R` and `Rscript` read the site file and select a user environment file. `R_ENVIRON_USER` takes precedence, followed by the working directory's `.Renviron` and then the home `.Renviron`. Assignments in the selected file can override launcher and site settings. The feature defaults `RENV_CONFIG_USER_ENVIRON` to `FALSE` so renv respects R's selection of the home user file during activation. renv still reads its root and project environment files. Set `RENV_CONFIG_USER_ENVIRON=TRUE` to have renv read the home user environment file during activation as well. `--vanilla` bypasses R's startup files. `setRLibPaths=false` removes the inherited feature-owned site blocks and retains administrator settings and existing data.

Docker's default runtime directory belongs to the image's configured development user and lasts for the life of that container. To persist it across rebuilds, change the runtime UID, or use a read-only image, mount storage writable by the actual user at `/renv/runtime`. Do not mount over `/renv/cache`. Alternatively, configure the four `RENV_PATHS_*` values above with absolute paths to visible storage, retaining `:/renv/cache` in the cache list to use the build cache. Configure this once in devcontainer settings or the launcher's environment; no home or project file is required. A direct `RENV_PATHS_LIBRARY` overrides the library root.

Explicit provisioning writes package entries and locks to the cache, downloads/bootstrap state under the root, the sandbox, project libraries and staging, and tempfiles under R's temporary directory. The CLI defaults `PKG_CACHE_DIR` to the pak directory under the configured renv state. pak's persistent metadata and download cache uses that directory as well when `R_PKG_CACHE_DIR`, `R_USER_CACHE_DIR` and `XDG_CACHE_HOME` are unset. Restore preserves existing startup files and loads inactive projects inside its R process. It creates activation scaffolding in a workspace with neither a project profile nor an activation script. An explicit `renv-cache-init` may create or update project activation files and snapshot the lockfile. For restore/init, preflight reports renv's resolved paths (including the selected profile's lockfile and library), errors on inaccessible required state or library locations, and warns if the first installed-package cache is not writable.

Older workspaces are not migrated or deleted. To continue using an existing project library, keep its old `RENV_PATHS_LIBRARY_ROOT` and make its existing cache targets visible at the same paths. For ordinary R packages, retain the old library via `R_LIBS` or `R_LIBS_USER` if needed. Otherwise restore from the unchanged lockfile into a fresh library before retiring the old one. Use separate writable directories for incompatible images; keep mount paths stable across executions so package symlinks still resolve. If a custom renv cache layout is not present in the image, omit `/renv/cache` from that project's cache list.

### Dev Container lifecycle

The image configures R's cache and library paths. On the first R session in an existing project, the site's bootstrap helper can supply the source-checked baked renv archive and let the project's activation install that exact pin. Subsequent sessions use the installed pin. Packages already linked into the project library remain available across restarts and rebuilds with the same runtime mount.

Keep provisioning explicit so the editor can open while dependencies are incomplete. Run `renv-cache-restore --restore` from the project to restore exact versions, including cached packages, and request `--update` separately when you want an update. A development configuration can invoke the same explicit restore at a lifecycle stage it owns. A workspace without a lockfile can start R immediately and opt in to renv via `renv-cache-init`.

The full `renv-cache` CI lane runs `bash test/renv-cache-lifecycle/test.sh` with Docker and Dev Container CLI 0.89.0. It creates, reconnects to, stops and restarts, and rebuilds non-root workspaces with a warm library, an absent dependency, and no lockfile under Docker's `none` network. It checks the resolved hooks, exact pin, compiled cache hit, workspace and home startup files, and the status of an explicit restore with a missing dependency. The runner prints the results and keeps three files in its scratch directory.

- `timings.tsv` covers a build without Docker layer reuse, explicit offline restore, repeated starts and rebuilds. Build time includes system packages and network transfers. Docker can already have the base image. Setting `RENV_LIFECYCLE_BASE` permits layer reuse so a local image works without a registry pull.
- `image.txt` records the base, R and CLI versions, Docker image size and apparent bytes under `/renv/cache`.
- `cache.tsv` counts locked analysis packages linked to the image cache after each explicit restore scenario. It excludes the renv bootstrap. The warm project should have one hit and zero misses. The project with the deliberately unavailable package should have one hit and one miss.

A local run on R 4.4.3 with Dev Container CLI 0.91.0 took 72.8 s to build and 6.7 s to restore offline. The image occupied 2.50 GB and the cache 1.19 MB. Reopening the warm container took 0.58–1.31 s. This run used the pinned base's existing system packages with its Ubuntu mirror disabled after a mirror checksum error. The timings are examples and have no pass threshold.

In one local R 4.4.3 run, reconnecting to a running warm container took 0.70–1.05 s. A warm `Rscript` check took 2.28–2.97 s, including the CLI call, project activation and compiled-package checks. The same CLI check took 1.29–1.54 s in a workspace without a lockfile. The first R launch took 11.25 s with installation of the baked renv pin, and the explicit cached package restore took 5.68 s. Keep the lifecycle on image configuration alone and pay the pin bootstrap cost when a project first opens R.

To reproduce container behavior for a Codespace configuration, run its workspace locally with the same CLI and workspace settings. On plain Docker and Apptainer the same R startup files apply, and the immutable SIF lane below covers Apptainer activation.

### Immutable Apptainer images

Convert the feature-built OCI image without changing its contents: `apptainer build r.sif docker-daemon:local/renv-r:latest`. Run it as the regular user, without `--writable` or a writable overlay. Keep `/renv/cache` from the image. Provide writable storage for project libraries, downloads and the sandbox using either approach:

- **Visible scratch:** In a job or launch profile, create a private directory such as `runtime="$SCRATCH/renv-r"` and export `RENV_PATHS_CACHE="$runtime/cache:/renv/cache"`, `RENV_PATHS_ROOT="$runtime/state"`, `RENV_PATHS_LIBRARY_ROOT="$runtime/library"` and `RENV_PATHS_SANDBOX="$runtime/sandbox"`. This needs no feature-specific bind if the site already exposes that path. For `--cleanenv`, pass the values with `--env`/`--env-file` or export the corresponding `APPTAINERENV_RENV_PATHS_*` variables.
- **Stable bind:** In the launch profile for this image, set `APPTAINER_BINDPATH="$runtime:/renv/runtime"` for `apptainer exec --cleanenv r.sif ...`. No path environment overrides are needed. Use a different private backing directory for incompatible images and keep the container destination stable.

Neither approach requires a project or home `.Renviron`. If a user-authored file is read, its assignments still take precedence. Without writable storage, plain R can start; restore/init report unavailable state or libraries. With writable state and libraries but a read-only cache list, already-prewarmed packages can still be reused, but new installed entries will not persist in the image. Use an executable writable temporary directory for source compilation. The image and writable cache are distinct; use renv's normal cache handling rather than copying or modifying entries by hand.

**Fresh-project offline bootstrap:** A cache hit for analysis packages does not guarantee that an untouched project can activate offline. If the exact renv pin is missing from the project library and bootstrap storage, renv may try to download it before restoration starts. Bootstrap that pin while online or supply the exact version from a source available offline. Independent provisioning with `--dev-renv` does not install or replace the project's renv pin.

#### Manual or self-hosted integration lane

Run from the repository root on Linux as a non-root Docker user with Apptainer, FUSE and unprivileged user/mount/network namespaces. Use Dev Container CLI **0.89.0**, as in CI:

```bash
fixture=$(mktemp -d)
mkdir -p "$fixture/.devcontainer"
cp test/renv-cache-sif/{devcontainer.json,Dockerfile,renv.lock} "$fixture/.devcontainer/"
cp -R src/renv-cache "$fixture/.devcontainer/"
devcontainer build --workspace-folder "$fixture" --image-name local/renv-sif-test:latest
bash test/renv-cache-sif/test.sh local/renv-sif-test:latest
```

The runner converts the exact Docker image, then exercises native provisioning with a contained home and cache-aware pak with a bound home on visible scratch. Offline executions use their own network namespace. The checks load compiled `digest` and the `R.utils` dependency chain from the baked cache, install `assertthat` into writable storage online, and restore it offline from that storage into a fresh library. Native restore starts with an empty project library and uses the baked renv archive. The scratch lane activates the same exact pin in ordinary R and checks startup-file precedence in R, Rscript and the CLI. The runner checks cache links, project tool isolation, the exact renv pin, startup and lockfile hashes, and the SIF checksum. GitHub's standard hosted scenarios exercise Docker.

For a compute host with Apptainer, convert the fixture image on the Docker build host and transfer the SIF. Run from the same repository revision on the compute host with writable scratch and permission to create user and network namespaces.

```bash
# Docker build host
apptainer build renv-cache-fixture.sif docker-daemon:local/renv-sif-test:latest
# Compute host after copying the SIF to scratch
TMPDIR="$SCRATCH" bash test/renv-cache-sif/test.sh "$SCRATCH/renv-cache-fixture.sif"
```

A successful run ends with `Immutable SIF image hits and persistent runtime cache reuse verified.`

When the compute node’s public repository access is limited, the scratch pak lane can fetch the miss from a local HTTP repository. Prepare the fixture on a host with access to CRAN, then make it available on the compute host.

```bash
repo=$(mktemp -d "$SCRATCH/renv-sif-repo.XXXXXX")
mkdir -p "$repo/src/contrib"
curl -fL https://cloud.r-project.org/src/contrib/assertthat_0.2.1.tar.gz \
  -o "$repo/src/contrib/assertthat_0.2.1.tar.gz"
printf '%s  %s\n' 85cf7fcc4753a8c86da9a6f454e46c2a58ffc70c4f47cac4d3e3bcefda2a9e9f \
  "$repo/src/contrib/assertthat_0.2.1.tar.gz" | sha256sum -c -
Rscript --vanilla -e 'tools::write_PACKAGES(commandArgs(TRUE)[1L], type = "source")' "$repo/src/contrib"
python3 -m http.server 18080 --bind 127.0.0.1 --directory "$repo" &
server=$!
trap 'kill "$server"' EXIT
TMPDIR="$SCRATCH" RENV_SIF_MISS_REPOSITORY=http://127.0.0.1:18080 \
  bash test/renv-cache-sif/test.sh "$SCRATCH/renv-cache-fixture.sif"
```

### The `renv-cache-restore` CLI

### Cache coverage, exact restore and relaxed restore

Package provisioning is done by [renvvv](https://github.com/MiguelRodo/renvvv)'s
public APIs; the feature supplies the container lifecycle (image build, storage
layout, isolated build state, tool installation, tokens and CLI wrappers). The
staged restore, pak batch/partition/bisection with native fallback, relaxed
substitution, `skip_incompatible` publication policy, verification (version,
repository origin, dependency compatibility and provenance, namespace
loadability) and reporting are renvvv's; see `?renvvv::renvvv_restore`,
`?renvvv::renvvv_prewarm` and `?renvvv::provisioning_results`.

| Operation | renvvv call | What counts as success |
| --- | --- | --- |
| Image prewarming (`restore: true`, `update: false`) | `renvvv_prewarm(lockfile, backend, split_depth)` | Each locked identity is built in a disposable library, loaded and linked to the cache. Opposing dependency versions can both be cached; substitutes are reported. No library is published. |
| `renv-cache-restore` (or `--restore`) | `renvvv_restore(backend, details = TRUE)` | Every non-skipped record is exact in the project library. Non-exact installed packages are replaced (with backup and rollback). |
| `... --relaxed` | `renvvv_restore(relaxed = TRUE, backend = "pak")` | Usable same-repository alternatives are accepted and reported, never counted as exact; existing packages are never replaced. |
| `... --relaxed --skip-incompatible` | `skip_incompatible = TRUE` | Same builds and cache entries; absent cached candidates whose hard dependencies fail in the final library are not linked. |

Exit status (restore and `--update`): 0 when renvvv reports `complete`, 2 when
it is `partial` or `failed`, 1 for configuration or provisioning errors. With
`--restore --update`, the update's result decides the status. With
`--force-cache-version`, renvvv reports cached substitutions as `partial`
(not at the locked versions); the CLI exits 0 when they are the only deviations. The CLI prints a summary,
the cache and target-library totals and the non-exact packages as `pkg=state`.
Lockfiles outside renvvv's staged scope (for example GitHub or Bioconductor
records) use renvvv's standard restore; `--relaxed` then fails. Neither mode
rewrites the workspace lockfile or migrates its renv pin.

Backends: `usePak` (build) and `--pak` (runtime) select renvvv `backend = "auto"`:
pak only when the loaded renv keeps the renv cache under pak and pak >= 0.11.2,
otherwise native renv with the reason reported. An explicit project or user
opt-out (`RENV_CONFIG_PAK_ENABLED=FALSE`) is honoured. `pakRecovery` and
`--recover` select `backend = "pak"`, which fails instead of falling back.
`pakRecoverySplitDepth` and `--recover-split-depth` are renvvv's `split_depth`.

This feature also installs a built-in CLI tool, `renv-cache-restore`, which serves as a robust wrapper around `renvvv::renvvv_restore()`. It handles environment activation, ensures the correct version of `renv` is synced, and provides advanced cache-targeting capabilities.

When `Packages.renv.Version` is present in `renv.lock`, the CLI now stops if
that exact version cannot be installed or is not active after activation; it
does not fall back to the latest version. Runtime restores do not write
snapshots into the image's build-time lockfile directory.
Pin synchronization installs into the intended project library, never replacing
a shared or system renv installation. If the project library is empty and the
image already has the exact stable renv, the CLI copies it from the image.
Activation uses an existing `.Rprofile` as written and creates activation files
for a lockfile-only project. Activation errors are fatal. Each
restore/update process checks the loaded renv namespace, active project and
target library before and after provisioning, including the installed package
version and namespace path. The CLI disables renv's implicit startup
synchronization so explicit `renvvv` provisioning owns package restoration.
Restore keeps the lockfile repositories rather than replacing CRAN with
`renvvv`'s preferred binary mirror, which can miss older source archives.
This can be slower when packages need to be built from source. The update
step still uses `renvvv`'s default binary preference.
`--update` and `--restore --update` retain a lockfile's renv pin by excluding
renv from updates. Changing that pin requires a deliberate lockfile migration.
The post-provisioning checks report unexpected pin drift as an error; they
do not undo changes to installed packages.
Runtime commands do not snapshot or modify `_dependencies.R`; build-time
lockfile exports remain available through `renv-cache-copy-lockfile`.

### Image provisioning tools and offline activation

The build installs and checks `renv`, the pinned released `renvvv`,
`BiocManager`, `remotes`, `gitcreds`, `cli` and `jsonlite` in the normal
R site or system library. It uses the configured CRAN mirror's R-compatible
index to update stable renv, reuses a compatible stable image version when the
mirror offers no usable upgrade, and uses the tested CRAN archive of 1.3.1
when neither is available. The build reports the resolved paths and versions
from a fresh non-root R process. A missing required tool fails the build.

The build attempts to install pak for supported architectures even when native
is selected. Native remains the default and renvvv checks pak and renv's cache
capabilities on an explicit pak request. The opt-in development renv is built
with the released `renvvv_provisioner()` under
`/usr/local/share/renv-cache/provisioning`. The feature loads individual tool
namespaces during provisioning and leaves the site's library out of project
dependency resolution. Restore and update reuse the image tools. An older
project copy of renvvv stays installed while the feature uses its image copy.

Supplied lockfiles and their local profiles contribute exact CRAN renv source
archives to `/usr/local/share/renv-cache/bootstrap`. The build stores each
version once. A managed block in the image's `Rprofile.site` checks the
effective project's pin before ordinary activation. For a recognized CRAN
source it copies the matching archive to a private session directory and
points `RENV_BOOTSTRAP_TARBALL` there. Stock renv can consume that copy while
activating offline and the image archive stays available for subsequent
sessions. The source check resolves repository labels to URLs, including a
repository named `CRAN`. The lookup runs in a separate process to keep tool
namespaces out of the project session.

An explicit `RENV_BOOTSTRAP_TARBALL` setting and existing administrator
configuration take precedence. `--no-site-file` and `--vanilla` bypass the
site hook, and `setRLibPaths=false` removes it. If needed, select a disposable
copy of the exact archive using `RENV_BOOTSTRAP_TARBALL` when bypassing the
hook.

If a CRAN pin was absent from the build, the CLI copies a matching site
installation into the project library or retrieves the exact version online.
For a non-CRAN pin, restore requires a matching installation already in the
project library. The stock renv autoloader chooses a tarball by version alone,
so set `RENV_BOOTSTRAP_TARBALL` to an exact project-supplied archive before
using ordinary R for that pin. The site hook leaves those sources to the
project. For an unavailable CRAN pin, supply an exact archive or rebuild with
the relevant lockfile. The build reports unsupported or unavailable archives
by version.

renv requires BiocManager in the active library when activating a locked
Bioconductor release. For supplied Bioconductor lockfiles, the build saves
the Bioconductor release map and verifies each exact CRAN BiocManager pin
in its own versioned image directory. Some historical BiocManager records
use `RSPM` or `PPM` without declaring a repository by that name. The build
and CLI accept such a record only when the lockfile declares a recognized
public CRAN mirror and the remaining source fields agree. An explicit
repository mapping takes precedence. For a new source installation, the
Feature records the public HTTPS mirror in BiocManager's installed metadata
so that renvvv can verify it offline. Before activation, the restore CLI
links the required package into an empty slot in the project library. It
uses the site BiocManager when the lockfile leaves that tool unpinned. An
existing project copy is handled by the normal restore or update.
CRAN-only restores skip this preparation. Bioconductor packages still
follow the project lockfile and R version.

The CLI uses the baked release map for a Bioconductor project when the
environment does not already specify `BIOCONDUCTOR_CONFIG_FILE`. After
preparing a Bioconductor project with the CLI, ordinary R can activate it
offline with
`BIOCONDUCTOR_CONFIG_FILE=/usr/local/share/renv-cache/bootstrap/bioconductor-config.yaml`.
A cold ordinary R session needs the manager already in the project library
to honour an exact manager pin. Rebuild with the relevant lockfile to bake
a missing CRAN manager pin or newer Bioconductor release metadata.
The restore can report a partial result when a historical package lacks
verifiable source metadata, even when its exact installed version loads.

On R 4.4 or later, if the bootstrap and pinned renv versions are on opposite
sides of renv 1.1.0, ordinary restore requires an explicit `RENV_PATHS_PREFIX`
or `RENV_PATHS_PREFIX_AUTO` (for example, in the project's `.Renviron`). Set
it to match the existing library layout; use `RENV_PATHS_PREFIX_AUTO=FALSE`
for the old default without an OS prefix. Without an explicit setting, the
CLI stops before attempting pin installation or activation.

**Basic usage:**

```bash
# Restore the project in the current directory
renv-cache-restore

# Restore the analysis profile of a specific project
RENV_PROFILE=analysis renv-cache-restore --directory './my project'

# Update only, or restore and then update
renv-cache-restore --update
renv-cache-restore --restore --update
```

Exact restore uses native renv by default and can run offline when the pinned
renv and all required packages are available locally. If the active profile
has no lockfile, restore prints a warning and exits successfully without
changing the project. Use `renv-cache-init` to initialise that profile.

#### Forced Cache Usage

If you want to ensure the fastest possible initialization times without hitting external networks (like CRAN or Bioconductor), you can use the `--force-cache-version` flag.

```bash
renv-cache-restore -r -c
# or
renv-cache-restore --restore --force-cache-version
```

**How it works:** renvvv's `renvvv_restore(prefer_cache = TRUE)`: a locked version that is
in the cache is restored normally (linked from the cache); otherwise the newest
cached version of that package is installed; otherwise the package is restored
normally. The lockfile is not modified; substitutions are reported. Run
`renv::snapshot()` to record the results deliberately. This works with the
project's renv whatever its version (renvvv installs cached versions with
`renv::install("pkg@version")`).

**Other useful options:**
* `-u, --update`: Run `renvvv_update()` alongside or instead of a standard restore.
* `-e, --exclude <pkg1,pkg2>`: Temporarily skip specific packages during the restoration process.
* `-p, --pak`: Request pak for this restore/update (renvvv `backend = "auto"`).
  renvvv uses native renv, and reports why, if the loaded renv lacks
  installed-package cache support for pak (including release 1.3.1), pak
  0.11.2 or later is unavailable, or pak is disabled for the project.
* `--dev-renv`: Use the experimental provisioning renv installed by the
  `devProvisioningRenv` feature option for exact R package restores. It uses
  a copy of the lockfile and skips the project's renv package. Ordinary R
  sessions still use the project's activation script. This option does not
  run project startup code or provision Python and is incompatible with
  `--update` and `--force-cache-version`.

On R 4.4 or later, pins older than renv 1.1.0 must explicitly specify
`RENV_PATHS_PREFIX` or `RENV_PATHS_PREFIX_AUTO` so both renv versions use the
intended project library. For example, the matrix fixture uses
`RENV_PATHS_PREFIX_AUTO=TRUE` from project creation to match the image cache.
For an existing project, use the value that matches its current layout.

`usePak` controls image-build provisioning independently; it defaults to false.
`devProvisioningRenv` also defaults to false; it installs upstream renv commit
`f7cc5022e8d17558d9f4fa4840365e8339a11964` into a separate tooling library.
For example, build with both options enabled, then run
`renv-cache-restore --restore --dev-renv --pak`. Omit `--pak` to restore with
the same provisioning renv but without pak.

Older renv releases could install with pak without populating the installed
package cache. The development revision can restore cached lockfile packages
before calling pak. This cache-first behavior does not apply to `install()`
or `update()` before version resolution, and local directory/archive installs
are not cacheable. Selecting pak does not imply it runs on a cache hit.
The pak download cache is separate from the renv installed-package cache.
See #320 for broader platform, version and source coverage and #321/#326 for
pinned-version policy.

### The `renv-cache-init` CLI

Use `renv-cache-init` to initialise a project with no lockfile for its active
profile. If the profile already has a lockfile, init exits with an error and
points to `renv-cache-restore`.

**Basic usage:**

```bash
# Initialize the project in the current directory
renv-cache-init

# Initialise the analysis profile of another project
RENV_PROFILE=analysis renv-cache-init --directory './new project'
```

**How it works:** the command runs `renvvv::renvvv_init()` for the project,
without running the project's startup files, so the image's renvvv is used
without being added to the project. renvvv sets up a bare renv project if
there is no lockfile or `renv/activate.R` (copying the image's renv rather than
downloading one), installs the packages found by `renv::dependencies()` into
the project library (preferring the newest cached version of each, downloading
only on a cache miss) and snapshots the lockfile. Installation is best-effort:
check the warnings and the lockfile.

### The `renv-cache-copy-lockfile` CLI

This feature installs a built-in CLI tool, `renv-cache-copy-lockfile`, which allows you to easily copy the cached `renv.lock` files out of the internal cache and into your workspace.

By default, it copies the unified build snapshot to the active profile's
lockfile in your current project. An explicit path takes precedence over
profile resolution and can name any destination file.

**Basic usage:**

```bash
# Copy the unified lockfile into the current project's active profile
renv-cache-copy-lockfile

# Copy the unified lockfile to a specific project's analysis profile
RENV_PROFILE=analysis renv-cache-copy-lockfile --directory './my project'

# Copy the unified lockfile to a specific path
renv-cache-copy-lockfile ./my-project/renv.lock
```

- `--list`: Lists available snapshots, including the combined snapshot (`renv-cache-unified`) when present.
- `-p, --project <name>`: Copy a specific project's lockfile instead of the overall combined one (e.g., `-p M72_CITEseqHIVE_scRNAseq_Pipeline`).
- `--update`: If `update: true` was set in the feature options, prefer copying the updated lockfile over the originally restored one.
- `--overwrite`: Stage the snapshot beside the existing lockfile before atomically replacing it. The lockfile and its parent directory must be writable. When the destination is a symlink, its target is replaced and the link is preserved.

### How to Use This Feature

To cache your dependencies during the image build phase, the feature needs access to your lockfiles *before* the VS Code workspace is mounted.
You can provide these lockfiles using local directories, remote repositories, or a combination of both.

#### Method A: Using Local Lockfiles

If you have local `renv.lock` files, you must copy them into the image using a minimal Dockerfile so the feature can see them during the build.
First, organize your lockfiles in a `.devcontainer/renv/` directory (e.g., `.devcontainer/renv/project1/renv.lock`).
Next, create a `Dockerfile` in your `.devcontainer` folder that copies this directory into the feature's default internal path:

```dockerfile
FROM bioconductor/bioconductor_docker:RELEASE_3_21-r-4.5.2

# Copy lockfiles so the feature can process them during the build
COPY .devcontainer/renv /usr/local/share/renv-cache/lockfiles
```

Finally, reference this Dockerfile and the feature in your `devcontainer.json`:

```json
{
  "build": {
    "dockerfile": "Dockerfile",
    "context": ".."
  },
  "features": {
    "ghcr.io/MiguelRodo/DevContainerFeatures/renv-cache:1": {}
  }
}
```

#### Method B: Using Remote Repositories

If your dependencies are defined in remote GitHub repositories, you do not need a custom Dockerfile.
You can use a standard image and pass the repository targets directly to the feature via the `repositories` option:

```json
{
  "image": "bioconductor/bioconductor_docker:RELEASE_3_21-r-4.5.2",
  "features": {
    "ghcr.io/MiguelRodo/DevContainerFeatures/renv-cache:1": {
      "repositories": "MiguelRodo/projr@main"
    }
  }
}
```

By default, the feature assumes there is a standard `renv.lock` file located at the root of the cloned repository.

##### Targeting Branches and Profiles

Separate multiple repositories with commas. Append `@branch` to choose a
branch and `:profile` to select `renv/profiles/<profile>/renv.lock`.
For example, `owner/repo@main:analysis` looks for
`renv/profiles/analysis/renv.lock` on the `main` branch.

#### Final Step: Initialize Your Workspace

For a workspace with a lockfile, run `renv-cache-restore` against that lockfile.
For a new workspace that should adopt the combined build snapshot, copy it
first, then restore:

```bash
renv-cache-copy-lockfile
renv-cache-restore
```

## Package Restoration

This feature uses `renvvv::renvvv_restore()` for package restoration instead of the default `renv::restore()`.
This provides more robust restoration logic that continues past individual package failures, retries failed packages individually, and reports what couldn't be installed.
It also handles GitHub, CRAN, and Bioconductor packages while providing better error recovery.
Additionally, it supports skipping specific packages via the `pkgExclude` option.
The `renvvv` package is automatically installed during feature setup.

### Skipping Packages

You can exclude specific packages from being restored by using the `pkgExclude` option with a comma-separated list of package names:

```json
"features": {
    "ghcr.io/MiguelRodo/DevContainerFeatures/renv-cache:1": {
        "pkgExclude": "package1,package2,package3"
    }
}
```

This is useful when certain packages fail to install in your environment, you want to manually manage specific package versions, or some packages are simply not needed for your workflow.

### Unified Lockfile Control

By default, the feature intelligently decides whether to create a single, master `renv.lock` file based on how many environments you pass it. You can explicitly override this behavior using the `createUnifiedLockfile` option:

* `"auto"` (default): Tries to create the unified lockfile when you provide multiple input lockfiles or explicit packages via `pkg`.
* `"true"`: Requires a unified lockfile, even if you only provided a single project.
* `"false"`: Disables unified lockfile generation entirely. 

If disabled, the `renv-cache-copy-lockfile` CLI tool will automatically default to serving the lockfile of your single cached project.

The combined build calls `renvvv::renvvv_unify()`. Input subdirectories are processed in sorted order, and the last lockfile takes precedence when the same package is requested in several inputs. Explicit `pkg` entries add packages that the inputs do not already request. Combined updates and extra installs use repositories from the input locks, with `cranMirror` as the fallback when none are recorded. Independent prewarming still uses `cranMirror` for explicit requests, including versions that differ from a selected input. The restore snapshot records the usable combined library before updates. With `update: true`, the feature writes a separate updated snapshot and attempts eligible packages across every input and explicit extra. The two snapshots can be exported with `renv-cache-copy-lockfile`, using `--update` to select the updated one.

Unification keeps the original input lockfiles and their renv pins. As with individual prewarming, `pkgExclude` strips excluded packages and their dependents from the image's copied input lockfiles. The combined build reports package failures and stops if it cannot write a requested snapshot. In `auto` mode, Python sections, local or project-relative package sources, and conflicting recorded Bioconductor releases cause a warning and skip the unified snapshot and its cache purge. Individual prewarming still runs. With `createUnifiedLockfile: "true"`, these input incompatibilities stop the build.

### Cache Size Optimization (Purging)

When combining multiple projects with conflicting package versions, or heavily using the `pkgExclude` option to strip out certain dependencies, the global `renv` cache inside the Docker image can become bloated with unused package versions.

To minimize the size of your final Docker image, you can enable post-unification purging:

```json
"features": {
    "ghcr.io/MiguelRodo/DevContainerFeatures/renv-cache:1": {
        "purgePostUnification": "keep-one"
    }
}
```

> Note on purging strategies:
> * `"keep-one"`: Retains only the updated package versions (if `update` is `true`) or the originally restored versions (if `update` is `false`).
> * `"keep-both"`: Safely retains both the original and updated versions of the packages in the cache. 
> * `"none"`: Disables purging entirely. The default.
>
> Purging uses `renvvv::renvvv_cache_purge()`: every cache entry whose
> `package@version` is not in the selected unified lockfile(s) is removed, except
> the provisioning tools (renv, renvvv, remotes, cli, jsonlite, yaml, pak).
> If the selected unified snapshots contain no package records, the feature
> skips purging and keeps the cache.
> If a selected unified lockfile is missing or unreadable, renvvv stops before
> deleting anything and the build fails.



## Provisioning audit

The following describes the current implementation, not a guarantee of an
exact or complete restore. Individual package failures may be recoverable;
configuration and bootstrap errors should not be treated as package failures.

| Path | Backend and error policy |
| --- | --- |
| Build bootstrap | `scripts/bootstrap.R` installs and verifies the selected renvvv release archive and the other image tools. Runtime provisioning reuses the baked namespaces or a compatible project copy. |
| Build, per lockfile | `renvvv_prewarm` (restore only), `renvvv_update` or `renvvv_restore_and_update`, all with `backend`; an uncaught R error stops the build. Exclusions are recursively removed from the copied lockfile first. |
| Build, explicit `pkg` prewarming | `renvvv_install`; the surrounding `try()` currently also suppresses unexpected errors. Explicit packages are not filtered by the lockfile exclusion step. |
| Build, unified project | `renvvv_unify` handles the ordered inputs and explicit packages, and optionally writes a separate updated snapshot. `purgePostUnification` uses `renvvv_cache_purge()` with the selected unified snapshots, keeping the provisioning tools. |
| Post-create/start | No lifecycle hook writes R configuration or provisions packages. |
| renvvv version | Every run that calls renvvv checks the floor in `pak.R` (`renv_cache_renvvv[["minimum"]]`, 0.9.0). Provisioning uses the image copy when the project only has an older version. |
| `renv-cache-restore` | The ordinary path verifies activation and the project renv pin before and after provisioning. It loads the preinstalled tools and can bootstrap exact project pins from baked archives. The opt-in `--dev-renv` path uses the separate provisioning renv and a scratch lockfile. Activation and uncaught provisioning errors are fatal. |
| `renv-cache-init` | `renvvv_init(details = TRUE)` from outside the project session. Exit status 0 when renvvv reports `complete`, 2 when package installation or the requested snapshot did not fully succeed (`partial`/`failed`), 1 for errors. |
| `renv-cache-copy-lockfile` | Copies a selected build snapshot; it does not provision packages. |

Ordinary restore delegates the exact-restore checks to renvvv and derives its
exit status from renvvv's `status`. CLI restore preserves the lockfile
repositories rather than preferring a binary mirror. Pak behavior and broader
older-R compatibility are tracked in #320 and #321.

In the earlier 0.5.1 compatibility run on R 4.4.3, root and `rstudio` both saw global renv 1.3.1
and renvvv 0.5.1. After a fresh non-root project activation, renv 1.3.1 was
loaded from the project library and global renvvv was not visible. This does
not establish visibility or compatibility on older R, other images, or
retained project libraries.

Cache selection for `renv-cache-init` and `--force-cache-version` is renvvv's
(`prefer_cache`); the feature no longer scans the cache or rewrites lockfiles
itself.

## GitHub Token Management

### Build-Time Token Override (`overrideTokensAtInstall`)

During the image build phase, `renv-cache` temporarily overrides GitHub authentication tokens so that `renv` package installation can authenticate with GitHub. This is controlled by the `overrideTokensAtInstall` option (default: `true`).

**What it does:**

1. Saves the current values of `GITHUB_TOKEN` and `GITHUB_PAT`
2. Sets `GITHUB_PAT` from the best available token (priority: `GITHUB_PAT` > `GH_TOKEN` > `GITHUB_TOKEN`) if not already set
3. Overrides `GITHUB_TOKEN` with the most permissive token available (priority: `GITHUB_PAT` > `GH_TOKEN`) so R tools find it first
4. Runs the renv package restore/install
5. Resets `GITHUB_TOKEN` and `GITHUB_PAT` to their original values (or unsets them if they were not set before)

This is a simple, blunt approach: it applies only during the feature install step and has no persistent effect on the container.

**To opt out:**

```json
{
  "features": {
    "ghcr.io/MiguelRodo/DevContainerFeatures/renv-cache:1": {
      "overrideTokensAtInstall": false
    }
  }
}
```

### Session-Time Token Management

If you also want GitHub token elevation on every shell startup (e.g., for interactive R sessions), use the companion `github-tokens` feature:

```json
{
  "features": {
    "ghcr.io/MiguelRodo/DevContainerFeatures/renv-cache:1": {},
    "ghcr.io/MiguelRodo/DevContainerFeatures/github-tokens:1": {}
  }
}
```

## Acknowledgments

This project incorporates code from [AwesomeProject](https://github.com/rocker-org/devcontainer-features), which is licensed under the MIT License.

## Integration test coverage

### Compatibility evidence and boundaries

These are observed configurations, not a promise of compatibility with all
R, OS, Bioconductor, or renv releases:

| Image and digest | OS / architecture | R / Bioconductor | Feature | Observed coverage |
| --- | --- | --- | --- | --- |
| `rocker/r-ver:4.0.0@sha256:b535e8fa40eb474914d9c7fd73263b28a5c8c239ca88b53982b839055c087be8` | Ubuntu 20.04 / amd64 | 4.0.0 / not installed | 1.15.7 | Build bootstrap: renv 1.3.1, renvvv 0.5.1. Runtime: renv 1.0.0, native package restore and cache reuse as a non-root user. |
| `ghcr.io/rocker-org/devcontainer/r-ver:4.4@sha256:4e73f112147c9befd417b926e988a68f47128eb0827c582189e7eff1cc86d72f` | Ubuntu 24.04 / amd64 | 4.4.3 / not installed | 1.15.6 | Existing native `renv-cache-restore` scenario: renv 1.3.1, renvvv 0.5.1; runtime download and offline cache reuse. It exercises native renv, not the CLI. |
| `ghcr.io/rocker-org/devcontainer/r-ver:4.4@sha256:4e73f112147c9befd417b926e988a68f47128eb0827c582189e7eff1cc86d72f` | Ubuntu 24.04 / amd64 | 4.4.3 / not installed | 1.16.0 to 1.17.0 | With project renv 1.0.3, ordinary R, Rscript and the exact restore CLI reuse the same compiled package after an offline rebuild with the workspace and writable cache mounted. |
| `rocker/r-ver:4.6.2@sha256:b344cf44c8cfb787d9e091cb88a9694fbc771e7600edaa7b545030babfc05bf3` | Ubuntu 26.04 / amd64 | 4.6.2 / not installed | 1.17.0 | The same workspace activates renv 1.0.3 in a separate library. A local source restore creates an R 4.6 build and subsequent offline reuse preserves both R versions' caches. |

Run the [retained-workspace regression](../../test/renv-cache-rebuild/README.md)
with `bash test/renv-cache-rebuild/test.sh`. It uses real Docker devcontainer
rebuilds with the runtime network disabled and keeps the mounted workspace and
cache intact. It checks the compiled package, lockfile and startup files on both
R versions and again after rebuilding on the original R version (#319, #321).
The versions in the table record the original validation. The regression starts
with released 1.16.0 and uses the checked-out feature for each rebuild.

R 4.0.0 is the oldest configuration exercised here. Ubuntu 20.04 requires
appropriate security maintenance; this test is not a recommendation to deploy
an unmaintained base. R 3.x is out of scope. The pinned renv 1.0.0 corresponds
to [an existing project lockfile](https://github.com/MiguelRodo/Dem23RodoSTA2005SIntroduction/blob/d47bc7a24c0b9fed2fa4a79687be910b98be75a3/renv.lock);
the R 4.0 fixture itself is synthetic. The current
[devcontainers base](https://github.com/MiguelRodo/devcontainers/blob/34f5bb1d3cda55f03b726fe5e0d4b6ad37768e21/.devcontainer/Dockerfile)
uses Bioconductor 3.23, but that image and intermediate R releases have not
been verified in this matrix.

Run the bounded older-R smoke test with:

```bash
devcontainer features test --global-scenarios-only . --filter renv-cache-r40
```

The test needs network access for bootstrap and the initial package download;
its offline step blocks repositories and proxies rather than isolating the
network namespace. It does not establish image-time prewarming, an offline CLI
bootstrap, retained-volume rebuilds, profile handling, or cache isolation
across different OS/R versions. Pak combinations are tracked separately in
#320; cache preference is not a substitute for exact restoration and is
subject to the upstream renvvv API investigation.

An already-built image retains its originally installed CLI. To obtain the
newer feature, rebuild the devcontainer with the desired feature version;
back up the workspace, lockfile and persistent library/cache mounts first.
If the pinned renv version or its dependencies cannot be installed, retain
the lockfile and use the original compatible image, or deliberately migrate
the project after validating it. Do not silently upgrade renv to make a
restore appear successful.

From the repository root, run:

```bash
devcontainer features test --global-scenarios-only . --filter renv-cache-restore
```

The scenario builds the feature, downloads `jsonlite` 1.8.8 at runtime, removes
it from the actual project library, and restores it with repositories
unavailable and HTTP proxies set to reject connections. It checks the version,
cache link, loadability, and unchanged lockfile. The initial download and
feature bootstrap still need external services; the proxy check is not a
network-namespace isolation test.

### Native prewarming and recovery

Use Docker, Python 3 and Dev Container CLI 0.89.0 from the repository root.
The full Linux feature job runs these checks alongside the lifecycle and
retained-workspace tests.

```bash
bash test/renv-cache-native/test.sh
devcontainer features test --global-scenarios-only . --filter renv-cache
```

The native build requests `fixture/public@term:course`. A local stand-in
answers the exact GitHub Contents API request for the branch and profile.
The image builds real source packages from a local repository. One package
fails compilation, another is unavailable and its dependant is blocked.
Two independent packages must survive. The non-root runtime has no network
or access to the source repository. It must load both packages from
`/renv/cache`, report the other three by name, exit with status 2 and
preserve the lockfile. A fatal configuration error returns status 1.

The test inspects saved image layer paths and lockfiles for an excluded
synthetic package and two levels of dependants. The feature downloads and
filters the remote input during the same build step. A file copied into an
earlier Docker layer remains there. Remove private records before copying
a lockfile into the build context. The test uses no private sources or
credentials and does not check live GitHub availability, API limits or
authentication. Image bootstrap still requires network access.

A second build sets `restore: false`, `update: true` and a local `cranMirror`.
It must cache the newer compiled package without changing the input pin.
For per-project updates, including restore followed by update, a custom
`cranMirror` takes precedence over renvvv's Linux binary mirror preference.
The default CRAN URL retains the existing binary preference.

The global scenarios cover copied and combined lockfiles, explicit extra
packages, restore with update, cache purging, profile init, exact and relaxed
restores, and pak recovery. The lifecycle check separately times ordinary R
startup and explicit restore. An offline restore can retry repository metadata
even when it ultimately links all requested packages from the cache.


---

_Note: This file was auto-generated from the [devcontainer-feature.json](https://github.com/MiguelRodo/DevContainerFeatures/blob/main//tmp/renvvv-016-1043/dcf-docgen/src/renv-cache/devcontainer-feature.json).  Add additional notes to a `NOTES.md`._
