# Copilot instructions

Read and follow the repository-root `AGENTS.md` before making changes. It is the canonical source for scope, architecture, testing and release policy.

Use the pinned devcontainer CLI from the feature-test workflow. Exercise real feature behaviour, not just installation artefacts. For renv-cache, follow the build/runtime, version compatibility, cache reuse and failure-handling rules in AGENTS.md.

For GitHub Actions agent sessions, `.github/workflows/copilot-setup-steps.yml` prepares the Linux development environment. Check the session setup logs and report unavailable tools, skipped checks and untested platforms. A successful setup is not a successful test suite; never claim checks passed without running them.
