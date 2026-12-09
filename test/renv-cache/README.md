# renv-cache conflict benchmark (#328)

```sh
Rscript --vanilla test/renv-cache/conflict-benchmark.R
```

Run on Linux with `renv`, `pak`, a C compiler, and optionally the released
`renvvv`. Set `R_LIBS` to select the feature's provisioner library for a
release-relevant run. The script creates a temporary CRAN-style repository and
fresh project libraries. It compares native non-transactional renv, a full
renv+pak batch, the direct hybrid prototype and the feature's staged
recovery helper. It also runs renvvv when available.
It verifies lockfile bytes and checks each installed package in a fresh R
process, including a call into compiled code. The hybrid assumes the
fixture's `Requirements` capture all hard dependencies; it is not a general
restore strategy.

The staged helper (`--staged-only` to test it separately) tries a full pak
batch, at most two pak sub-batches, then one native attempt per unresolved
dependency group. If native renv substitutes an independent pin, the prototype
can try the pin alone once. Each attempt works in a disposable copy of the
library. It admits only missing packages whose locked dependency closure
matches and loads, and never replaces a package already in the live library.
The fixture checks both a fresh library and one with the opposite dependency
pin already in use. Staging protects the project library, not the common cache:
a rejected attempt can still populate a cache entry, and the benchmark counts
such entries separately from exact project packages.

## Initial results

Linux, non-root, R 4.6.2, renv 1.3.1, pak 0.11.2. renvvv was unavailable.
This renv release does **not** have the feature's pinned pak cache
integration. Zero pak cache entries below are not evidence about that
integration.

| Lockfile | Backend | Exact and loadable | Installed cache records (bytes) | Restore / pak calls | Seconds |
| --- | --- | ---: | ---: | ---: | ---: |
| Consistent | Native | 4/4 | 4 (51,022) | 1 / 0 | 7.4 |
| | Full pak | 4/4 | 0 | 1 / 1 | 10.3 |
| | Hybrid | 4/4 | 0 | 1 / 1 | 12.8 |
| | Staged | 4/4 | 0 | 1 / 1 | 15.7 |
| Stale pin | Native | 3/4 | 4 (51,063) | 1 / 0 | 8.3 |
| | Full pak | 0/4 | 0 | 1 / 1 | 2.9 |
| | Hybrid | 3/4 | 2 (34,163) | 5 / 4 | 16.0 |
| | Staged | 3/4 | 4 (68,044) | 5 / 3 | 23.2 |
| Incompatible roots | Native | 4/5 | 4 (51,053) | 1 / 0 | 8.3 |
| | Full pak | 0/5 | 0 | 1 / 1 | 4.9 |
| | Hybrid | 4/5 | 2 (34,135) | 5 / 4 | 19.2 |
| | Staged | 4/5 | 3 (42,597) | 5 / 3 | 19.7 |
| Missing dependency and broken build | Native | 2/5 | 2 (16,897) | 1 / 0 | 5.2 |
| | Full pak | 0/5 | 0 | 1 / 1 | 2.8 |
| | Hybrid | 2/5 | 0 | 7 / 5 | 16.6 |
| | Staged | 2/5 | 2 (16,897) | 6 / 3 | 32.2 |

These are single-run timings, excluding fixture creation and the separate
`pak::pkg_deps()` calls. Counts record public restore and install calls, not
each internal solver or compilation attempt. Installed cache inventory is
not an exactness count: in the stale-pin case native renv repaired the
dependency from `dcDep@1.0.0` to `2.0.0` despite `strict = TRUE` and
`retry = FALSE`. The dependent loaded, but the repair was not an exact
restore. A native retry must not be allowed to silently replace a pin or a
working dependency in a live project. The staged run admitted the exact
`dcDep@1.0.0` instead of taking the repair; it left `dcRight` unresolved because
that package needs `2.0.0`. The two outcomes' equal 3/4 counts conceal which
package was left out.

The hybrid rescued unrelated packages from a failed pak batch, but did not
beat one native restore on usable packages in these fixtures. It retried
conflicting components and compiled the intentionally broken package with
both backends. `pkg_deps()` returned `OK` rows for the consistent lockfile;
for both an incompatible pin and missing metadata it threw errors with the
same outer classes rather than returning rows with `FAILED` status. Those
classes alone cannot identify a dependency conflict.

Independent native prewarming of the two consistent dependency variants
retained `dcDep@1.0.0`, `dcDep@2.0.0`, `dcLeft@1.0.0`, and `dcRight@1.0.0`
in one 68,286-byte cache. With both variants available, staged recovery kept
the working `dcDep@1.0.0` and `dcLeft`, installed both unrelated packages,
and left `dcRight` unresolved (4 restore calls, 3 pak calls, 31.1 seconds).
After removing access to the repository, each consistent project restored
and loaded its own variant from links to the same cache.

Not yet measured: the pinned cache-aware backend and released renvvv,
non-root devcontainer integration, R 4.0, remote/source-ref collisions,
exclusions, and updates. Repository-only recovery is opt-in and does not
support the last three cases.
