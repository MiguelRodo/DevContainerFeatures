# renv-cache conflict benchmark (#328)

Run on Linux with R, a C compiler and the feature's provisioning packages:

```sh
R_LIBS=/path/to/provisioning Rscript --vanilla test/renv-cache/conflict-benchmark.R
R_LIBS=/path/to/provisioning Rscript --vanilla test/renv-cache/conflict-benchmark.R --cran-warm
devcontainer features test --global-scenarios-only . --filter renv-cache-recovery
```

The first command creates local source archives and fresh project libraries and caches. It checks lockfile bytes, executes installed packages in fresh processes (including compiled code), traces `renv::restore()` and `pak::pkg_install()`, and inventories the installed-package cache. `--staged-only` runs the core recovery cases. The question is **which compatible packages pak can provision after a failed solve**, not which installer is fastest.

`--cran-warm` uses ggplot2, dplyr, knitr, htmltools, testthat, R.utils, digest, jsonlite and their hard dependencies from a dated repository. It prewarms all but two independent leaves, exercises the warmed subset offline, then gives the four comparison arms fresh project libraries and private writable caches over the same baseline. The optional `--cran-cold` uses the full consistent lock, no shared cache, and plain pak/native restores at one and four workers. `Ncpus` controls pak workers; this pinned native renv uses **`install.jobs`**, not `Ncpus`. Total elapsed time includes provisioning, not a separate measurement of solver or metadata overhead.

## What pak actually reports

We inspected **pak 0.11.2** and its bundled **pkgdepends 0.9.1.9000**. After resolving candidates, pkgdepends builds an integer program and asks [lpSolve to minimize its objective](https://github.com/r-lib/pak/blob/v0.11.2/src/library/pkgdepends/R/solve.R#L1034-L1058). It can return a failed solution with [attributed failure rows](https://github.com/r-lib/pak/blob/v0.11.2/src/library/pkgdepends/R/solve.R#L1584-L1792); these are an explanation for that solution, not a guaranteed minimal conflict set.

On the shared-dependency fixture, `proposal$get_solution()$failures` identified `dcLeft@1.0.0`, `failure_type = "dep-failed"`, `failure_down = "dcDep"`, with required version `== 1.0.0`. But [`pak::pkg_deps()`](https://github.com/r-lib/pak/blob/v0.11.2/R/package.R#L242-L275) calls `stop_for_solution_error()` before returning its table. That method [formats the failures into a message](https://github.com/r-lib/pak/blob/v0.11.2/src/library/pkgdepends/R/solve.R#L178-L195). The observed subprocess error carried no failure rows; a missing package had the same outer error class. [`pkg_deps_explain()`](https://github.com/r-lib/pak/blob/v0.11.2/R/deps-explain.R#L39-L41) also needs a successful solution.

The feature neither calls private solver APIs nor solves again for diagnostics. Only after a recognized solver failure does it call `pak::meta_list()`, at most once per recovery. A uniquely matching repository, package and version can provide a **partition hint**: a typed hard dependency must also be in the lock record and its constraint must contradict the dependency pin. This is repository metadata, **not** pak's hidden solver explanation. Recovery retries the unaffected requests together and defers the incompatible root and requests that require it to native renv. If metadata is missing, ambiguous or unavailable, it bisects by **unresolved package count**, to a maximum of three splits per branch. Every batch restores its complete locked dependency closure; shared dependencies can appear in both batches. Identical sets of records are not retried with the same backend. Acceptance is based on the staged library, not the solver message.

## Controlled comparison

Historical control (before switching from text hints to public metadata): non-root Ubuntu x86_64, R 4.6.2, provisioning renv 1.3.1.9000 (`f7cc5022e8d17558d9f4fa4840365e8339a11964`), pak 0.11.2 and released renvvv 0.5.1. Each arm started with a cold installed-package cache. Pak was limited to one worker; native renv's separate worker limit was not matched. These are single observations, **not a parallel-speed comparison**.

Eight otherwise independent packages share `dcDep >= 2.0.0`; a ninth (`dcLeft`) requires `dcDep == 1.0.0`. The lock pins `dcDep` at `2.0.0`. The bisection control uses the *same* recovery helper, staging, depth bound, exactness checks and fallback, with solver hints disabled.

| Runtime strategy | At locked version and usable | Restore calls / actual pak calls | Installed cache bytes | Seconds |
|---|---:|---:|---:|---:|
| Conflict-informed | 9/10 | 3 / 2 | 99,732 | 28.6 |
| Recursive bisection | 9/10 | 7 / 6 | 99,720 | 34.1 |
| Native renv | 9/10 | 1 / 0 | 95,771 | 9.6 |

Pak's first batch failed. One conflict-informed retry installed all eight unaffected packages and the pinned dependency; only `dcLeft` and its required closure went to native fallback. The hint avoided four pak calls relative to bisection, **not** four extra installations or a better final package count.

With public metadata and **two independent bad requirements**, a third package violating both and a fourth depending on blocked packages, the initial 15-record pak solve failed. The verified edges named `dcLeft`, `dcOtherBad` and `dcOverlap`; `dcBlockedBoth` depends on the first two. A single pak retry with the other 11 records installed both pinned dependencies, `dcGoodBoth` and eight shared-dependency consumers. Native fallback added none of the four incompatible packages. The lock remained unchanged. This workload demonstrates the intended recovery, not that every solver failure can be attributed.

[MiguelRodo/renvvv#69](https://github.com/MiguelRodo/renvvv/pull/69) adds `details=TRUE`: per-package metadata and dependency matching plus ordered backend attempts can represent these retries. It does not expose pak solver rows or prove namespace loadability. The benchmark control uses released renvvv 0.6.0; the feature does not rely on the newer contract. Generic retry/reporting belongs upstream once demonstrated; disposable image libraries and safe publication are feature concerns.

Image prewarming and runtime publication are separate: cache-only attempts never publish a project library. The conflicting build inputs each include both roots but pin different dependency versions; neither pin is relaxed. A single inconsistent lockfile is **not** authority to invent an alternate version. At runtime, an existing opposite pin is retained and a partial restore is reported rather than silently switching versions. The feature scenario mounts over the source repository and disables container networking before exercising the installed CLI.
