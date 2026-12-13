Use a full Feature version and commit the Dev Container lockfile for reproducible builds.
Version 2 verifies the Linux binary against the SHA-256 in `pins.txt`.
For versions outside that list, supply a trusted `reposSha256` or
`setupmjrSha256` for the target architecture. See the
[pinning and migration guide](https://github.com/MiguelRodo/DevContainerFeatures/blob/main/docs/features/utils.qmd).
