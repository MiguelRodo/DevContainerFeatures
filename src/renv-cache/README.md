
# renv cache (renv-cache)

Configure R with renv cache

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
| createUnifiedLockfile | Whether to create a single unified `renv.lock` file combining dependencies. 'auto' creates it only if multiple lockfiles or explicit packages are provided. 'true' always creates it. 'false' skips creation. | string | auto |
| purgePostUnification | Determines which package versions to keep when purging the global cache to save disk space (if a unified lockfile is created). 'none' disables purging. 'keep-one' retains the update-based lockfile packages if `update` is true and the restore-based lockfile otherwise. 'keep-both' retains both. If no unified lockfile is create, this option is ignored. | string | none |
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

## renv Global Cache Configuration

This feature configures the container to use renv's global package cache, which allows packages to be installed once during the image build and reused when the container runs.
This significantly speeds up container rebuilds by avoiding repeated package downloads and installations.

### Configuration and storage

At build time, the feature adds a marked block to `file.path(R.home(), "etc", "Renviron.site")`. It preserves the base file and uses these defaults only if each variable is unset after the preceding site settings:

| Variable | Default |
| --- | --- |
| `RENV_PATHS_CACHE` | `/renv/runtime/cache:/renv/cache` |
| `RENV_PATHS_ROOT` | `/renv/runtime/state` |
| `RENV_PATHS_LIBRARY_ROOT` | `/renv/runtime/library` |
| `RENV_PATHS_SANDBOX` | `/renv/runtime/sandbox` |

Build provisioning uses `/renv/cache` and temporary state under `/renv/local`, independently of R startup files. It works with a staging copy of each input lockfile, not the input project's startup files. It installs the provisioner and CLI in the image and copies or generates cached lockfiles there. It does not prewarm project directories on the host. After provisioning, the baked cache is readable but not writable by non-root users.

At normal R startup, `R` and `Rscript` read the site file and then **one** user environment file: `R_ENVIRON_USER` if set, otherwise the current directory's `.Renviron` before the home `.Renviron`. The selected file can override site or launch settings; an unrelated project file does not hide settings exported by the launcher. renv activation can additionally reread environment files, including the home file unless `RENV_CONFIG_USER_ENVIRON=FALSE`. `--vanilla` bypasses R's startup files. The feature does not set `R_LIBS*` or rewrite startup files at runtime. `setRLibPaths=false` removes any inherited feature-owned site block and skips feature-owned cache and state configuration; it does not delete inherited data or administrator settings.

Docker's default runtime directory belongs to the image's configured development user and lasts for the life of that container. To persist it across rebuilds, change the runtime UID, or use a read-only image, mount storage writable by the actual user at `/renv/runtime`. Do not mount over `/renv/cache`. Alternatively, configure the four `RENV_PATHS_*` values above with absolute paths to visible storage, retaining `:/renv/cache` in the cache list to use the build cache. Configure this once in devcontainer settings or the launcher's environment; no home or project file is required. A direct `RENV_PATHS_LIBRARY` overrides the library root.

Explicit provisioning writes package entries and locks to the cache, downloads/bootstrap state under the root, the sandbox, project libraries and staging, and tempfiles under R's temporary directory. When the CLI selects pak and no `PKG_CACHE_DIR` is set, its download cache lives under the configured renv state. An explicit `renv-cache-init` may create or update project activation files and snapshot the lockfile; that is separate from startup configuration. For restore/init, preflight reports renv's resolved paths (including the selected profile's lockfile and library), errors on inaccessible required state or library locations, and warns if the first installed-package cache is not writable.

Older workspaces are not migrated or deleted. To continue using an existing project library, keep its old `RENV_PATHS_LIBRARY_ROOT` and make its existing cache targets visible at the same paths. For ordinary R packages, retain the old library via `R_LIBS` or `R_LIBS_USER` if needed. Otherwise restore from the unchanged lockfile into a fresh library before retiring the old one. Use separate writable directories for incompatible images; keep mount paths stable across executions so package symlinks still resolve. If a custom renv cache layout is not present in the image, omit `/renv/cache` from that project's cache list.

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

The runner converts that exact Docker image. It verifies that build prewarming ignores conflicting startup files, then tests both storage patterns outside `/workspaces`: a contained home with native provisioning, and a bound home with actual cache-aware pak provisioning. Offline executions use their own network namespace. The checks load compiled `digest` and the `R.utils` dependency chain from the image, then install `assertthat` and restore it offline from persistent storage in a fresh library with only the project's renv pin seeded. The runner checks cache links, the project pin and file hashes, and the SIF checksum. This is separate from the standard hosted Docker scenarios; a passing Docker lane does not establish SIF support.

### The `renv-cache-restore` CLI

### Cache coverage, exact restore and relaxed restore

| Operation | What counts as success |
| --- | --- |
| Image prewarming | A requested identity is built, loaded in a disposable library, and linked to the global cache. Different libraries can verify opposing dependency versions. Substitutes are reported separately. |
| `renv-cache-restore --restore` | Restore the locked records using the selected backend (native by default). A missing pin or an incompatible project is not a successful exact restore. |
| `renv-cache-restore --restore --relaxed` | Prefer usable same-repository cache entries, exact first. Keep existing installations; try changed dependency versions in isolation, then publish only absent packages. Installed but incompatible packages are reported, not counted as usable. Requires an image with `devProvisioningRenv` and compatible pak. |
| `... --relaxed --skip-incompatible` | Same builds, cache entries and compatible substitutions, but an absent cached package is not linked if its transitive hard dependencies fail in the final library. Pre-existing packages are never removed. Skipped candidates are reported separately from missing identities. |

The final report for `--recover`/`--relaxed` inspects the project library, not a
staging library. It keeps four measures apart: same-origin cache entries (not
verified builds), installed versions, dependency compatibility (`Depends`,
`Imports`, `LinkingTo`, transitively, against what is actually installed) and
namespace loadability. A `LinkingTo` mismatch can still load. Load probes run
only when the package and every resolved non-base dependency come from the
locked origin; otherwise loadability is `unverified`, not `unloadable`.
Dependency provenance is reported separately (`dependency-origins`), so a
known version conflict cannot mask an unverified dependency origin.

`renv-cache-restore --restore --pak --dev-renv --recover` tries a full
cache-aware pak restore. After a solver failure it checks pak's public
repository metadata for hard requirements that contradict a pin, then retries
the unaffected requests together. If metadata is unavailable or inconclusive,
it bisects the unresolved package list instead.
Every batch includes the full locked dependency closure of its requests;
packages can retry separately even if they share a dependency. Each branch
can split up to three times (at most eight leaf batches). Remaining packages
fall back to native renv. Set
`--recover-split-depth` at runtime or `pakRecoverySplitDepth` at build time to
lower the limit; `0` goes straight from the full batch to native fallback.
The feature checks recorded repository
URLs, locked versions, and hard dependency version constraints (including
`LinkingTo`), then loads staged packages in fresh R sessions. It publishes
only absent packages, dependencies first, and rolls back additions from an
attempt if a move or link fails. It does not change the original lockfile
or analysis project's renv pin. Status 2 means the project is partial;
unexpected provisioning errors fail rather than trigger more retries.
A locked `pak` is a project package, not a request to replace the provisioning
tool. Native renv restores that record and its consumers separately; unrelated
pak batches still use the provisioner's pak.

For cache-enabled, single-repository lockfiles with compatible renv, image
prewarming uses the selected backend automatically. One inconsistent lock can
warm both sides. After exact attempts, pak can propose a different closure for
an unresolved root. An equality constraint can name an archive in the **same**
repository. Native-only builds try a bounded candidate from that repository's
index, not a second solver. The requested root version is preferred; a substitute
gets its own real cache identity, never the original hash. The unified snapshot
describes one library, not the cache inventory. `pakRecovery: true` **requires**
the cache-aware pak path instead of allowing legacy provisioning.

Relaxed runtime restore uses the same disposable attempts, with native fallback.
A failed pak request can retry after native warms a previously missing planned
variant. Verified cache entries are linked without replacing working packages.
Exit 0 still means exact and usable; exit 2 includes substitutions, incompatible
installs, and missing identities. A lock may therefore reach 100% installed and
still exit 2. Neither mode rewrites the workspace lockfile or migrates its renv.

Relaxation is restricted to repository records from one named origin and their
locked package identities. It does not opt remote sources, exclusions, cache
purging or updates into a new policy. Legacy complex-source builds, explicit
`pkg` installs and older renv without the required public APIs retain their
previous installer. For explicit `pkg`, the installer uses `cranMirror` as
configured rather than silently replacing it with a binary repository. To
use a binary repository, specify that same origin in the lockfile and feature.
Update/restore-and-update are a separate phase with
[MiguelRodo/renvvv#65](https://github.com/MiguelRodo/renvvv/issues/65) and
[MiguelRodo/renvvv#66](https://github.com/MiguelRodo/renvvv/issues/66);
`--relaxed --update` is rejected. See the [comparison](../../test/renv-cache/README.md)
for the upstream reporting and isolated-launcher boundary.

This feature also installs a built-in CLI tool, `renv-cache-restore`, which serves as a robust wrapper around `renvvv::renvvv_restore()`. It handles environment activation, ensures the correct version of `renv` is synced, and provides advanced cache-targeting capabilities.

When `Packages.renv.Version` is present in `renv.lock`, the CLI now stops if
that exact version cannot be installed or is not active after activation; it
does not fall back to the latest version. Runtime restores do not write
snapshots into the image's build-time lockfile directory.
Pin synchronization installs into the intended project library, never replacing
a shared or system renv installation. Activation errors are fatal; each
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
Forced-cache restores use a unique checked lockfile backup and restore it on R
errors; abrupt process or container termination cannot guarantee cleanup.

On R 4.4 or later, if the bootstrap and pinned renv versions are on opposite
sides of renv 1.1.0, ordinary restore requires an explicit `RENV_PATHS_PREFIX`
or `RENV_PATHS_PREFIX_AUTO` (for example, in the project's `.Renviron`). Set
it to match the existing library layout; use `RENV_PATHS_PREFIX_AUTO=FALSE`
for the old default without an OS prefix. Without an explicit setting, the
CLI stops before attempting pin installation or activation.

**Basic usage:**

```bash
# Restore the project in the current directory
renv-cache-restore --restore

# Restore a project in a specific directory
renv-cache-restore --restore -d ./my-project
```

#### Forced Cache Usage

If you want to ensure the fastest possible initialization times without hitting external networks (like CRAN or Bioconductor), you can use the `--force-cache-version` flag.

```bash
renv-cache-restore -r -c
# or
renv-cache-restore --restore --force-cache-version
```

**How it works:** The CLI checks the global cache for eligible packages whose
exact version is missing. It backs up `renv.lock` before temporarily substituting
the highest available cached version and hash. It never substitutes renv itself.
The original lockfile is restored on normal completion or a catchable R error.
Run `renv::snapshot()` to record the results deliberately.

*(Note: This forced cache override ignores GitHub, Git, and Local package sources).*

**Other useful options:**
* `-u, --update`: Run `renvvv_update()` alongside or instead of a standard restore.
* `-e, --exclude <pkg1,pkg2>`: Temporarily skip specific packages during the restoration process.
* `-p, --pak`: Request pak for this restore/update. The command falls back to
  native renv if the selected renv lacks installed-package cache support for
  pak (including release 1.3.1), or if a compatible pak is unavailable. It
  does not rehash the shared cache, which can break other projects' links.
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

If you are starting a brand new project, or migrating an existing project that doesn't have an `renv.lock` file yet, you can use the `renv-cache-init` tool to bootstrap your environment end-to-end.

**Basic usage:**

```bash
# Initialize the project in the current directory
renv-cache-init

# Initialize a project in a specific directory
renv-cache-init -d ./my-new-project
```

**How it works:**
Instead of blindly downloading the latest packages from CRAN, this script acts as a "Cache-First Bootstrapper":

1. **Scaffolds Infrastructure:** It automatically sets up the basic `renv` infrastructure (`renv/activate.R`, `.Rprofile`) if it isn't already present.
2. **Scans Dependencies:** It uses `renv::dependencies()` to discover exactly which packages your project depends on.
3. **Cross-References the Cache:** It matches the list of discovered packages against the container's global package cache.
4. **Prioritizes Cached Versions:** If a required package is found inside the cache, it explicitly installs that specific cached version to save time and bandwidth. If a package is completely missing from the cache, it gracefully falls back to downloading and installing the latest available version from CRAN or Bioconductor.
5. **Locks the Environment:** Once the local project library is fully populated, it triggers a fresh `renv::snapshot()` to generate an up-to-date `renv.lock` file for your workspace.

### The `renv-cache-copy-lockfile` CLI

This feature installs a built-in CLI tool, `renv-cache-copy-lockfile`, which allows you to easily copy the cached `renv.lock` files out of the internal cache and into your workspace.

By default, it copies the unified, combined lockfile (containing all dependencies from all projects and repos) to your current directory.

**Basic usage:**

```bash
# Copy the unified lockfile to your current directory
renv-cache-copy-lockfile

# Copy the unified lockfile to a specific path
renv-cache-copy-lockfile ./my-project/renv.lock
```

- `--list`: Lists all available cached projects (including the default `renv-cache-overall` combined lockfile and any specific remote repos/local subdirectories) and whether they have updated versions available.
- `-p, --project <name>`: Copy a specific project's lockfile instead of the overall combined one (e.g., `-p M72_CITEseqHIVE_scRNAseq_Pipeline`).
- `--update`: If `update: true` was set in the feature options, prefer copying the updated lockfile over the originally restored one.
- `--overwrite`: Overwrite the destination file if it already exists.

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
    "dockerfile": "Dockerfile"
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
      "repositories": "MiguelRodo/projr@main,MiguelRodo/renvvv"
    }
  }
}
```

By default, the feature assumes there is a standard `renv.lock` file located at the root of the cloned repository.

##### Targeting Branches and Profiles

You can target specific branches or `renv` profiles within your remote repositories using the syntax `user/repo@branch:profile`.
If you append `@branch` (e.g., `MiguelRodo/projr@v2`), the feature will clone that specific branch instead of the default branch.
If you append `:profile` (e.g., `MiguelRodo/projr:dev`), the feature will restore using that specific `renv` profile, expecting the lockfile to be located at `renv/profiles/<profile>/renv.lock`.
You can combine both options using the full syntax (e.g., `MiguelRodo/projr@main:dev`).

#### Final Step: Initialize Your Workspace

Once the container finishes building and starts, your dependencies are securely cached inside the image.
To activate them in your current workspace, run the copy command to extract the pre-warmed, unified lockfile and restore the project:

```bash
renv-cache-copy-lockfile
Rscript -e "renv::restore()"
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

* `"auto"` (default): Creates the unified lockfile *only* if multiple sources (e.g., multiple lockfiles across local subdirectories or remotes) or explicit packages via `pkg` are provided.
* `"true"`: Always creates a unified lockfile, even if you only provided a single project.
* `"false"`: Disables unified lockfile generation entirely. 

If disabled, the `renv-cache-copy-lockfile` CLI tool will automatically default to serving the lockfile of your single cached project.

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



## Provisioning audit

The following describes the current implementation, not a guarantee of an
exact or complete restore. Individual package failures may be recoverable;
configuration and bootstrap errors should not be treated as package failures.

| Path | Backend and error policy |
| --- | --- |
| Build bootstrap | Global and build-local bootstrap use the published renvvv 0.7.0 archive. The build fails if that version cannot be loaded. Runtime bootstrap preserves an existing project provisioner. |
| Build, per lockfile | `renvvv_restore`, `renvvv_update`, or `renvvv_restore_and_update`; an uncaught R error stops the build. Exclusions are recursively removed from the copied lockfile first. |
| Build, explicit `pkg` | `renvvv_install`; the surrounding `try()` currently also suppresses unexpected errors. Explicit packages are not filtered by the lockfile exclusion step. |
| Build, unified project | Each lockfile uses `renvvv_restore(clean = FALSE)`, explicit packages use `renvvv_install`, optional update uses `renvvv_update`, and `renv::snapshot` writes the unified snapshots. Explicit-install errors are currently wrapped in `try()`. |
| Post-create/start | No lifecycle hook writes R configuration or provisions packages. |
| `renv-cache-restore` | The ordinary path verifies activation and the project renv pin before and after provisioning, and installs the same published archive if renvvv is missing. The opt-in `--dev-renv` path uses the separate provisioning renv and a scratch lockfile. Activation and uncaught provisioning errors are fatal; auxiliary package installation can still warn. No runtime snapshots are written. |
| `renv-cache-init` | Uses `renv::init`, fatal `renv::dependencies(progress = FALSE, errors = "fatal")`, cache-version scanning, `renvvv_install`, then `renv::snapshot`. Dependency-discovery and provisioning errors stop the command; individual package failures are handled by renvvv. A snapshot of a partial environment is not proof of reproducibility. |
| `renv-cache-copy-lockfile` | Copies a selected build snapshot; it does not provision packages. |

Ordinary restore uses renvvv's independent retries and its 0.7.0 `details=TRUE`
report when available. It checks the actual target library, not just the
reported status. Unpinned install fallback is confined to a disposable
library. A project's older renvvv can still run without the details argument.
For exact restoration, use the project's pinned renv and `renv::restore()`
with the unchanged lockfile, then verify the installed versions and status.
CLI restore preserves the lockfile repositories rather than preferring a
binary mirror. Pak behavior and broader older-R compatibility are tracked in
#320 and #321.

In the earlier 0.5.1 compatibility run on R 4.4.3, root and `rstudio` both saw global renv 1.3.1
and renvvv 0.5.1. After a fresh non-root project activation, renv 1.3.1 was
loaded from the project library and global renvvv was not visible. This does
not establish visibility or compatibility on older R, other images, or
retained project libraries.

The feature duplicates cache selection in `renv-cache-init` and
`--force-cache-version`. The latter keeps an exact cached version when found,
otherwise selects the newest cached version for repository packages only; it
does not override GitHub, Git, or local sources. It temporarily rewrites the
workspace lockfile and therefore is not safe to treat as an exact restore or
interruption-safe. Cache misses use the usual installation path. Migration to
an upstream cache-preference API is deferred until
[renvvv#62](https://github.com/MiguelRodo/renvvv/pull/62) is merged and
released; its proposed source and version semantics differ. See also
[renvvv#53](https://github.com/MiguelRodo/renvvv/issues/53) and
[DevContainerFeatures#62](https://github.com/MiguelRodo/DevContainerFeatures/issues/62).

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

This PR is a partial contribution to #319; it does **not** establish image-time
prewarming, user-facing command or lifecycle-hook behavior, non-root
provisioning, failure recovery, cache misses, alternative versions,
retained-workspace rebuilds, exclusions, or purge/unification behavior. Keep
#319 open until those behaviours have focused coverage.

One prewarming failure can be reproduced by configuring the scenario with
`pkg: "jsonlite@1.8.8"`, `createUnifiedLockfile: "false"`, and
`installSystemRequirements: false`, then running the command above with
`miguelrodo.r-universe.dev` unavailable. In the observed run, project-local
`renvvv` installation failed, the explicit package installation reported
`there is no package called 'renvvv'`, and the feature build still succeeded
without warming `jsonlite`. The subsequent runtime restore also encountered a
permissions error under `/renv/local/source/repository` after the container
user ID changed. Track the bootstrap and independent-package failure cases
with #322. Add acceptance coverage proving the requested package is either
cached or reported as failed (never silently skipped), and that a deliberately
failing package does not prevent independent packages from being installed
and reported.

Separately, running `renv-cache-restore -r` as the image's `rstudio` user on a
fresh project with an empty lockfile in a `docker run --network none` container
failed while trying to download `remotes` after project activation. Thus the
offline runtime-cache test above must not be interpreted as an offline test of
the user-facing command. Track fixes and non-root lifecycle coverage in #322;
test older image/workspace permission compatibility under #321.

---

_Note: This file was auto-generated from the [devcontainer-feature.json](https://github.com/MiguelRodo/DevContainerFeatures/blob/main/src/renv-cache/devcontainer-feature.json).  Add additional notes to a `NOTES.md`._
