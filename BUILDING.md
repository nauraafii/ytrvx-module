# YTRVX Build Guide

Build, validate, and release YTRVX via GitHub Actions or a local Bash environment. See [README.md](README.md) for downloads and [CONFIG.md](CONFIG.md) for [`config.toml`](config.toml) options.

## Build paths

| Path | Use case | Behavior |
| --- | --- | --- |
| GitHub Actions | Publish fork releases | Uses repository secrets, creates a new GitHub Release, updates the `update` branch. |
| Local Linux / Termux | Test changes locally | Uses a local PKCS#12 keystore; disables Magisk update URLs. |
| [`build-termux.sh`](build-termux.sh) | Guided Termux build | Installs packages, syncs repo (preserving `config.toml`), outputs to `/sdcard/Download/ytrvx-module`. |

## GitHub Actions

### Repository secrets

Configure under **Settings → Secrets and variables → Actions**:

| Secret | Required | Description |
| --- | --- | --- |
| `YTRVX_KEYSTORE_B64` | Yes | Base64-encoded PKCS#12 keystore for APK signing. |
| `YTRVX_KEYSTORE_PASSWORD` | Yes | Password for both the keystore and the `ytrvx` key entry. |
| `TG_TOKEN` | No | Telegram bot token for release notifications. |
| `TG_CHAT` | No | Telegram chat ID (used when both `TG_*` secrets are set and `dry_run` is `false`). |

Never put secrets or keystores in `config.toml`, commits, logs, or issues.

### Workflows

| Workflow | Trigger | Purpose |
| --- | --- | --- |
| [`Check builder`](.github/workflows/check.yml) | Push/PR to `main`, manual | Offline checks: Java 21, shell syntax, `config.toml` validation, unit tests, download/signature tests. |
| [`Build Modules`](.github/workflows/build.yml) | Manual | Split into read-only `build` (caches verified tools/APKs, compiles `ksu_profile` via NDK, builds & validates) and `publish` (SLSA attestations, GitHub Release, `update` branch). |
| [`CI`](.github/workflows/ci.yml) | Manual | Shallow check (`--config-update`) without Java; triggers `Build Modules` only on patch bundle changes. |

Run `Build Modules` directly for CLI-only or app-version changes (`CI` detects patch bundle changes only). Enable `dry_run` to validate a full build without publishing, updating `update`, or notifying Telegram.

### Release guarantees

- **All-or-nothing:** Any failed target aborts the job before release publication.
- **Least privilege & provenance:** The `build` job runs with `contents: read`, verifies Morphe/APKEditor SHA-256 digests and APK signatures (including split bundles), and wipes the keystore immediately after signing. The `publish` job generates SLSA build attestations (`actions/attest-build-provenance`).
- **Output validation:** `scripts/check_build.py --outputs` verifies archive structure and required members (`AndroidManifest.xml` for APKs; `module.prop` and `base.apk` for modules), rejecting missing or extra files (does not verify Android runtime behavior).
- **Non-reused tags:** `scripts/release_version.py` assigns the next integer tag across both Git tags and GitHub Releases and refuses overwrites.
- **Pinned Actions:** Third-party actions use commit SHAs updated weekly by Dependabot.

## Local checks

Requires Python 3.11+. On Windows:

```powershell
python scripts/check_build.py
python -m unittest discover -s scripts -v
```

On Linux / Termux (`check_downloads.sh` also requires `jq`):

```bash
for s in build.sh utils.sh build-termux.sh scripts/check_downloads.sh; do bash -n "$s" || exit 1; done
for s in revanced-magisk/customize.sh revanced-magisk/service.sh revanced-magisk/uninstall.sh; do sh -n "$s" || exit 1; done
python3 scripts/check_build.py
python3 -m unittest discover -s scripts -v
bash scripts/check_downloads.sh
# After building:
python3 scripts/check_build.py --outputs
```

On `All APK sources failed`, verify the pinned version in `config.toml` is still supported by Morphe and available on a configured mirror (see [docs/MAINTENANCE.md](docs/MAINTENANCE.md)).

## Local build

Prerequisites: Linux/Termux Bash, Java 21+ ([Morphe Desktop prerequisites](https://github.com/MorpheApp/morphe-desktop#prerequisites)), `curl`, `jq`, `zip`, a submodule checkout, and a PKCS#12 keystore with alias `ytrvx` (same password for keystore and entry; see [Java 21 `keytool` docs](https://docs.oracle.com/en/java/javase/21/docs/specs/man/keytool.html)).

```bash
git clone --recurse-submodules https://github.com/nauraafii/ytrvx-module.git
cd ytrvx-module

export YTRVX_KEYSTORE_PATH="/path/to/ytrvx-release.p12"
read -rs -p "Keystore password: " YTRVX_KEYSTORE_PASSWORD
export YTRVX_KEYSTORE_PASSWORD

./build.sh config.toml
```

Artifacts are written to `build/` (Git-ignored). Run `./build.sh clean` to remove `temp/`, `build/`, `logs/`, and `build.md`. Keep your keystore outside the repo and consistent across releases—changing the signing key prevents in-place Android updates.

## Termux helper

[`build-termux.sh`](build-termux.sh) requests storage access, updates Termux packages (`git`, `curl`, `jq`, `openjdk-21`, `zip`) once per month, syncs the repo while preserving `config.toml` (disabling all targets on first clone), runs `./build.sh`, and moves outputs to `/sdcard/Download/ytrvx-module`. Export `YTRVX_KEYSTORE_PATH` and `YTRVX_KEYSTORE_PASSWORD` first, and review the script before running.
