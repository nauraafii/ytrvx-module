# YTRVX Configuration

[`config.toml`](config.toml) defines build targets, pinned Morphe tags, APK mirrors, ABIs, and patch filters. Global keys at the top set defaults; per-app tables override them. Active pinned versions live in [`config.toml`](config.toml).

See [BUILDING.md](BUILDING.md) for signing and build workflows.

## Global values

| Key | Default | Rules / behavior |
| --- | --- | --- |
| `enable-magisk-update` | `true` | Generates Magisk `updateJson` on GitHub Actions (`GITHUB_REPOSITORY` set); forced `false` locally. |
| `parallel-jobs` | `1` | Must be `1` (Morphe builds run sequentially). |
| `module-author` | `"Naufal"` | Author string written to `module.prop`. |
| `rv-brand` | `"YTRVX"` | Output filename/metadata brand (`[A-Za-z0-9 _-]+` only). |
| `patches-source` | `"MorpheApp/morphe-patches"` | GitHub `owner/repo` for `.mpp` patch bundle. |
| `patches-version` | `"latest"` | Release tag, `latest`, or `dev` (pin a stable tag for releases). |
| `cli-source` | `"MorpheApp/morphe-desktop"` | GitHub `owner/repo` for Morphe Desktop JAR. |
| `cli-version` | `"latest"` | Release tag, `latest`, or `dev` (pin alongside `patches-version`). |
| `dpi` | `"nodpi anydpi"` | Space-separated DPI values tried when downloading APKs. |
| `compression-level` | `9` | Integer `0`–`9` for module ZIP compression (set to `3` in active config). |
| `remove-rv-integrations-checks` | `false` | Must be `false` for Morphe `.mpp` bundles. |

## Per-app values

Each TOML table (e.g., `[YouTube-Extended]`, `[Music-Extended]`) defines one target:

| Key | Default | Rules / notes |
| --- | --- | --- |
| `enabled` | `true` | Boolean. Only enabled targets are built. |
| `app-name` | Table name | Output prefix (`[A-Za-z0-9 _-]+` only). |
| `build-mode` | `"apk"` | `"apk"`, `"module"`, or `"both"`. |
| `version` | `"auto"` | Explicit version, `"auto"`, `"latest"`, or `"beta"`. See [Version selection](#version-selection). |
| `arch` | `"all"` | `"all"`, `"arm64-v8a"`, `"arm-v7a"`, or `"both"` (builds `arm64-v8a` and `arm-v7a` separately). |
| `archive-dlurl`, `apkmirror-dlurl`, `uptodown-dlurl` | None | At least one required; tried in fallback order. |
| `included-patches`, `excluded-patches` | None | Single TOML string of space-separated, double-quoted patch names. Requires explicit `version`. |
| `exclusive-patches` | `false` | Boolean. Applies only `included-patches`, omitting defaults. Requires explicit `version`. |
| `include-stock` | `true` | Boolean. Bundles stock APK in module ZIPs for reliable mounting. |
| `module-author` | Global | Overrides global `module-author` for this target. |
| `riplib` | `true` | Boolean. Strips `lib/*` from module `base.apk` and unused ABIs (`x86`/`x86_64`, plus non-target ARM ABI) from APKs via `zip -d`. Set `false` to keep all libs. |
| `patcher-args` | `""` | Extra arguments passed to Morphe Desktop CLI. |
| `module-prop-name` | `<table_name>-jhc` | Lowercase Magisk module ID. Keep constant across releases for in-place updates. |

## Version selection

| Value | Behavior | Notes |
| --- | --- | --- |
| Explicit (e.g. `"21.35.448"`) | Downloads and patches that exact version. | Recommended; verify Morphe stable support and mirror availability first. |
| `"auto"` | Picks the version with the highest CLI patch count. | May not exist on mirrors or may pick experimental targets. Rejected with custom patches. |
| `"latest"` | Downloads newest stable APK from mirror and forces patching. | May fail if patches do not support it yet. |
| `"beta"` | Downloads newest beta APK and forces patching. | Highest risk; avoid for releases. |

## Minimal example

See [`config.toml`](config.toml) for the active pinned toolchain, app versions, and patch overrides (currently excluding `Custom branding` to keep stock names and icons). Format example:

```toml
patches-source = "MorpheApp/morphe-patches"
patches-version = "v2.x.y"
cli-source = "MorpheApp/morphe-desktop"
cli-version = "v2.x.y"

[YouTube-Extended]
enabled = true
app-name = "YouTube"
build-mode = "apk"
version = "21.x.y"
arch = "all"
excluded-patches = '"Custom branding"'
archive-dlurl = "https://archive.org/download/jhc-apks/apks/com.google.android.youtube"
```

## Custom patches

Patch names must match [Morphe Patches](https://github.com/MorpheApp/morphe-patches#-patches-list) exactly. Wrap each name in double quotes inside one TOML string, separated by spaces:

```toml
excluded-patches = '"Custom branding"'
```

If a patch name contains a single quote (`'`), escape inner double quotes in a basic TOML string or use triple single quotes:

```toml
excluded-patches = "\"Hide 'Get Music Premium'\""
# Or: excluded-patches = '''"Hide 'Get Music Premium'"'''
```

Do not manually include or exclude MicroG/GmsCore patches—the builder sets them automatically for non-root APKs vs. root modules.

## References

- [Morphe Patches](https://github.com/MorpheApp/morphe-patches#-patches-list)
- [Morphe Desktop](https://github.com/MorpheApp/morphe-desktop)
- [`config.toml`](config.toml)
