
# MiguelRodo Utils (utils)

Installs Miguel Rodo's utilities like 'repos' and 'setupmjr'.

## Example Usage

```json
"features": {
    "ghcr.io/MiguelRodo/DevContainerFeatures/utils:1": {}
}
```

## Options

| Options Id | Description | Type | Default Value |
|-----|-----|-----|-----|
| installRepos | Install the 'repos' utility. | boolean | true |
| reposVersion | Version of 'repos' to install. | string | 2.8.0 |
| installSetupmjr | Install the 'setupmjr' utility. | boolean | true |
| setupmjrVersion | Version of 'setupmjr' to install. | string | 0.10.0 |
| runOnStart | Automatically run 'repos clone' when the container starts (only applies if installRepos is true). | boolean | false |



---

_Note: This file was auto-generated from the [devcontainer-feature.json](https://github.com/MiguelRodo/DevContainerFeatures/blob/main/src/utils/devcontainer-feature.json).  Add additional notes to a `NOTES.md`._
