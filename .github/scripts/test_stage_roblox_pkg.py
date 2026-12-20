import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import stage_roblox_pkg as stage


class StagingTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.repo = self.root / "checkout"
        self.package = self.repo / "packages" / "inspect"
        (self.package / "src").mkdir(parents=True)
        for name in ("default.project.json", "wally.toml", "LICENSE.md"):
            (self.package / name).touch()
        self.shim = self.package / "src" / "Flux.luau"
        self.shim.write_text('return require("@flux")')

    def stage(self, out):
        return stage.stage_package(self.repo, "packages/inspect", out)

    def test_new_and_empty_directories(self):
        for name in ("new", "empty"):
            out = self.root / name
            if name == "empty":
                out.mkdir()
            self.stage(out)
            self.assertEqual((out / "src" / "Flux.luau").read_text(), 'return require("../Flux")')
            self.assertEqual(self.shim.read_text(), 'return require("@flux")')

    def test_overlapping_paths(self):
        for out in (self.repo, self.root, self.package, self.package / "src" / "out"):
            with self.subTest(out=out), self.assertRaisesRegex(RuntimeError, "overlaps"):
                self.stage(out)
        self.assertTrue(self.shim.exists())

    def test_nonempty_output_and_regular_file(self):
        out = self.root / "other"
        out.mkdir()
        file = out / ".keep"
        file.write_text("keep")
        for path in (out, file):
            with self.subTest(path=path), self.assertRaisesRegex(RuntimeError, "new or empty"):
                self.stage(path)
        self.assertEqual(file.read_text(), "keep")

    def test_cli_rejects_symlinks_before_resolution(self):
        target = self.root / "target"
        target.mkdir()
        link = self.root / "link"
        link.symlink_to(target, target_is_directory=True)
        script = self.repo / ".github" / "scripts" / "stage_roblox_pkg.py"
        with patch.object(stage, "__file__", str(script)):
            for path in (link, link / "child"):
                with self.subTest(path=path), self.assertRaisesRegex(RuntimeError, "symlink"):
                    stage.main(["--package", "packages/inspect", "--out", str(path)])
        self.assertEqual(list(target.iterdir()), [])

    def test_allows_symlinked_temp_ancestor_and_rejects_leaf_or_child_symlinks(self):
        # Simulate macOS /var -> /private/var with TMPDIR=/var/folders/T as well as a directly symlinked TMPDIR.
        real_var = self.root / "private" / "var"
        (real_var / "folders" / "T").mkdir(parents=True)
        sym_var = self.root / "var"
        sym_var.symlink_to(real_var, target_is_directory=True)
        macos_tmpdir = sym_var / "folders" / "T"

        with patch.object(stage.tempfile, "gettempdir", return_value=str(macos_tmpdir)):
            staged = self.stage(macos_tmpdir / "stage-pkg")
            self.assertEqual(staged, (real_var / "folders" / "T" / "stage-pkg").resolve())
            self.assertEqual((staged / "src" / "Flux.luau").read_text(), 'return require("../Flux")')

            # Leaf symlink directly at out_dir is still rejected even when pointing at temp.
            leaf_link = macos_tmpdir / "leaf-link"
            leaf_target = self.root / "leaf-target"
            leaf_target.mkdir()
            leaf_link.symlink_to(leaf_target, target_is_directory=True)
            with self.assertRaisesRegex(RuntimeError, "symlink"):
                self.stage(leaf_link)

            # Symlink under temp pointing into repo or filesystem root is rejected.
            repo_link = macos_tmpdir / "repo-link"
            repo_link.symlink_to(self.repo, target_is_directory=True)
            root_link = macos_tmpdir / "root-link"
            root_link.symlink_to(Path("/"), target_is_directory=True)
            for bad in (repo_link, repo_link / "out", root_link / "out"):
                with self.subTest(bad=bad), self.assertRaisesRegex(RuntimeError, "symlink"):
                    self.stage(bad)

        # Directly symlinked $TMPDIR (e.g. /tmp -> /private/tmp) works for child dirs, but not as out_dir itself.
        real_tmp = self.root / "private_tmp"
        real_tmp.mkdir()
        sym_tmp = self.root / "tmp_link"
        sym_tmp.symlink_to(real_tmp, target_is_directory=True)
        with patch.object(stage.tempfile, "gettempdir", return_value=str(sym_tmp)):
            staged = self.stage(sym_tmp / "stage-pkg")
            self.assertEqual(staged, (real_tmp / "stage-pkg").resolve())
            with self.assertRaisesRegex(RuntimeError, "symlink"):
                self.stage(sym_tmp)

    def test_invalid_or_missing_shim_fails_before_touching_out_dir(self):
        # Broken shim (residual @flux token) must not create a new out_dir or populate an empty one.
        self.shim.write_text('local a = require("@flux")\n-- @flux')
        new_out = self.root / "never-created-broken"
        empty_out = self.root / "stays-empty-broken"
        empty_out.mkdir()
        for out in (new_out, empty_out):
            with self.subTest(case="broken", out=out), self.assertRaisesRegex(RuntimeError, "residual @flux"):
                self.stage(out)
        self.assertFalse(new_out.exists())
        self.assertEqual(list(empty_out.iterdir()), [])

        # Missing src/Flux.luau must also fail before touching out_dir.
        self.shim.unlink()
        new_out_missing = self.root / "never-created-missing"
        empty_out_missing = self.root / "stays-empty-missing"
        empty_out_missing.mkdir()
        for out in (new_out_missing, empty_out_missing):
            with self.subTest(case="missing", out=out), self.assertRaisesRegex(RuntimeError, "missing src/Flux.luau"):
                self.stage(out)
        self.assertFalse(new_out_missing.exists())
        self.assertEqual(list(empty_out_missing.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
