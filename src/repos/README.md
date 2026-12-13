### **IMPORTANT NOTE**
- **This Feature is deprecated, and will no longer receive any further updates/support.**

# Automatically set up multi-repo projects (repos)

(DEPRECATED: Use the 'utils' feature instead) Installs the 'repos' CLI tool to manage multiple Git repositories. Optionally runs 'repos clone' when the container starts to clone repositories defined in repos.list.

## Example Usage

```json
"features": {
    "ghcr.io/MiguelRodo/DevContainerFeatures/repos:3": {}
}
```

## Options

| Options Id | Description | Type | Default Value |
|-----|-----|-----|-----|
| runOnStart | Automatically run 'repos clone' when the container starts. | boolean | false |

## Migrating from the deprecated Feature

Version 3 installs `repos` using the custom APT repository on Debian and Ubuntu.
On other systems it clones a moving Git branch. Set `runOnStart` to `true`
to run `repos clone` when a repository list is present.

For the old authentication and workspace helpers, see the
[version 1 documentation](https://github.com/MiguelRodo/DevContainerFeatures/tree/feature_repos_1.7.0/src/repos).
Use the [migration guide](https://miguelrodo.github.io/DevContainerFeatures/features/repos.html#migration-to-utils)
to move to `utils` with verified binary pins.

## Acknowledgments

This project incorporates code from [AwesomeProject](https://github.com/rocker-org/devcontainer-features), which is licensed under the MIT License.


---

_Note: This file was auto-generated from the [devcontainer-feature.json](https://github.com/MiguelRodo/DevContainerFeatures/blob/main/src/repos/devcontainer-feature.json).  Add additional notes to a `NOTES.md`._
