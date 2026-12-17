
# MiguelRodo Utils (utils)

Installs Miguel Rodo's utilities like 'repos' and 'setupmjr'.

## Example Usage

```json
"features": {
    "ghcr.io/MiguelRodo/DevContainerFeatures/utils:2": {}
}
```

## Options

| Options Id | Description | Type | Default Value |
|-----|-----|-----|-----|
| installRepos | Install the 'repos' utility. | boolean | true |
| reposVersion | Version of 'repos' to install. | string | 2.11.0 |
| reposSha256 | Trusted SHA-256 of the Linux repos binary for this architecture. Required for versions outside pins.txt. | string | - |
| installSetupmjr | Install the 'setupmjr' utility. | boolean | true |
| setupmjrVersion | Version of 'setupmjr' to install. | string | 0.20.1 |
| setupmjrSha256 | Trusted SHA-256 of the Linux setupmjr binary for this architecture. Required for versions outside pins.txt. | string | - |
| runOnStart | Automatically run 'repos clone' when the container starts (only applies if installRepos is true). | boolean | false |

Use a full Feature version and commit the Dev Container lockfile for reproducible builds.
Version 2 verifies the Linux binary against the SHA-256 in `pins.txt`.
For versions outside that list, supply a trusted `reposSha256` or
`setupmjrSha256` for the target architecture. See the
[pinning and migration guide](https://github.com/MiguelRodo/DevContainerFeatures/blob/main/docs/features/utils.qmd).

The Feature installs each selected tool into the remote user's `~/.local/bin`.
Run `setupmjr self-update` or `repos self-update` without sudo. A mounted home
gets missing tools from the image, and restarts preserve existing files.


---

_Note: This file was auto-generated from the [devcontainer-feature.json](https://github.com/MiguelRodo/DevContainerFeatures/blob/main/src/utils/devcontainer-feature.json).  Add additional notes to a `NOTES.md`._
