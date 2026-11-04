"""Actual CLI acceptance against synthetic version files; no project is edited."""
import json
import os
import pathlib
import stat
import subprocess
import sys
import tempfile
import unittest

BINARY = pathlib.Path(sys.argv.pop(1)).resolve()
PATTERN = {"prefix": 'version="', "suffix": '";'}


class VersionCli(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="package-version-test-")
        self.addCleanup(self.temp.cleanup)
        self.root = pathlib.Path(self.temp.name)
        self.config = {"files": [
            {"path": "build.zig.zon", "patterns": [PATTERN]},
            {"path": "src/version.zig", "patterns": [PATTERN]},
            {"path": "docs/releases.txt", "patterns": [PATTERN, {"prefix": "archive=", "suffix": ";"}]},
        ]}
        self.write_config()
        for spec in self.config["files"]:
            path = self.root / spec["path"]
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("before café\n" + "\n".join(
                p["prefix"] + "1.2.3" + p["suffix"] for p in spec["patterns"]
            ) + "\nafter: unrelated 9.9.9\n")
            path.chmod(0o640)

    def write_config(self):
        (self.root / "versions.json").write_text(json.dumps(self.config))

    def snapshot(self):
        return {p["path"]: ((self.root / p["path"]).read_bytes(),
                            stat.S_IMODE((self.root / p["path"]).stat().st_mode))
                for p in self.config["files"] if (self.root / p["path"]).is_file()}

    def run_cli(self, *args, umask=-1):
        return subprocess.run([str(BINARY), "--config", "versions.json", *args],
                              cwd=self.root, capture_output=True, timeout=15, umask=umask)

    def assert_failure_without_writes(self, args, diagnostic=None):
        before = self.snapshot()
        result = self.run_cli(*args)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(result.stdout, b"")
        if diagnostic:
            self.assertIn(diagnostic, result.stderr)
        self.assertEqual(self.snapshot(), before)

    def test_default_and_get_are_read_only(self):
        before = self.snapshot()
        for args in [(), ("get",)]:
            result = self.run_cli(*args)
            self.assertEqual((result.returncode, result.stdout, result.stderr), (0, b"1.2.3\n", b""))
        self.assertEqual(self.snapshot(), before)

    def test_set_replaces_every_marker_and_preserves_other_bytes_and_modes(self):
        before = self.snapshot()
        result = self.run_cli("set", "1.2.4")
        self.assertEqual((result.returncode, result.stdout, result.stderr),
                         (0, b"package version: 1.2.3 -> 1.2.4\n", b""))
        for path, (contents, mode) in self.snapshot().items():
            self.assertEqual(contents, before[path][0].replace(b"1.2.3", b"1.2.4"))
            self.assertEqual(mode, before[path][1])
        self.assertEqual(self.run_cli("get").stdout, b"1.2.4\n")

    def test_same_version_is_idempotent(self):
        before = self.snapshot()
        for _ in range(2):
            result = self.run_cli("set", "1.2.3")
            self.assertEqual((result.returncode, result.stdout, result.stderr),
                             (0, b"package version synchronized at 1.2.3\n", b""))
            self.assertEqual(self.snapshot(), before)

    def test_restrictive_umask_preserves_permissions_on_set_and_rollback(self):
        for spec in self.config["files"]:
            (self.root / spec["path"]).chmod(0o664)
        result = self.run_cli("set", "1.2.4", umask=0o077)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(all(mode == 0o664 for _, mode in self.snapshot().values()), self.snapshot())
        if os.geteuid() == 0:
            self.skipTest("rollback permission failure requires a non-root process")
        before = self.snapshot()
        directory = self.root / "docs"
        directory.chmod(0o555)
        try:
            result = self.run_cli("set", "1.2.5", umask=0o077)
            self.assertEqual(result.returncode, 1)
            self.assertIn(b"earlier writes were rolled back", result.stderr)
            self.assertEqual(self.snapshot(), before)
        finally:
            directory.chmod(0o755)

    def test_mismatch_reports_once_per_file_and_set_repairs(self):
        path = self.root / "docs/releases.txt"
        path.write_bytes(path.read_bytes().replace(b"1.2.3", b"1.2.2"))
        self.assert_failure_without_writes(("get",), b"version: docs/releases.txt (1.2.2) != build.zig.zon (1.2.3)\n")
        result = self.run_cli("set", "1.2.4")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.run_cli().stdout, b"1.2.4\n")
        self.assertNotIn(b"1.2.2", path.read_bytes())

    def test_invalid_versions_fail_before_writing(self):
        for text in ["1.2", "01.2.3", "1.02.3", "1.2.03", "1.2.65536", "1.2.3-beta", "1.2.3+build", "-1.2.3", "1.2.3\n"]:
            with self.subTest(text=text):
                self.assert_failure_without_writes(("set", text), b"invalid version")

    def test_late_invalid_existing_version_fails_before_writing(self):
        path = self.root / "docs/releases.txt"
        path.write_bytes(path.read_bytes().replace(b"1.2.3", b"invalid"))
        self.assert_failure_without_writes(("set", "1.2.4"), b"invalid existing version")

    def test_missing_duplicate_and_empty_markers_fail_before_writing(self):
        path = self.root / "docs/releases.txt"
        original = path.read_bytes()
        for data, diagnostic in [(b"no markers", b"MissingVersion"),
                                 (original + b'version="1.2.3";', b"DuplicateVersionMarker"),
                                 (original.replace(b"1.2.3", b""), b"InvalidVersion")]:
            with self.subTest(diagnostic=diagnostic):
                path.write_bytes(data)
                self.assert_failure_without_writes(("set", "1.2.4"), diagnostic)

    def test_missing_and_oversized_files_fail_before_writing(self):
        path = self.root / "docs/releases.txt"
        path.unlink()
        self.assert_failure_without_writes(("set", "1.2.4"), b"cannot read")
        path.write_bytes(b"x" * (1024 * 1024 + 1))
        self.assert_failure_without_writes(("set", "1.2.4"), b"cannot read")

    def test_late_write_failure_rolls_back_earlier_writes(self):
        if os.geteuid() == 0:
            self.skipTest("permission failure requires a non-root test process")
        directory = self.root / "docs"
        directory.chmod(0o555)
        try:
            self.assert_failure_without_writes(("set", "1.2.4"), b"earlier writes were rolled back")
        finally:
            directory.chmod(0o755)

    def test_invalid_configuration_never_writes(self):
        before = self.snapshot()
        original = json.loads(json.dumps(self.config))
        variants = [[], [original["files"][0], original["files"][0]],
                    [{"path": "../version", "patterns": [PATTERN]}],
                    [{"path": "version", "patterns": []}],
                    [{"path": "version", "patterns": [{"prefix": "", "suffix": ";"}]}]]
        for files in variants:
            with self.subTest(files=files):
                self.config = {"files": files}
                self.write_config()
                result = self.run_cli("set", "1.2.4")
                self.assertEqual(result.returncode, 1)
                self.assertIn(b"invalid file configuration", result.stderr)
                self.config = original
                self.assertEqual(self.snapshot(), before)

    def test_usage_help_and_bad_json(self):
        self.assert_failure_without_writes(("bump", "patch"), b"usage: version")
        help_result = subprocess.run([str(BINARY), "--help"], capture_output=True, timeout=15)
        self.assertEqual(help_result.returncode, 0)
        self.assertIn(b"--config", help_result.stdout)
        (self.root / "versions.json").write_text('{"unknown":1}')
        result = self.run_cli()
        self.assertEqual(result.returncode, 1)
        self.assertIn(b"package-version:", result.stderr)


unittest.main()
