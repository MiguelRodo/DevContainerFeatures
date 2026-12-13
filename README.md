# Dev Container Features

A collection of reusable Dev Container Features for development tools and workflows.

Browse the [documentation website](https://miguelrodo.github.io/DevContainerFeatures/) for installation examples and feature guides.

## Features

The catalogue below is generated from `src/<feature>/devcontainer-feature.json`, which is the source of truth for feature names, descriptions, options and lifecycle metadata.

<!-- BEGIN GENERATED FEATURE CATALOGUE -->
| Feature | Version | Status | Description |
|---------|---------|--------|-------------|
| [`apptainer`](docs/features/apptainer.qmd) | `1.1.7` | Current | Install Apptainer, a container system for HPC |
| [`build-info`](docs/features/build-info.qmd) | `1.4.2` | Current | Bakes build-time release version and date metadata directly into a system-wide command. |
| [`cmdstan`](docs/features/cmdstan.qmd) | `1.1.4` | Current | Installs CmdStan (the Stan probabilistic programming system command-line interface) from the official GitHub release, compiles it during image build, and configures the CMDSTAN environment variable system-wide so the installation survives container rebuilds. |
| [`fit-sne`](docs/features/fit-sne.qmd) | `1.1.5` | Current | Installs FIt-SNE (Fast Interpolation-based t-SNE) by compiling from source. |
| [`github-tokens`](docs/features/github-tokens.qmd) | `1.1.0` | Current | Manage GitHub authentication tokens (GITHUB_PAT, GITHUB_TOKEN) on each shell startup |
| [`mermaid`](docs/features/mermaid.qmd) | `1.5.5` | Current | Installs Mermaid CLI to generate diagrams. Sets up a non-root user and Puppeteer configuration. |
| [`r-packages`](docs/features/r-packages.qmd) | `1.0.1` | Current | Keep ordinary R libraries and isolated renv projects on writable storage. |
| [`renv-cache`](docs/features/renv-cache.qmd) | `1.19.1` | Current | Configure R with renv cache |
| [`repos`](docs/features/repos.qmd) | `3.1.0` | Deprecated | (DEPRECATED: Use the 'utils' feature instead) Installs the 'repos' CLI tool to manage multiple Git repositories. Optionally runs 'repos clone' when the container starts to clone repositories defined in repos.list. |
| [`utils`](docs/features/utils.qmd) | `2.0.0` | Current | Installs Miguel Rodo's utilities like 'repos' and 'setupmjr'. |
<!-- END GENERATED FEATURE CATALOGUE -->

`repos` is retained for backwards compatibility. New configurations should use [`utils`](docs/features/utils.qmd).

## Usage

The catalogue shows the versions in this checkout. Publication is manual.
The example uses the [published 1.2.2 release](https://github.com/MiguelRodo/DevContainerFeatures/tree/feature_utils_1.2.2/src/utils)
to install `repos` and `setupmjr` during the image build.

```json
{
  "image": "mcr.microsoft.com/devcontainers/base:ubuntu",
  "features": {
    "ghcr.io/MiguelRodo/DevContainerFeatures/utils:1.2.2": {}
  }
}
```

Version 1.2.2 checks hashes fetched from the same release as each binary.
For research containers, see the [reproducible build guide](https://miguelrodo.github.io/DevContainerFeatures/features/utils.html#reproducible-builds).
Once `feature_utils_2.0.0` appears in the [published tags](https://github.com/MiguelRodo/DevContainerFeatures/tags),
pin `utils:2.0.0` and commit the Dev Container lockfile. Version 2 verifies the Linux
amd64 and arm64 binaries against [reviewed SHA-256 pins](src/utils/pins.txt).
It never updates tools at startup.

## Keeping documentation in sync

Regenerate the catalogue after feature metadata changes:

```bash
python3 scripts/docs_catalogue.py
```

CI runs the same script with `--check` and also verifies that Quarto navigation and feature option tables match metadata.

## Development

Run tests for all features:

```bash
devcontainer features test --global-scenarios-only .
```

## Publishing

Publishing is manual through `.github/workflows/release.yaml` from `main`. Features are published to:

```text
ghcr.io/MiguelRodo/DevContainerFeatures/<feature-name>
```

## License

See [LICENSE](LICENSE) for details.
