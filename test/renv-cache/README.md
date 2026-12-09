# renv-cache conflict benchmark (#328)

Run on Linux with R, a C compiler and the feature's provisioning packages:

```sh
R_LIBS=/path/to/provisioning Rscript --vanilla test/renv-cache/conflict-benchmark.R
R_LIBS=/path/to/provisioning Rscript --vanilla test/renv-cache/conflict-benchmark.R --objectives
R_LIBS=/path/to/provisioning Rscript --vanilla test/renv-cache/conflict-benchmark.R --cran-warm
devcontainer features test --global-scenarios-only . --filter renv-cache-recovery
```

The first command creates local source archives and fresh project libraries and caches. It checks lockfile bytes, executes installed packages in fresh processes (including compiled code), traces `renv::restore()` and `pak::pkg_install()`, and inventories the installed-package cache. `--staged-only` runs the core recovery cases. The question is **which compatible packages pak can provision after a failed solve**, not which installer is fastest.

`--cran-warm` uses ggplot2, dplyr, knitr, htmltools, testthat, R.utils, digest, jsonlite and their hard dependencies from a dated repository. It prewarms all but two independent leaves, exercises the warmed subset offline, then gives each comparison arm a fresh library and private writable cache over the same baseline. `mostly-source-only` deliberately reproduces the old platform restriction; normal warm arms use pak's default platforms. The optional `--cran-cold` uses the full consistent lock, no shared cache, and plain pak/native restores at one and four workers. `Ncpus` controls pak workers; this pinned native renv uses **`install.jobs`**, not `Ncpus`. Total elapsed time includes provisioning, not a separate measurement of solver or metadata overhead.

## What pak actually reports

We inspected **pak 0.11.2** and its bundled **pkgdepends 0.9.1.9000**. After resolving candidates, pkgdepends builds an integer program and asks [lpSolve to minimize its objective](https://github.com/r-lib/pak/blob/v0.11.2/src/library/pkgdepends/R/solve.R#L1034-L1058). It can return a failed solution with [attributed failure rows](https://github.com/r-lib/pak/blob/v0.11.2/src/library/pkgdepends/R/solve.R#L1584-L1792); these are an explanation for that solution, not a guaranteed minimal conflict set.

On the shared-dependency fixture, `proposal$get_solution()$failures` identified `dcLeft@1.0.0`, `failure_type = "dep-failed"`, `failure_down = "dcDep"`, with required version `== 1.0.0`. But [`pak::pkg_deps()`](https://github.com/r-lib/pak/blob/v0.11.2/R/package.R#L242-L275) calls `stop_for_solution_error()` before returning its table. That method [formats the failures into a message](https://github.com/r-lib/pak/blob/v0.11.2/src/library/pkgdepends/R/solve.R#L178-L195). The observed subprocess error carried no failure rows; a missing package had the same outer error class. [`pkg_deps_explain()`](https://github.com/r-lib/pak/blob/v0.11.2/R/deps-explain.R#L39-L41) also needs a successful solution.

The feature neither calls private solver APIs nor solves again just for diagnostics. After a recognized solver failure, a uniquely matching repository, package and version from `pak::meta_list()` can provide a **partition hint**: a hard requirement must contradict a locked dependency. This is repository metadata, **not** pak's hidden solver explanation. If metadata is missing, ambiguous or unavailable, recovery bisects by unresolved package count, to a maximum of three splits per branch. Exact batches retain overlapping locked dependency closures. Relaxed attempts can use `pak::pkg_deps()` to propose changed records for one root; a retry must change the records or relevant verified cache state. Acceptance is based on the staged library, not the solver message.

## Controlled comparison

Non-root Ubuntu x86_64, R 4.6.2, provisioning renv 1.3.1.9000 (`f7cc5022e8d17558d9f4fa4840365e8339a11964`), pak 0.11.2 and released renvvv 0.6.0. Each synthetic arm started with an empty target library and installed-package cache; both worker limits were one. The renvvv control preloads its own `cli` namespace without adding the host library to the restore search path. Counts below are calls to the public restore/install functions, not internal solver iterations. Timings are single observations on a shared host, **not a parallel-speed comparison**.

On the 10-record shared-dependency case, eight consumers accept the pinned `dcDep` 2.0.0 but `dcLeft` requires 1.0.0. Hinted recovery and bisection both delivered the same nine loadable records, using **two versus six pak calls**. Bisection uses the same recovery helper, staging, depth bound and fallback, with metadata lookup made unavailable.

The 15-record case adds a second conflicting dependency, a root violating both pins, and a downstream consumer of the blocked roots:

| Runtime strategy | At locked version and usable | Restore calls / actual pak calls | Installed cache bytes | Seconds |
|---|---:|---:|---:|---:|
| Public metadata hint | 11/15 | 6 / 2 | 119,512 | 35.8 |
| Recursive bisection | 11/15 | 13 / 9 | 119,528 | 43.0 |
| Native renv | 11/15 | 1 / 0 | 116,069 | 19.7 |
| Released renvvv | 11/15 | 4 / 0 | 116,082 | 35.0 |

Pak's first batch failed. Public metadata identified `dcLeft`, `dcOtherBad` and `dcOverlap`; `dcBlockedBoth` depends on the first two. One pak retry published both pinned dependencies, `dcGoodBoth` and eight shared-dependency consumers. Native fallback added none of the four blocked packages. The lockfile bytes stayed unchanged. The hint avoided seven pak calls relative to bisection, not seven installations or a better final package count.

## What relaxation buys

The original repository serves `dcDep` 1.0.0 in its archive, but **does not serve any `dcOther >= 2.0.0`**. No same-source installer can build the three roots that require that version directly or transitively. The second fixture keeps the same 15 locked records and hard constraints but serves both `dcOther` versions. Counts below are observed on cold, private caches, not predictions from metadata.

| Repository / objective | Cache identities / locked versions | Additional dependency records | Project installed / at locked version / loadable | Dependency-incompatible / missing from project |
|---|---:|---|---:|---:|
| Original, exact runtime (four controls above) | 11 / 11 | none | 11 / 11 / 11 | 0 / 4 |
| Original, image (pak-first or native) | 12 / 12 | `dcDep@1.0.0` | no project publication | — |
| Original, relaxed runtime | 12 / 12 | `dcDep@1.0.0` | 12 / 12 / 11 | 1 / 3 |
| Both variants served, image (pak-first or native) | **15 / 15** | `dcDep@1.0.0`, `dcOther@2.0.0` | no project publication | — |
| Both variants served, relaxed runtime | **15 / 15** | same two | **15 / 15 / 11** | **4 / 0** |

No requested root version was substituted in those rows. In a separate one-record lock for unavailable `dcABefore@9.0.0`, both prewarmers cached the same-source `1.0.0` instead (one identity, zero exact). Relaxed runtime installed and executed `1.0.0`, explicitly a substitution rather than an exact restore.

With both variants served, a separate exact runtime restore still verified 11/15. For both image and relaxed runtime objectives, disabling only the partition hint (not the version proposals) produced the same final inventory: 10 versus 3 pak install calls on the original repository and 11 versus 8 with both variants.

`--skip-incompatible` changes publication only. From equivalent empty caches it made the same build attempts and left the same cache inventory as permissive relaxed (8 attempts on the original repository, 17 with both variants). With both variants served it linked the 11 compatible records and reported the other 4 as cached candidates skipped, where permissive relaxed linked all 15 (4 dependency-incompatible). On the original repository it linked 11 and skipped 1, versus 12 linked with 1 incompatible.

| Cold arm | Restore / pak calls | Payload acquisitions / successful source builds | Installed cache bytes | Seconds |
|---|---:|---:|---:|---:|
| Original: pak image / native image | 8 / 3; 7 / 0 | 19 / 13; 26 / 13 | 153,930; 148,438 | 34.1; 32.9 |
| Original: relaxed runtime | 8 / 3 | 19 / 13 | 154,442 | 34.2 |
| Both variants: pak image / native image | 17 / 8; 8 / 0 | 21 / 17; 24 / 17 | 187,722; 184,255 | 40.7; 37.1 |
| Both variants: relaxed runtime | 17 / 8 | 21 / 17 | 190,206 | 50.2 |

Acquisitions are package payloads reported by pak (`Got`) or renv (`Successfully downloaded`), including local repository file transfers. Builds are **completed** source builds, not failed compiler attempts. These are not HTTP request counts, metadata traffic, or cache links. The original exact controls reported acquisitions/builds of 17/11 (hints and bisection), 15/11 (native) and 31/11 (renvvv). The benchmark prints the per-arm inventory, counts, bytes and elapsed times.

## Mostly-warm comparison

A dated 53-record lock omits `R.utils` and `testthat` from a shared 51-record baseline. The warmed subset restored offline with zero pak install calls, downloads or builds. All 53 records were independently loadable at their locked versions in the mixed-cache arms, with 51 links to the baseline and just the two leaves in each private cache. Baseline contents and input lockfiles were unchanged.

| Runtime strategy | Restore / pak calls | Payload acquisitions / completed builds | Shared + private cache bytes | Seconds |
|---|---:|---:|---:|---:|
| Metadata-informed, pak default platforms | 1 / 1 | **2 / 2** | 72,589,635 | 105.0 |
| Same staged restore, `PKG_PLATFORMS=source` control | 1 / 1 | **12 / 12** | 72,590,628 | 178.8 |
| Bisection control, default platforms | 1 / 1 | 2 / 2 | 72,591,814 | 76.8 |
| Native renv | 1 / 0 | 2 / 2 | 73,660,434 | 40.2 |
| Released renvvv | 1 / 0 | 2 / 2 | 73,659,661 | 39.7 |
| Explicit relaxed restore, default platforms | 1 / 1 | 2 / 2 | 72,590,684 | 89.9 |

**Why ten cached dependencies rebuilt.** renv linked all 51 hits *before* calling `pak::pkg_install(c("R.utils@2.13.0", "testthat@3.3.2"), ask=FALSE)`. `upgrade=FALSE` was already the default. The benchmark had set `PKG_PLATFORMS=source`; the feature does not set it. In pak 0.11.2, [installed packages are classified by their DESCRIPTION `Built` platform](https://github.com/r-lib/pak/blob/v0.11.2/src/library/pkgdepends/R/type-installed.R#L127-L170), not by the format they were originally downloaded in. Pure R packages had platform `*`, but `brio`, `cli`, `diffobj`, `fs`, `glue`, `jsonlite`, `magrittr`, `processx`, `ps` and `rlang` had `x86_64-pc-linux-gnu`. They are precisely the ten compiled packages in the two misses' hard dependency closures. The [platform constraint](https://github.com/r-lib/pak/blob/v0.11.2/src/library/pkgdepends/R/platform.R#L72-L102) rejected their installed copies under `source` alone. Pak then chose repository source at the **same versions**; this was not a pin upgrade, missing cache entry or a failed cache link.

**Controlled check.** `pak::lockfile_create(c("R.utils@2.13.0", "testthat@3.3.2"), lib=warm_library, upgrade=FALSE)` selected 12 source and 15 installed records. With only `PKG_PLATFORMS` unset, it selected **2 source and 25 installed**, at the same 27 versions. An actual fresh restore then downloaded and compiled only `R.utils` and `testthat`: no binaries, disabled dependency checks or manual cache linking were needed. Use pak's supported default (current platform **and** source). `pkg_deps()` is not a substitute for this comparison: it plans against an empty library.

**Backend policy.** Keep exact cache reuse first and native renv as the default; an explicitly selected pak need not be bypassed just because a cache is mostly warm. At 51/53 hits both backends built two packages with normal settings. Native completed sooner in these observations, but the staged arm also performs extra verification. At 51/51 hits renv never called pak. A percentage alone does not say which dependency closures or compiled packages remain, or whether there is a conflict. These runs do not establish a crossover or justify an automatic switching threshold.

## Upstream boundary and limitations

[MiguelRodo/renvvv#69](https://github.com/MiguelRodo/renvvv/pull/69) supplies per-package matches and ordered attempts, not verified namespace loadability. The released 0.6.0 control predates that API. A separate experiment used merged upstream `fe207f94` (including [MiguelRodo/renvvv#70](https://github.com/MiguelRodo/renvvv/pull/70) and [MiguelRodo/renvvv#71](https://github.com/MiguelRodo/renvvv/pull/71)): `renvvv_provisioner()` selected and reused the pinned renv offline; `renvvv_provision(..., details=TRUE)` ran in a separate worker without changing the lock. On the local-repository fixture the structured result said **failed**, with 10 attempts, 11 unverified lockfile matches, four missing, and an extra row without a lock record. The independent target-library check found 11 usable packages. Neither version numbers nor a top-level result are substitutes for the other evidence. The benchmark saves the raw structured result when available; shipping images do not install unreleased renvvv.

The feature now bootstraps released **renvvv 0.7.0**. Earlier timed controls above used 0.6.0; they are not timings for the new release. Ordinary restore consumes 0.7.0's structured results and checks the target independently. Project `pak` and its consumers are restored as locked records in native stages; the provisioning tool is not counted as a project package. Automatic image prewarming uses the same scope check as explicit recovery, falling back to the legacy installer for valid unsupported locks.

The ordinary runtime policy does not request relaxed versions. The explicit relaxed policy never overwrites existing package entries. Generic recovery and updates belong in [MiguelRodo/renvvv#65](https://github.com/MiguelRodo/renvvv/issues/65); preinstalled tooling is [#335](https://github.com/MiguelRodo/DevContainerFeatures/issues/335), and the future `renv3` CLI is [MiguelRodo/renvvv#74](https://github.com/MiguelRodo/renvvv/issues/74). None is implemented here.

The pinned devcontainer CLI 0.89.0 exited successfully on R 4.4 as `rstudio` with container networking disabled and the build repository masked. The single-conflicting-lock rerun exercised both compiled pins, retained a working opposing pin, rejected the wrong origin even in relaxed mode, and loaded a reported cache substitute without changing the lock. Local builds used HTTPS for the Ubuntu mirror after HTTP returned a hash mismatch; signature and checksum verification remained enabled. This is not evidence for relaxed restoration on every R version, OS or Apptainer.
