# YTRVX Maintenance

Reviewed on October 31, 2026. YTRVX is a personal fork built on the [j-hc/revanced-magisk-module](https://github.com/j-hc/revanced-magisk-module) builder and [Morphe Patches](https://github.com/MorpheApp/morphe-patches). Fork changes prioritize build reliability, explicit version pinning, and deterministic release validation.

## Evidence and decisions

| Finding | Evidence | Decision |
| --- | --- | --- |
| Build 11 failed to fetch YouTube `21.13.164` yet still published Music. | [Run 36422651695 logs](https://github.com/nauraafii/ytrvx-module/actions/runs/36422651695): Archive failed, APKMirror returned `403`, and Uptodown returned `404`. | Fail the workflow if any enabled target fails; require every configured output before publishing. |
| Pinned APK versions can disappear from mirrors. | The Archive URL for `21.13.164` returned `404`; [Archive metadata](https://archive.org/metadata/jhc-apks) listed `21.16.256` at the time of inspection. | Updated YouTube to `21.16.256` then, and track the current target in [`config.toml`](../config.toml). |
| Stable and experimental app support differ in Morphe bundles. | [Morphe Patches v1.44.0](https://github.com/MorpheApp/morphe-patches/releases/tag/v1.44.0) added stable support for `21.16.256` while marking `21.38.123` experimental. | Target non-experimental versions for release builds and verify behavior on a device. |
| The upstream builder restricts parallel builds due to CLI issues. | [Upstream `build.sh`](https://github.com/j-hc/revanced-magisk-module/blob/main/build.sh), verified on the review date above. | Run targets sequentially and enforce `parallel-jobs = 1`. |
| Leftover temporary files from failed downloads blocked fallback sources. | The previous `_req` helper waited while a temporary file existed, and error paths did not delete it. | Clean up temporary files on failure so subsequent mirror fallbacks can retry cleanly. |
| Release configuration and output checks do not require the patcher. | Python's standard library provides `tomllib`, `pathlib`, `zipfile`, and `unittest`. | Keep validation scripts in pure standard-library Python with no third-party dependencies. |
| Moving `latest` refs can silently alter the CLI and patch bundle between runs. | [Run 41156457109](https://github.com/nauraafii/ytrvx-module/actions/runs/41156457109) succeeded with Desktop `1.20.0`, Patches `2.0.0`, and YouTube `21.30.216`. | Pin tested Desktop and Patches tags together, review upstream releases manually, and keep GitHub Actions SHA updates in reviewed Dependabot PRs. |
| The `ubuntu-latest` GitHub runner is migrating to Ubuntu 26.04. | The successful October 31 build ran on Ubuntu 24.04.5. | Pin release and check workflows to `ubuntu-24.04` until vendored tools are validated on Ubuntu 26.04. |

## Options considered

- **Update only the APK version:** Resolves an immediate missing-APK failure but does not prevent partial releases later.
- **Use `version = "auto"` for every app:** Reduces manual edits, but selecting by patch count neither guarantees mirror availability nor avoids experimental versions.
- **Add more scraping mirrors:** Improves availability only if the mirror is trustworthy and maintained; extra scrapers introduce more failure modes.
- **Pin versions and validate the full release (chosen):** Requires periodic manual version reviews and causes a single failed target to block publication, keeping releases consistent.

## Update workflow

1. Read the release notes for [Morphe Patches](https://github.com/MorpheApp/morphe-patches/releases) and [Morphe Desktop](https://github.com/MorpheApp/morphe-desktop/releases), separating stable from experimental app targets.
2. Verify that matching stock APKs exist on the configured mirrors. An HTTP `200` status confirms only reachability; still inspect APK signatures and patching logs during the build.
3. Update the pinned `patches-version`, `cli-version`, and app versions in [`config.toml`](../config.toml) and [`CONFIG.md`](../CONFIG.md), then verify `Check builder` passes.
4. Dispatch `Build Modules` manually from the reviewed commit. With the current configuration, a release expects four YouTube Music outputs and two YouTube outputs.
5. Test installation or upgrade, startup, sign-in, and playback on a device before treating a release as verified. Test non-root APKs and root modules separately.

## Future priorities

These improvements are deferred until further validation:

- **Direct APK input with checksum and signature verification:** Helpful when mirrors drop older versions. [Upstream `utils.sh`](https://github.com/j-hc/revanced-magisk-module/blob/main/utils.sh) includes a `direct` source, but arbitrary URLs should never be used without APK signature/hash verification.
- **Reproducible build manifests:** Record the Desktop version, patch bundle version, source APK SHA-256, and commit SHA in a release manifest once CLI output formatting and APK identity checks are verified.
- **Automated update pull requests:** Safer than tracking `latest` directly, once a stable-version filter and compatibility verification are in place.

## Validation limitations

Offline checks verify configuration rules, expected output filenames, and download-failure paths. They do not invoke Morphe or guarantee runtime behavior on Android. `zipfile.is_zipfile` confirms only basic archive structure—it does not verify APK signatures, entry integrity, or app functionality. Run `Build Modules` and test on target devices for end-to-end verification.

Workflow references: [GitHub job summaries](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-commands#adding-a-job-summary), [workflow triggers](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow), and [Morphe Desktop prerequisites](https://github.com/MorpheApp/morphe-desktop#prerequisites).
