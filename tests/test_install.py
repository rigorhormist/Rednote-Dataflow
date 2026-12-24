"""Exercise setup only inside a disposable home. No signing, launchd or network."""
import contextlib
import importlib.util
import os
from pathlib import Path
import plistlib
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]


def load(path):
    spec = importlib.util.spec_from_file_location("_isolated_" + path.stem, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class SetupTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name).resolve()
        self.source = self.home / "project"
        (self.source / "scripts").mkdir(parents=True)
        for name in ("manage.py", "scripts/install-local.py"):
            shutil.copyfile(ROOT / name, self.source / name)
        self.stub(patch.dict(os.environ, {"HOME": str(self.home), "DATAFLOW_FROM_SOURCE": "1"},
                             clear=True))
        self.stub(patch("os.umask"))
        self.stub(patch("subprocess.run", side_effect=self.command))

    def stub(self, p):
        self.addCleanup(p.stop)
        return p.start()

    def command(self, args, **kwargs):
        if args[0] == "pgrep":
            return subprocess.CompletedProcess(args, 1)
        self.assertEqual(args[0], "/usr/bin/ditto")
        self.assertTrue(Path(args[-1]).is_relative_to(self.home))
        if "-k" in args:
            args[-1].write_bytes(b"fake zip")
        else:
            shutil.copytree(args[-2], args[-1])

    def start_agent(self, m):
        self.assertTrue(m.PLIST.is_relative_to(self.home))
        self.assertTrue(m.DATA.is_relative_to(self.home))
        with patch.object(m, "loaded", side_effect=[None, 123]), \
             patch.object(m, "ready", return_value=True), patch.object(m, "check_port"), \
             patch.object(m, "launch", return_value=subprocess.CompletedProcess([], 0)):
            m.start(False)
        return plistlib.loads(m.PLIST.read_bytes())

    def test_source_initializes_private_folder_without_a_database(self):
        m = load(self.source / "manage.py")
        m.PYTHON.parent.mkdir(parents=True)
        m.PYTHON.touch(mode=0o700)
        m.SERVER.touch()
        self.assertFalse(m.DATA.exists())
        agent = self.start_agent(m)
        self.assertEqual(m.DATA, self.source / "private")
        self.assertEqual(m.DATA.stat().st_mode & 0o777, 0o700)
        self.assertFalse(list(m.DATA.iterdir()))
        self.assertEqual(agent["ProgramArguments"], [str(m.PYTHON), "-B", "-u", str(m.SERVER)])

    def test_frozen_registers_its_own_helper_even_with_source_override(self):
        helper = self.home / "My Apps" / "DataFlow.app" / "Contents" / "MacOS" / "DataFlowService"
        helper.parent.mkdir(parents=True)
        helper.touch(mode=0o700)
        with patch.object(sys, "frozen", True, create=True), patch.object(sys, "executable", str(helper)):
            m = load(self.source / "manage.py")
        agent = self.start_agent(m)
        self.assertEqual(agent["ProgramArguments"], [str(helper)])
        self.assertEqual(agent["WorkingDirectory"], str(m.APP_DATA))
        self.assertNotIn("EnvironmentVariables", agent)
        self.assertFalse((self.source / "private").exists())

    def installer(self):
        i = load(self.source / "scripts/install-local.py")
        i.APP = self.home / "Applications/DataFlow.app"
        i.APP.parent.mkdir()
        i.BUILD.mkdir(parents=True)
        (i.BUILD / "version").write_text("new")
        self.assertTrue(all(p.is_relative_to(self.home) for p in
                            (i.ROOT, i.DATA, i.OLD, i.PLIST, i.APP, i.BUILD)))
        self.stub(patch.object(i, "verify", return_value="fake team"))
        self.stub(patch.object(i, "resume", return_value={"running": False}))
        self.stub(patch("builtins.print"))

        def manager(op):
            if op == "start":
                if not (i.DATA / "dataflow.sqlite").exists():
                    self.catalogue(i, i.DATA)
                i.PLIST.parent.mkdir(parents=True, exist_ok=True)
                i.PLIST.write_bytes(plistlib.dumps({"ProgramArguments": [str(i.APP / i.HELPER)]}))
            elif op == "stop":
                i.PLIST.unlink()
            else:
                self.assertEqual(op, "status")

        self.stub(patch.object(i, "manager", side_effect=manager))
        return i

    def catalogue(self, i, folder):
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        path = folder / "dataflow.sqlite"
        with contextlib.closing(sqlite3.connect(path, isolation_level=None)) as db:
            for table in i.TABLES:
                db.execute(f"CREATE TABLE {table}(pin INTEGER, state TEXT)")
            db.execute("INSERT INTO settings VALUES (0,'initialized')")
        return path

    def test_fresh_install_uses_the_service_to_create_its_catalogue(self):
        i = self.installer()
        i.install()
        self.assertFalse(i.OLD.exists())
        self.assertEqual(i.rows(i.DATA / "dataflow.sqlite")["settings"][0], 1)
        self.assertEqual((i.APP / "version").read_text(), "new")
        i.manager.assert_called_once_with("start")

    def test_source_migration_preserves_data_without_external_backend(self):
        i = self.installer()
        path = self.catalogue(i, i.OLD)
        before = i.rows(path)
        for name in ("codex-path", "xhs-mode", "plans.json"):
            (i.OLD / name).write_text("example")
        (i.OLD / "xiaohongshu").mkdir()
        i.install()
        self.assertEqual(i.rows(i.DATA / "dataflow.sqlite"), before)
        self.assertEqual(i.rows(next(i.OLD.glob("backup-native-*/dataflow.sqlite"))), before)
        self.assertTrue((i.OLD / "xiaohongshu").is_dir())
        self.assertFalse((i.DATA / "xiaohongshu").exists())
        self.assertFalse((i.DATA / "backend-path").exists())
        for name in ("codex-path", "xhs-mode", "plans.json"):
            self.assertEqual((i.DATA / name).read_text(), "example")

    def test_upgrade_rolls_back_app_and_restarts_existing_service(self):
        i = self.installer()
        i.APP.mkdir()
        (i.APP / "version").write_text("old")
        i.manager("start")
        original = i.rows(i.DATA / "dataflow.sqlite")
        i.resume.side_effect = [{}, {}, RuntimeError("simulated startup failure")]
        with self.assertRaisesRegex(RuntimeError, "startup failure"):
            i.install()
        self.assertEqual((i.APP / "version").read_text(), "old")
        self.assertTrue(i.PLIST.is_file())
        self.assertEqual(i.rows(i.DATA / "dataflow.sqlite"), original)
        backup = next(i.OLD.glob("backup-native-*"))
        self.assertTrue((backup / "previous.plist").exists())
        self.assertTrue((backup / "DataFlow.zip").exists())
        self.assertEqual(i.rows(backup / "dataflow.sqlite"), original)

    def test_existing_support_files_block_migration(self):
        i = self.installer()
        self.catalogue(i, i.OLD)
        i.DATA.mkdir(parents=True)
        plans = i.DATA / "plans.json"
        plans.write_text("preserve")
        with self.assertRaisesRegex(RuntimeError, "已有内容"):
            i.install()
        self.assertEqual(plans.read_text(), "preserve")
        i.manager.assert_not_called()
