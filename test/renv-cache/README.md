# renv-cache conflict benchmark (#328)

Run on Linux with R, a C compiler and the feature's provisioning packages:

```sh
R_LIBS=/path/to/provisioning Rscript --vanilla test/renv-cache/conflict-benchmark.R
R_LIBS=/path/to/provisioning Rscript --vanilla test/renv-cache/conflict-benchmark.R --cran-warm
devcontainer features test --global-scenarios-only . --filter renv-cache-recovery
```

The first command creates local source archives and fresh project libraries and caches. It checks lockfile bytes, executes installed packages in fresh processes (including compiled code), traces `renv::restore()` and `pak::pkg_install()`, and inventories the installed-package cache. `--staged-only` runs the core recovery cases. The separate CRAN workload prewarms the hard dependencies of ggplot2, R.utils, digest and jsonlite from a dated repository, then exercises them from a fresh library with network proxies disabled by pointing them at a closed port.

## What pak actually reports

We inspected **pak 0.11.2** and its bundled **pkgdepends 0.9.1.9000**. After resolving candidates, pkgdepends builds an integer program and asks [lpSolve to minimize its objective](https://github.com/r-lib/pak/blob/v0.11.2/src/library/pkgdepends/R/solve.R#L1034-L1058). It can return a failed solution with [attributed failure rows](https://github.com/r-lib/pak/blob/v0.11.2/src/library/pkgdepends/R/solve.R#L1584-L1792); these are an explanation for that solution, not a guaranteed minimal conflict set.

On the shared-dependency fixture, `proposal$get_solution()$failures` identified `dcLeft@1.0.0`, `failure_type = "dep-failed"`, `failure_down = "dcDep"`, with required version `== 1.0.0`. But [`pak::pkg_deps()`](https://github.com/r-lib/pak/blob/v0.11.2/R/package.R#L242-L275) calls `stop_for_solution_error()` before returning its table. That method [formats the failures into a message](https://github.com/r-lib/pak/blob/v0.11.2/src/library/pkgdepends/R/solve.R#L178-L195). The observed subprocess error carried no failure rows; a missing package had the same outer error class. [`pkg_deps_explain()`](https://github.com/r-lib/pak/blob/v0.11.2/R/deps-explain.R#L39-L41) also needs a successful solution.

The feature neither calls private solver APIs nor solves again for diagnostics. A reported edge is a **partition hint only**: the package and version must match the request, the dependency must be in its lock record, and the reported constraint must contradict the locked version. Recovery retries the unaffected requests together and defers the incompatible root and requests that require it to native renv. Without a verified hint, it bisects by **unresolved package count**, to a maximum of three splits per branch. Every batch restores its complete locked dependency closure; shared dependencies can appear in both batches. Identical sets of records are not retried with the same backend. Acceptance is based on the staged library, not the solver message.

## Controlled comparison

Non-root Ubuntu x86_64, R 4.6.2, provisioning renv 1.3.1.9000 (`f7cc5022e8d17558d9f4fa4840365e8339a11964`), pak 0.11.2 and released renvvv 0.5.1. Each arm started with a cold installed-package cache. Timings are single observations, not performance thresholds.

Eight otherwise independent packages share `dcDep >= 2.0.0`; a ninth (`dcLeft`) requires `dcDep == 1.0.0`. The lock pins `dcDep` at `2.0.0`. The bisection control uses the *same* recovery helper, staging, depth bound, exactness checks and fallback, with solver hints disabled.

| Runtime strategy | At locked version and usable | Restore calls / actual pak calls | Installed cache bytes | Seconds |
|---|---:|---:|---:|---:|
| Conflict-informed | 9/10 | 3 / 2 | 99,732 | 28.6 |
| Recursive bisection | 9/10 | 7 / 6 | 99,720 | 34.1 |
| Native renv | 9/10 | 1 / 0 | 95,771 | 9.6 |

Pak's first batch failed. One conflict-informed retry installed all eight unaffected packages and the pinned dependency; only `dcLeft` and its required closure went to native fallback. The hint avoided four pak calls relative to bisection, **not** four extra installations or a better final package count. Native renv was fastest here. This is a reason to keep native as the default, not to replace its solver.

Image prewarming and runtime publication are separate: cache-only attempts never publish a project library. The conflicting build inputs each include both roots but pin different dependency versions; neither pin is relaxed. A single inconsistent lockfile is **not** authority to invent an alternate version. At runtime, an existing opposite pin is retained and a partial restore is reported rather than silently switching versions. The feature scenario mounts over the source repository and disables container networking before exercising the installed CLI.
