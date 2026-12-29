"""Offline regression checks; run python -m unittest discover -s scripts."""

import tempfile
import tomllib
import unittest
import zipfile
from pathlib import Path

from check_build import expected_outputs, verify_outputs
from release_version import next_version


def write_valid_archive(path):
    with zipfile.ZipFile(path, "w") as archive:
        if path.suffix == ".apk":
            archive.writestr("AndroidManifest.xml", "fixture")
        elif path.suffix == ".zip":
            archive.writestr("module.prop", "id=fixture\n")
            archive.writestr("base.apk", "fixture")


class BuildChecks(unittest.TestCase):
    def test_release_versions(self):
        self.assertEqual(next_version(["v100", "8", "20", "3"]), 21)
        self.assertEqual(next_version([]), 1)
        with self.assertRaises(ValueError):
            next_version(["2147483647"])

    def test_active_config_uses_stable_morphe_and_excludes_branding(self):
        config_path = Path(__file__).parent.parent / "config.toml"
        with config_path.open("rb") as stream:
            config = tomllib.load(stream)

        self.assertRegex(config["patches-version"], r"^v\d+\.\d+\.\d+$")
        self.assertRegex(config["cli-version"], r"^v\d+\.\d+\.\d+$")
        for app_name in ("Music-Extended", "YouTube-Extended"):
            with self.subTest(app=app_name):
                self.assertEqual(
                    config[app_name]["excluded-patches"],
                    '"Custom branding"',
                )
                self.assertNotIn("included-patches", config[app_name])
                self.assertFalse(config[app_name].get("exclusive-patches", False))

    def setUp(self):
        self.config = {"YouTube": {"version": "21.16.256", "build-mode": "both",
                                   "archive-dlurl": "https://example.org/apks"}}

    def test_complete_release(self):
        names = expected_outputs(self.config)
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            for name in names:
                write_valid_archive(directory / name)
            self.assertEqual(verify_outputs(names, directory), sorted(names))

    def test_partial_release_is_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            names = expected_outputs(self.config)
            write_valid_archive(directory / names[0])
            with self.assertRaises(ValueError):
                verify_outputs(names, directory)

    def test_html_download_is_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            names = expected_outputs(self.config)
            for name in names:
                (directory / name).write_text("<html>download failed</html>")
            with self.assertRaises(ValueError):
                verify_outputs(names, directory)

    def test_missing_zip_members_are_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            names = expected_outputs(self.config)
            for name in names:
                with zipfile.ZipFile(directory / name, "w") as archive:
                    archive.writestr("empty.txt", "missing manifest/module files")
            with self.assertRaises(ValueError):
                verify_outputs(names, directory)

    def test_abi_expansion(self):
        self.config["YouTube"]["arch"] = "both"
        self.assertEqual(len(expected_outputs(self.config)), 4)

    def test_invalid_config(self):
        for change in ({"enabled": False}, {"enabled": "false"}, {"arch": "typo"},
                       {"version": "auto", "included-patches": '"Some patch"'},
                       {"excluded-patches": "Unquoted patch"},
                       {"riplib": "false"},
                       {"module-prop-name": "bad id"}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                expected_outputs({"YouTube": self.config["YouTube"] | change})
        for top_change in ({"remove-rv-integrations-checks": True},
                           {"compression-level": 10},
                           {"compression-level": True}):
            with self.subTest(top_change=top_change), self.assertRaises(ValueError):
                expected_outputs(self.config | top_change)

    def test_duplicate_module_prop_name_is_rejected(self):
        cfg = {
            "AppOne": self.config["YouTube"] | {"module-prop-name": "shared-id"},
            "AppTwo": self.config["YouTube"] | {"app-name": "Other", "module-prop-name": "shared-id"},
        }
        with self.assertRaises(ValueError):
            expected_outputs(cfg)

    def test_stale_release_files_are_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            names = expected_outputs(self.config)
            for name in names + ["old.apk"]:
                write_valid_archive(directory / name)
            with self.assertRaises(ValueError):
                verify_outputs(names, directory)


if __name__ == "__main__":
    unittest.main()
