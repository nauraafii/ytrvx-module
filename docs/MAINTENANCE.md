# YTRVX Maintenance

Reviewed October 31, 2026. YTRVX is a personal fork built on [j-hc/revanced-magisk-module](https://github.com/j-hc/revanced-magisk-module) and [Morphe Patches](https://github.com/MorpheApp/morphe-patches), focused on version pinning and strict release checks.

## Evidence and decisions

| Finding | Evidence | Decision |
| --- | --- | --- |
| Build 11 missed YouTube `21.13.164` yet published Music. | [Run 36422651695](https://github.com/nauraafii/ytrvx-module/actions/runs/36422651695): Archive failed, APKMirror `403`, Uptodown `404`. | Fail the workflow if any target fails; require all configured outputs. |
| Pinned APKs can disappear from mirrors. | Archive returned `404` for `21.13.164`; [Archive metadata](https://archive.org/metadata/jhc-apks) had `21.16.256`. | Updated YouTube to `21.16.256` then; track active targets in [`config.toml`](../config.toml). |
| Stable and experimental targets differ. | [Morphe Patches v1.44.0](https://github.com/MorpheApp/morphe-patches/releases/tag/v1.44.0) marked `21.16.256` stable and `21.38.123` experimental. | Pin non-experimental versions for release builds. |
| Upstream restricts parallel builds. | [Upstream `build.sh`](https://github.com/j-hc/revanced-magisk-module/blob/main/build.sh) (Oct 31, 2026). | Run sequentially and enforce `parallel-jobs = 1`. |
| Leftover temp files blocked fallback mirrors. | Previous `_req` waited on temp files without cleanup on failure. | Delete temp files on error so fallbacks retry cleanly. |
| Config/output checks need no third-party deps. | Python stdlib provides `tomllib`, `pathlib`, `zipfile`, `unittest`. | Keep validation scripts pure stdlib Python. |
| `latest` refs silently drift between runs. | [Run 41156457109](https://github.com/nauraafii/ytrvx-module/actions/runs/41156457109) passed with Desktop `1.20.0`, Patches `2.0.0`, YouTube `21.30.216`. | Pin tested Desktop/Patches tags manually; update Actions via Dependabot PRs. |
| `ubuntu-latest` is migrating to Ubuntu 26.04. | Oct 31 release succeeded on Ubuntu 24.04.5. | Pin workflows to `ubuntu-24.04` until vendored tools are verified on 26.04. |

## Update workflow

1. Check [Morphe Patches](https://github.com/MorpheApp/morphe-patches/releases) and [Morphe Desktop](https://github.com/MorpheApp/morphe-desktop/releases) release notes (stable targets only).
2. Confirm stock APKs exist on configured mirrors; inspect signatures and patch logs during the build.
3. Update pinned versions in [`config.toml`](../config.toml) and ensure `Check builder` passes.
4. Dispatch `Build Modules` manually from `main` (4 Music outputs + 2 YouTube outputs with current config).
5. Test install/update, startup, sign-in, and playback on device (APK and root module separately).

## Deferred ideas & validation limits

- **Deferred:** `direct` APK source with hash/signature verification (see [upstream `utils.sh`](https://github.com/j-hc/revanced-magisk-module/blob/main/utils.sh)); build manifest recording input SHA-256s; automated update PRs with stability filtering.
- **Validation limits:** Offline checks verify config schema, output filenames, download-failure paths, and `zipfile.is_zipfile` structure only—not APK signatures, entry integrity, or Android runtime behavior.
