# YTRVX Configuration

[`config.toml`](config.toml) defines the YTRVX build targets, Morphe bundle and CLI versions, app sources, ABIs, and output modes. The builder reads top-level global settings first, then processes each app table. Any setting defined inside an app table overrides the global default for that target.

See [BUILDING.md](BUILDING.md) for signing setup and build environments.

## Safe change workflow

1. Create a working branch and back up `config.toml` before editing.
2. Change one logical group of settings at a time (for example, `version` or `build-mode`).
3. Confirm that [Morphe Patches](https://github.com/MorpheApp/morphe-patches) lists the target app version as stable and that the APK is available from at least one configured source.
4. Run `python3 scripts/check_build.py` and `python3 -m unittest discover -s scripts` to catch configuration errors early.
5. Run a build (or dispatch `Build Modules` with `dry_run` enabled), inspect `build.md` and workflow logs, and test the resulting APK or module on a device before publishing a release.

## Global values

Place these keys at the top of `config.toml` (before any `[Table]` header) to set defaults across all app targets:

| Option | Default | Allowed values and behavior |
| --- | --- | --- |
| `enable-magisk-update` | `true` | Enables Magisk update metadata (`updateJson`) when running on GitHub Actions (`GITHUB_REPOSITORY` set). Local builds automatically force this to `false`. |
| `parallel-jobs` | `1` | Only `1` is permitted. The Morphe builder runs sequentially; any other value fails validation. |
| `module-author` | `"Naufal"` | Author name written into Magisk/KernelSU module metadata (`module.prop`). |
| `rv-brand` | `"YTRVX"` | Brand prefix used in output filenames and metadata. Only letters, numbers, spaces, `_`, and `-` are allowed. |
| `patches-source` | `"MorpheApp/morphe-patches"` | GitHub `owner/repo` providing the Morphe `.mpp` patch bundle. |
| `patches-version` | `"latest"` | Release tag, `latest`, or `dev`. Pin a reviewed stable tag for reproducible builds. |
| `cli-source` | `"MorpheApp/morphe-desktop"` | GitHub `owner/repo` providing the Morphe Desktop JAR. |
| `cli-version` | `"latest"` | Release tag, `latest`, or `dev`. Pin a tested tag alongside `patches-version`. |
| `dpi` | `"nodpi anydpi"` | Space-separated DPI variants tried when downloading APKs from supported sources. |
| `compression-level` | `9` | Integer from `0` to `9` controlling ZIP compression level (`0` is fastest; `9` gives the smallest ZIP). |
| `remove-rv-integrations-checks` | `false` | Must remain `false` for Morphe `.mpp` bundles; setting `true` fails validation. |

## Per-app values

Each TOML table (such as `[YouTube-Extended]` or `[Music-Extended]`) defines one build target:

| Option | Default | Allowed values and notes |
| --- | --- | --- |
| `enabled` | `true` | Boolean (`true` or `false`). Only enabled tables are built. |
| `app-name` | Table name | Output filename prefix. Only letters, numbers, spaces, `_`, and `-` are allowed. |
| `build-mode` | `"apk"` | `"apk"` (non-root APK), `"module"` (Magisk/KernelSU ZIP), or `"both"`. |
| `version` | `"auto"` | Explicit version (such as `"21.35.448"`), `"auto"`, `"latest"`, or `"beta"`. See [Version selection](#version-selection). |
| `arch` | `"all"` | `"all"` (multi-ABI build), `"arm64-v8a"`, `"arm-v7a"`, or `"both"` (builds `arm64-v8a` and `arm-v7a` separately). |
| `archive-dlurl`, `apkmirror-dlurl`, `uptodown-dlurl` | None | At least one source URL is required. The builder falls back to the next configured source on failure. |
| `included-patches`, `excluded-patches` | None | Single TOML string containing space-separated, double-quoted patch names (for example, `'"Custom branding"'`). Requires an explicit `version`, not `"auto"`. |
| `exclusive-patches` | `false` | Boolean. When `true`, applies only `included-patches` and omits upstream defaults. Requires an explicit `version`. |
| `include-stock` | `true` | Boolean. Bundles the stock APK inside Magisk module ZIPs for more reliable mounting at the cost of a larger archive. |
| `module-author` | Global value | Overrides the global `module-author` for this target only. |
| `riplib` | Auto-detected | Set to `false` to disable ABI library stripping even when the CLI supports `--rip-lib`. |
| `patcher-args` | `""` | Extra CLI arguments forwarded to Morphe Desktop. Verify against Morphe Desktop CLI flags before using. |
| `module-prop-name` | `<table_name>-jhc` | Magisk module `id` in lowercase. Keep this constant across releases so in-place module updates target the same directory. |

## Version selection

| Value | Builder behavior | Recommendation |
| --- | --- | --- |
| Explicit version (e.g., `"21.35.448"`) | Downloads and patches that exact app version. | Recommended for releases after verifying upstream patch support and mirror availability. |
| `"auto"` | Selects the version with the highest patch count reported by the CLI. | Not guaranteed to exist on mirrors or exclude experimental targets. |
| `"latest"` | Downloads the newest stable version from the configured APK source and forces patching. | Useful for testing; may fail if patches do not support that release yet. |
| `"beta"` | Downloads the newest beta version from the configured APK source and forces patching. | Highest risk of broken patches; avoid for routine releases. |

Validation rejects `version = "auto"` whenever `included-patches`, `excluded-patches`, or `exclusive-patches` is configured. Pinning an explicit, upstream-supported version keeps builds reproducible.

## Minimal example

This minimal configuration builds only a non-root YouTube APK using the pinned Morphe tags and an explicit app version:

```toml
patches-source = "MorpheApp/morphe-patches"
patches-version = "v2.5.0"
cli-source = "MorpheApp/morphe-desktop"
cli-version = "v2.6.3"

[YouTube-Extended]
enabled = true
app-name = "YouTube"
build-mode = "apk"
version = "21.35.448"
arch = "all"
excluded-patches = '"Custom branding"'
apkmirror-dlurl = "https://www.apkmirror.com/apk/google-inc/youtube"
archive-dlurl = "https://archive.org/download/jhc-apks/apks/com.google.android.youtube"
```

### Active configuration

The repository [`config.toml`](config.toml) currently configures:

- **Pinned toolchain:** Morphe Patches `v2.5.0` and Morphe Desktop `v2.6.3`.
- **Supported stable targets:** YouTube `21.35.448` (`all`) and YouTube Music `9.35.54` (`arm64-v8a` and `arm-v7a`).
- **Patch overrides:** Excludes `Custom branding` on both apps to preserve stock app names and icons while keeping all other default patches active (`Change header` remains optional and does not replace the logo unless configured).
- **Workflow behavior:** Update `patches-version` and `cli-version` together after reviewing upstream release notes. The manual `CI` workflow triggers a build when the patch bundle changes; use `Build Modules` directly for CLI-only or app-version-only updates.
- **External dependencies:** GitHub Actions are pinned to commit SHAs (updated via weekly Dependabot PRs), while external APK mirrors remain outside this repository's control and may drop older versions.

## Custom patches

Patch names are passed directly to the Morphe CLI, so spelling and casing must match the upstream patch list exactly. Store all selected patch names inside one TOML string, with each name wrapped in double quotes and separated by spaces:

```toml
excluded-patches = '"Custom branding"'
```

If a patch name itself contains a single quote (`'`), use a basic double-quoted TOML string with escaped inner quotes (`\"`) or a multiline literal string (`'''`):

```toml
excluded-patches = "\"Hide 'Get Music Premium'\""
# Equivalent literal TOML syntax:
# excluded-patches = '''"Hide 'Get Music Premium'"'''
```

Test custom selections incrementally: change one patch with pinned app and bundle versions, run a build, and verify the output on a device. Do not manually add or exclude GmsCore/microG patches—the builder manages them automatically based on whether a target produces a non-root APK or a root module.

## References

- [Morphe Patches — patch list and supported versions](https://github.com/MorpheApp/morphe-patches#-patches-list)
- [Morphe Desktop — CLI, JAR, and documentation](https://github.com/MorpheApp/morphe-desktop)
- [Active configuration (`config.toml`)](config.toml)
