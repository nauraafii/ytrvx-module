"""Validate release configuration and require every configured APK/module."""

import argparse
import re
import tomllib
import zipfile
from pathlib import Path


def expected_outputs(config):
    if config.get("parallel-jobs", 1) != 1:
        raise ValueError("parallel-jobs must be 1 for Morphe")
    if config.get("remove-rv-integrations-checks", False) is not False:
        raise ValueError("remove-rv-integrations-checks must be false for Morphe")
    compression = config.get("compression-level", 9)
    if isinstance(compression, bool) or not isinstance(compression, int) or not 0 <= compression <= 9:
        raise ValueError("compression-level must be an integer between 0 and 9")
    outputs = []
    module_ids = set()
    for name, app in config.items():
        if not isinstance(app, dict):
            continue
        enabled = app.get("enabled", True)
        if not isinstance(enabled, bool):
            raise ValueError(f"{name}: enabled must be a boolean")
        if not enabled:
            continue
        if "riplib" in app and not isinstance(app["riplib"], bool):
            raise ValueError(f"{name}: riplib must be a boolean")
        version = app.get("version", "auto")
        if not isinstance(version, str) or not re.fullmatch(r"[0-9]+(?:\.[0-9]+)+|auto|latest|beta", version):
            raise ValueError(f"{name}: invalid version")
        if version == "auto" and any(app.get(key) for key in
                                     ("included-patches", "excluded-patches", "exclusive-patches")):
            raise ValueError(f"{name}: custom patches require an explicit version")
        for patch_key in ("included-patches", "excluded-patches"):
            patch_val = app.get(patch_key)
            if patch_val and (not isinstance(patch_val, str) or '"' not in patch_val):
                raise ValueError(f"{name}: patch names inside {patch_key} must be quoted")
        if not any(app.get(f"{source}-dlurl") for source in ("archive", "apkmirror", "uptodown")):
            raise ValueError(f"{name}: no APK source configured")
        mode, arch = app.get("build-mode", "apk"), app.get("arch", "all")
        if mode not in ("apk", "module", "both") or arch not in ("all", "arm64-v8a", "arm-v7a", "both"):
            raise ValueError(f"{name}: invalid build-mode or arch")
        app_name = app.get("app-name", name)
        brand = app.get("rv-brand", config.get("rv-brand", "YTRVX"))
        for value in (app_name, brand):
            if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z0-9 _-]+", value):
                raise ValueError(f"{name}: use letters, numbers, spaces, '_' or '-' in output names")
        base_mod_id = app.get("module-prop-name", f"{name.lower().replace(' ', '-')}-jhc")
        if not isinstance(base_mod_id, str) or not re.fullmatch(r"[A-Za-z0-9._-]+", base_mod_id):
            raise ValueError(f"{name}: invalid module-prop-name")
        prefix = f"{app_name.lower()}-{brand.lower()}".replace(" ", "-")
        version = "*" if version in ("auto", "latest", "beta") else version
        for abi in ("arm64-v8a", "arm-v7a") if arch == "both" else (arch,):
            if mode in ("apk", "both"):
                outputs.append(f"{prefix}-v{version}-{abi}.apk")
            if mode in ("module", "both"):
                suffix = "-arm64" if abi == "arm64-v8a" else "-arm" if abi == "arm-v7a" else ""
                mod_id = f"{base_mod_id}{suffix}"
                if mod_id in module_ids:
                    raise ValueError(f"{name}: duplicate module-prop-name '{mod_id}'")
                module_ids.add(mod_id)
                outputs.append(f"{prefix}-magisk-v{version}-{abi}.zip")
    if not outputs or len(outputs) != len(set(outputs)):
        raise ValueError("Enable at least one target and avoid duplicate output names")
    return outputs


def verify_outputs(patterns, directory):
    expected = set()
    for pattern in patterns:
        matches = list(directory.glob(pattern))
        if len(matches) != 1 or not zipfile.is_zipfile(matches[0]):
            raise ValueError(f"Missing, ambiguous or invalid APK/ZIP: {pattern}")
        target = matches[0]
        with zipfile.ZipFile(target) as archive:
            members = set(archive.namelist())
        if target.suffix == ".apk" and "AndroidManifest.xml" not in members:
            raise ValueError(f"APK missing AndroidManifest.xml: {target.name}")
        if target.suffix == ".zip" and not {"module.prop", "base.apk"}.issubset(members):
            raise ValueError(f"Module ZIP missing module.prop or base.apk: {target.name}")
        expected.add(target.name)
    actual = {path.name for path in directory.iterdir() if path.is_file()}
    if actual != expected:
        raise ValueError(f"Unexpected release files: {sorted(actual - expected)}; use a clean build directory")
    return sorted(expected)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--outputs", action="store_true")
    args = parser.parse_args()
    try:
        with Path("config.toml").open("rb") as stream:
            expected = expected_outputs(tomllib.load(stream))
        names = verify_outputs(expected, Path("build")) if args.outputs else expected
    except (OSError, ValueError) as error:
        parser.exit(1, f"Build check failed: {error}\n")
    print(f"Validated {len(names)} expected outputs:")
    print("\n".join(names))


if __name__ == "__main__":
    main()
