"""Staging and build folders must never delete anything they do not own.

    python -m unittest discover -s experiments/system

Needs neither ModelSim nor Quartus.
"""
import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import compare
import lockstep
import netlist
import variants
from compare import quartus_build

INVALID = ["", ".", "..", "../../../docs", "..\\..\\docs", "logic/../../x", "logic+../../..", "logic+",
           "+logic", "logic ", "logic\n", "nosuch", "logic+nosuch", "C:/Windows/Temp/x", "C:x",
           "/tmp/x", "\\\\server\\share", str(Path.home())]


def link(target, path):
    """A junction on Windows, which needs no extra rights, else a symbolic link."""
    if sys.platform == "win32":
        import _winapi
        _winapi.CreateJunction(str(target), str(path))
    else:
        os.symlink(target, path, target_is_directory=True)


class Sandbox(unittest.TestCase):
    """ROOT/build moves to a temporary folder. outside/ holds data of somebody else."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.build = self.root / "build"
        self.out = self.build / "experiments" / "system"
        self.outside = self.root / "outside"
        self.foreign = self.build / "evidence"
        for folder in (self.out, self.outside / "tree", self.outside / "seed1", self.foreign):
            folder.mkdir(parents=True)
        self.markers = [self.outside / "keep", self.outside / "tree" / "keep",
                        self.outside / "seed1" / "keep", self.foreign / "keep"]
        for marker in self.markers:
            marker.write_text("keep")
        for patch in (mock.patch.object(compare, "OUT", self.out),
                      mock.patch.object(quartus_build, "ROOT", self.root)):
            patch.start()
            self.addCleanup(patch.stop)

    def tearDown(self):
        for marker in self.markers:
            self.assertTrue(marker.is_file(), f"{marker} was deleted")

    def refused(self, call, *args, message="", **kwargs):
        """The call must stop before the first deletion or copy."""
        with mock.patch.object(shutil, "rmtree") as rmtree, mock.patch.object(shutil, "copytree") as copytree:
            with self.assertRaises(SystemExit) as stop:
                call(*args, **kwargs)
        rmtree.assert_not_called()
        copytree.assert_not_called()
        self.assertIn(message, str(stop.exception))


class Stage(Sandbox):
    def test_invalid_variant(self):
        for name in INVALID:
            with self.subTest(name=name):
                self.refused(compare.stage, name)

    def test_invalid_folder(self):
        for label in INVALID:
            if label and label not in ("nosuch", "logic+nosuch"):   # valid as folder names
                with self.subTest(label=label):
                    self.refused(compare.stage, "logic", folder=label, message="invalid staging folder")

    def test_every_mode_checks_the_name(self):
        for name in INVALID:
            with self.subTest(name=name):
                self.refused(compare.simulate, name, None)
                self.refused(compare.fit, (name, 1))
                self.refused(lockstep.check, name, [1])
                self.refused(netlist.check, (name, 1))

    def test_one_bad_name_stops_the_whole_command(self):
        for module, argv in ((compare, ["sim", "logic", "../x"]), (compare, ["fit", "logic", "../x"]),
                             (compare, ["stage", "logic", "../x"]), (compare, ["faults", "raw_out_exposed", "../x"]),
                             (lockstep, ["rf_sync", "../x"]), (netlist, ["logic", "../x"])):
            with self.subTest(argv=argv), mock.patch.object(sys, "argv", ["x", *argv]):
                self.refused(module.main, message="unknown")

    def test_links(self):
        link(self.outside, self.out / "logic")
        self.refused(compare.stage, "logic", message="link")
        (self.out / "dsp_mult").mkdir()
        link(self.outside / "tree", self.out / "dsp_mult" / "tree")
        self.refused(compare.stage, "dsp_mult", message="link")
        (self.out / "rf_sync").mkdir()
        link(self.foreign, self.out / "rf_sync" / "tree")   # inside build, but not ours
        self.refused(compare.stage, "rf_sync", message="link")

    def test_bad_peer_stops_before_deletion(self):
        for ref in ("no-such-ref", "--output=x", ""):
            with self.subTest(ref=ref):
                self.refused(compare.peer_files, ref, message="unknown git ref")
        self.refused(compare.stage, "logic", peer="no-such-ref", message="unknown git ref")

    def test_valid_names_replace_only_their_copy(self):
        neighbour = self.out / "logic" / "seed1" / "keep"
        neighbour.parent.mkdir(parents=True)
        neighbour.write_text("keep")
        for name in compare.DEFAULT:
            with self.subTest(name=name):
                stale = self.out / name / "tree" / "stale"
                stale.parent.mkdir(parents=True)
                stale.write_text("old")
                tree = compare.stage(name)
                self.assertEqual(tree, self.out / name / "tree")
                self.assertFalse(stale.exists())
                self.assertTrue((tree / "rtl/top/processor.vhd").is_file())
        self.assertTrue(neighbour.is_file())

    def test_labels_of_all_modes_are_valid(self):
        for label in ([f"lockstep_{n}" for n in lockstep.EXPECTED] + [f"netlist_{n}" for n in compare.DEFAULT]
                      + [f"fault_{n}" for n in variants.FAULTS]):
            self.assertEqual(compare.staging_path(label), self.out / label / "tree")


class BuildFolder(Sandbox):
    def test_outside_build(self):
        for out in (self.root, self.build, self.outside, self.build / ".." / "outside", Path("/")):
            with self.subTest(out=out):
                self.refused(quartus_build.clean, out, message="inside")

    def test_folder_of_somebody_else(self):
        self.refused(quartus_build.clean, self.foreign, message="did not create")
        self.refused(quartus_build.clean, self.build / "experiments", message="did not create")
        self.refused(quartus_build.clean, self.foreign / "keep", message="is a file")

    def test_links(self):
        link(self.outside, self.build / "link")
        self.refused(quartus_build.clean, self.build / "link", message="inside")
        self.refused(quartus_build.clean, self.build / "link" / "seed1", message="inside")
        link(self.foreign, self.build / "seed1")
        self.refused(quartus_build.clean, self.build / "seed1", owned=True, message="link")
        self.refused(quartus_build.clean, self.build / "seed1", message="did not create")

    def test_link_inside_an_owned_folder_is_removed_not_followed(self):
        out = quartus_build.clean(self.build / "new")
        link(self.outside, out / "link")
        quartus_build.clean(out)
        self.assertFalse((out / "link").exists())

    def test_new_empty_and_own_folders(self):
        out = self.build / "new"
        quartus_build.clean(out)
        (out / "old.rpt").write_text("old")
        self.assertEqual(quartus_build.clean(out), out)
        self.assertFalse((out / "old.rpt").exists())
        empty = self.build / "empty"
        empty.mkdir()
        self.assertEqual(quartus_build.clean(empty), empty)


if __name__ == "__main__":
    unittest.main()
