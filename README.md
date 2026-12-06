# YTRVX

YTRVX is a personal configuration and build setup for patching YouTube and YouTube Music with [Morphe Patches](https://github.com/MorpheApp/morphe-patches) and [Morphe Desktop](https://github.com/MorpheApp/morphe-desktop). It is forked from [j-hc/revanced-magisk-module](https://github.com/j-hc/revanced-magisk-module) and adds pinned versions, release validation, and updated workflow automation while relying on the upstream builder and module template.

## Downloads and installation

Prebuilt files are published on the [Releases](https://github.com/nauraafii/ytrvx-module/releases) page. Select the asset that matches your installation type and CPU architecture:

- **Non-root APK (`*.apk`):** Install directly on unrooted devices. Requires [GmsCore](https://github.com/ReVanced/GmsCore/releases) or [MicroG-RE](https://github.com/MorpheApp/MicroG-RE/releases) for Google sign-in.
- **Root module (`*-magisk-*.zip`):** Flash in Magisk or KernelSU to mount the patched app over the stock installation.
- **Architecture suffix (`all`, `arm64-v8a`, `arm-v7a`):** Choose `arm64-v8a` for modern 64-bit Android devices, `arm-v7a` for older 32-bit devices, or `all` when a multi-ABI build is provided.
- **Checksums (`SHA256SUMS.txt`):** Included in each release to verify file integrity before installation.

> [!NOTE]
> Android prevents updating an existing APK with one signed by a different key. Back up your app data before uninstalling an existing copy if a signature mismatch occurs.

## Build manually

1. Edit [`config.toml`](config.toml) to set patch, CLI, and app versions.
2. Configure your signing secrets in the repository settings (see the [build guide](BUILDING.md#repository-secrets)).
3. Run the [Build Modules](https://github.com/nauraafii/ytrvx-module/actions/workflows/build.yml) workflow manually from the `main` branch. Enable `dry_run` to test a build and validate outputs without creating a release.
4. Review the workflow validation summary and generated release assets when the run finishes.

## Documentation

- [BUILDING.md](BUILDING.md): GitHub Actions workflows, repository secrets, local Linux/Termux builds, and keystore creation.
- [CONFIG.md](CONFIG.md): Global and per-app `config.toml` options, version selection rules, and patch filtering syntax.
- [docs/MAINTENANCE.md](docs/MAINTENANCE.md): Engineering decisions, update checklist, and validation limits.

This is a personal project and is not affiliated with Google, Morphe, or j-hc.
