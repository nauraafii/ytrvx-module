# YTRVX

Personal build setup for patching YouTube and YouTube Music with [Morphe Patches](https://github.com/MorpheApp/morphe-patches) and [Morphe Desktop](https://github.com/MorpheApp/morphe-desktop). Forked from [j-hc/revanced-magisk-module](https://github.com/j-hc/revanced-magisk-module) with pinned versions and release validation.

## Downloads

Prebuilt assets are published on [Releases](https://github.com/nauraafii/ytrvx-module/releases):

- **`*.apk`** — Non-root install. Requires [GmsCore](https://github.com/ReVanced/GmsCore/releases) or [MicroG-RE](https://github.com/MorpheApp/MicroG-RE/releases) for sign-in.
- **`*-magisk-*.zip`** — Root module for Magisk or KernelSU.
- **ABI suffix** — `all` (multi-ABI), `arm64-v8a` (64-bit), or `arm-v7a` (32-bit).
- **`SHA256SUMS.txt`** — Checksums for all release files.
- **Provenance** — Verify release assets with `gh attestation verify <file> -R nauraafii/ytrvx-module`.

Android blocks updating an APK signed with a different key. Back up app data before uninstalling if a signature mismatch occurs.

## Manual build

1. Edit [`config.toml`](config.toml).
2. Configure signing secrets in repository settings ([see setup](BUILDING.md#repository-secrets)).
3. Run [Build Modules](https://github.com/nauraafii/ytrvx-module/actions/workflows/build.yml) from `main` (enable `dry_run` to test without publishing).
4. Review the workflow summary and release assets.

## Documentation

- [BUILDING.md](BUILDING.md) — Workflows, secrets, local builds, and keystore setup.
- [CONFIG.md](CONFIG.md) — `config.toml` schema, defaults, and custom patch syntax.
- [docs/MAINTENANCE.md](docs/MAINTENANCE.md) — Design decisions, update checklist, and test limits.

Personal project; unaffiliated with Google, Morphe, or j-hc.
