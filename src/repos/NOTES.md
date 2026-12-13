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
