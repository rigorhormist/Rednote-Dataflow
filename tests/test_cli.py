"""Offline CLI discovery and execution with a disposable home and fake CLI."""
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

with patch("os.umask"), patch.object(Path, "mkdir"):
    import writer


class CodexCLITests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.config = self.home / "DataFlow" / "codex-path"
        self.config.parent.mkdir()
        self.system = self.home / "Homebrew" / "bin"
        self.bundle = self.home / "ChatGPT.app" / "codex"
        for override in (
            patch.dict(os.environ, {"HOME": str(self.home), "PATH": ""}, clear=True),
            patch.object(writer, "_CLI_FILE", self.config),
            patch.object(writer, "_CLI_DIRS", (str(self.system),)),
            patch.object(writer, "_BUNDLED_CLI", str(self.bundle)),
        ):
            override.start()
            self.addCleanup(override.stop)

    def executable(self, path, script="exit 1"):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("#!/bin/sh\n" + script + "\n", encoding="utf-8")
        path.chmod(0o700)
        return str(path)

    def test_explicit_overrides_for_shell_and_background_service(self):
        self.executable(self.bundle)
        self.executable(self.system / "codex")
        configured = self.executable(self.home / "My CLI" / "codex")
        self.config.write_text(configured + "\n")
        self.assertEqual(writer.find_cli(), configured)
        os.environ["DATAFLOW_CODEX_CLI"] = self.executable(self.home / "custom")
        self.assertEqual(writer.find_cli(), os.environ["DATAFLOW_CODEX_CLI"])

    def test_invalid_override_never_runs_a_different_installation(self):
        self.executable(self.bundle)
        inactive = self.home / "inactive"
        inactive.touch(mode=0o600)
        for value in ("", "codex", "./codex", "https://example.org/codex", str(self.home),
                      str(inactive), str(self.bundle) + "\n--version", str(self.home / "missing")):
            with self.subTest(value=value):
                self.config.write_text(value)
                self.assertIsNone(writer.find_cli())
        self.config.unlink()
        self.config.symlink_to(inactive)
        self.assertIsNone(writer.find_cli())
        self.config.unlink()
        self.config.write_text(str(self.bundle))
        os.environ["DATAFLOW_CODEX_CLI"] = "relative/codex"
        self.assertIsNone(writer.find_cli())

    def test_launchd_locations_absolute_path_then_bundled_fallback(self):
        self.assertIsNone(writer.find_cli())
        self.executable(self.bundle)
        directory = self.home / "versioned node" / "bin"
        custom = self.executable(directory / "codex")
        os.environ["PATH"] = ":.:" + os.path.relpath(directory)
        self.assertEqual(writer.find_cli(), str(self.bundle))
        os.environ["PATH"] += ":" + str(directory)
        self.assertEqual(writer.find_cli(), custom)
        local = self.executable(self.home / ".local/bin/codex")
        self.assertEqual(writer.find_cli(), local)
        system = self.executable(self.system / "codex")
        self.assertEqual(writer.find_cli(), system)

    async def test_missing_executable_never_starts_a_process(self):
        with patch("asyncio.create_subprocess_exec") as start:
            self.assertIsNone(writer.find_cli())
            with self.assertRaisesRegex(RuntimeError, "关键词搜索"):
                await writer.run_codex(b"offline", {})
            start.assert_not_called()

    async def test_fake_cli_receives_only_isolated_environment_and_session(self):
        cli = self.executable(self.home / "CLI tools" / "codex", r'''
set -eu
test "$1 $2 $3" = "-a never exec"
test "$CODEX_HOME" = "$HOME/.codex"
test "$DATAFLOW_SESSION" = "test-token"
test -z "${OPENAI_API_KEY-}${DATAFLOW_CODEX_CLI-}${DYLD_LIBRARY_PATH-}"
test "$PATH" != "/unrelated"
test "${PWD##*/}" = "empty"
while [ "$1" != "-o" ]; do shift; done
test "$3" = "-"
printf '%s' '{"reply":"ok"}' > "$2"
printf '%s\n' '{"type":"turn.completed"}'
''')
        os.environ.update(DATAFLOW_CODEX_CLI=cli, PATH="/unrelated",
                          OPENAI_API_KEY="dummy", DYLD_LIBRARY_PATH="dummy")
        events, answer = await writer.run_codex(
            b"offline", writer.SCHEMA, extra_env={"DATAFLOW_SESSION": "test-token", "PATH": "/unrelated"}
        )
        self.assertEqual(writer._parse(events, answer), "ok")

    async def test_incompatible_cli_stops_without_retry(self):
        os.environ["DATAFLOW_CODEX_CLI"] = self.executable(
            self.home / "codex", 'echo "unknown feature" >&2\nexit 1'
        )
        with self.assertRaisesRegex(RuntimeError, "关键词搜索"):
            await writer.run_codex(b"offline", {})
