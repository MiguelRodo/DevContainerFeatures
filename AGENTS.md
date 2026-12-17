# Repository instructions for `MiguelRodo/DevContainerFeatures`

This repository publishes reusable Dev Container Features to GHCR. Feature metadata and behaviour live under `src/<feature>/`; integration scenarios live under `test/_global/`.

## Current features

- `apptainer`
- `build-info`
- `cmdstan`
- `fit-sne`
- `github-tokens`
- `mermaid`
- `r-packages`
- `utils`

`renv-cache` is deprecated. Use `r-packages` for new images. Keep the archived
feature and published GHCR tags available for rebuilds. The release workflow
excludes `renv-cache` from new publications.

`repos` is deprecated. New work should target `utils` unless maintaining backwards compatibility for existing `repos` users.

## Source of truth

- `src/<feature>/devcontainer-feature.json`: canonical feature metadata, options, version and lifecycle ordering.
- `src/<feature>/install.sh`: installation behaviour.
- `src/<feature>/cmd/` and `scripts/`: runtime helpers where present.
- `test/_global/scenarios.json` plus matching shell tests: integration coverage.
- `.github/workflows/release.yaml`: manual publishing workflow.

Do not infer current options from the root README if it disagrees with feature metadata.

## Ponytail

For coding, fixing, refactoring, reviewing, dependency choices and implementation design, read and follow `.agents/skills/ponytail/SKILL.md` in **full** mode by default. Use **ultra** only when explicitly requested.

Repository-specific requirements in this file take precedence over generic Ponytail guidance. In particular, do not simplify away security, input validation, backwards compatibility, supported-platform behaviour or the repository's behavioural testing standard.

## Validation

Run the narrowest relevant scenario while iterating, then the full suite before finishing substantial feature changes:

```bash
devcontainer features test --global-scenarios-only . --filter <scenario-name>
devcontainer features test --global-scenarios-only .
```

For fast remote iteration, dispatch `CI - Test Features` on your branch with `test_mode=light` and `feature=<id>` (for example, `gh workflow run test.yaml --ref <branch> -f test_mode=light -f feature=mermaid`). This runs one behaviour-focused scenario for that feature. Pull requests still run all configured global scenarios for each changed feature. Use `test_mode=full` and `feature=all` for a full manual run.

When changing shell code, also run syntax and static checks on the files touched:

```bash
bash -n path/to/script.sh
shellcheck path/to/script.sh
```

When changing workflow YAML, validate the YAML and run `actionlint` when available.

## Testing standard: test behaviour, not installation artefacts

Presence-only checks such as `command -v`, file existence, executable bits or `--version` are useful smoke checks but are not sufficient as the primary acceptance test.

For every bug fix or behaviour change, add or strengthen a test that exercises the real user outcome. Prefer tiny deterministic fixtures.

Examples:

- `mermaid`: render a minimal Mermaid source to SVG and verify non-empty valid output.
- `cmdstan`: compile and run a minimal Stan model, or at minimum compile one successfully.
- `renv-cache`: restore a small lockfile and verify packages are available from the intended persistent cache/library path.
- `github-tokens`: verify token behaviour from a fresh shell/session, not only generated files.
- `utils`: exercise the installed command against a small fixture workflow, including `repos clone` behaviour where relevant.
- `build-info`: run `container-info` and assert the configured metadata.
- `fit-sne`: run FIt-SNE on a tiny synthetic input and verify usable output.
- `apptainer`: perform the smallest practical container operation supported by CI.

If a platform is advertised as supported, test the real behaviour on that platform where practical.

## Feature implementation conventions

- Feature install scripts are Bash. Do not introduce another scripting runtime for installation logic without a strong reason.
- Quote variable expansions and validate user-controlled option values before using them in commands.
- Keep feature installation idempotent where practical.
- Prefer existing tools already supplied by the base image or an explicit `installsAfter` dependency rather than silently replacing user-installed tooling.
- Avoid mutable remote-script execution such as `curl ... | bash`.
- Preserve backwards compatibility unless the issue explicitly calls for a breaking change.
- Update `devcontainer-feature.json` version for a shipped feature behaviour change. Test-only, CI-only and documentation-only changes do not require a feature version bump.
- Keep generated feature documentation in sync through the existing release/documentation workflow rather than hand-editing generated sections.

## Dependencies and Dependabot

`.github/dependabot.yml` monitors both:

- GitHub Actions dependencies
- Dev Container dependencies

Both are checked monthly, grouped into routine update PRs, with one open PR per ecosystem. Let Dependabot handle routine upgrades rather than making unrelated dependency bumps in feature PRs.

For GitHub Actions, avoid mutable branch references such as `@main`. Prefer a stable version or immutable SHA according to the repository's current convention.

## Pull requests

- Keep one logical change per PR.
- Link the relevant issue when one exists.
- Explain the user-visible failure and how the test proves the fix.
- Do not claim a feature is fixed merely because installation completes.
- Before finishing, inspect the diff for unrelated generated files, credentials, tokens or build artefacts.

## Release

Publishing is manual via `.github/workflows/release.yaml` from `main`. Do not create or move release tags manually unless an issue explicitly requires changing the release process.

## Copilot environment and renv-cache guidance

For GitHub Actions agent sessions, use the setup workflow at `.github/workflows/copilot-setup-steps.yml`. Match the devcontainer CLI version pinned in `test.yaml` when changing setup. Use `python3 scripts/docs_catalogue.py --check` for catalogue changes, `quarto render docs` for website changes, and the same actionlint Docker image/flags as the static CI job for workflow edits. Report tests actually executed and distinguish skipped/unavailable Docker scenarios from successful tests. Instructions-only changes do not require building every feature image.

When maintaining compatibility with the deprecated `renv-cache` feature, follow these checks.

- Distinguish image-build cache population, post-create/runtime provisioning, manual restore/init and exact reproducible analysis. Recoverable package failures must not stop independent packages being attempted; do not hide fatal configuration or security failures. Verify installed versions, loadability, cache paths, permissions and offline cache hits rather than only successful exit status.
- Delegate package provisioning to released, compatible public renv/renvvv APIs where possible; do not duplicate the installation engine or rely on unmerged renvvv APIs. Do not silently rewrite workspace lockfiles or override pinned renv versions for strict restoration.
- Target compatibility down to R 4.0.0, not R 3.x; test representative older and current bases and actual renv versions loaded at build and after project activation. Gate newer optional behaviour appropriately. Treat build-time pak and runtime pak as independent choices; do not change the default or claim a combination works without measured cache reuse and correctness.
- Keep the image cache and persistent workspace cache/library distinct; test non-root restore, rebuilds and incompatible R/OS cache segregation. Preserve existing user libraries and enforce recursive private/excluded-package stripping. Use synthetic fixtures, not real private source or tokens.
- See #319, #320, #321 and #322 for the current investigation scope; coordinate with MiguelRodo/renvvv#62 before changing cache-preference semantics. These are investigation targets, not claims of already verified support.

## R package storage

- Keep workspace storage, build-time prewarming and project restoration separate. The `r-packages` work is tracked in [#357](https://github.com/MiguelRodo/DevContainerFeatures/pull/357). Check the target branch and published versions before recommending it.
- Preserve explicit R paths and ordered cache lists. A writable runtime must leave the baked cache visible. Use one storage Feature per image and one project configuration. Keep provider settings optional.
- Exercise a real package install and load from another process after reconnecting storage. Test opt-out, incompatible environments and unchanged project locks. For SIF integration, coordinate the exact label and mount with apptainermjr and verify the converted image.

## Engineering principles

Optimise for operational simplicity, reliability, reproducibility and
recoverability. Assume capable coding agents will maintain the
implementation. Additional implementation complexity is acceptable when
it demonstrably improves these properties or reduces human intervention.
Prefer the simplest design that achieves those outcomes. Avoid unnecessary
coupling, dependencies and failure modes. Preserve deliberate safeguards
unless they are redundant, obsolete or better addressed by a simpler design.

Keep scientific assumptions, statistical methods, data transformations
and analytical decisions transparent, independently testable and
understandable to human researchers.
