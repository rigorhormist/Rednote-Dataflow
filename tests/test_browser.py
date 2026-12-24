"""Verify offline extraction with a synthetic app, no login or browser process."""
import asyncio
import gzip
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import xhs_browser as browser


class BrowserTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        work = Path(tmp.name)
        self.home = work / 'New User'
        self.path = work / browser.NAME
        self.app = work / 'fixture' / 'Chromium.app'
        self.binary = self.app.parent / browser.BIN
        self.binary.parent.mkdir(parents=True)
        self.binary.write_bytes(b'offline test fixture')
        self.binary.chmod(0o755)
        (self.app/'link').symlink_to('Contents')
        browser._pack(self.app, self.path)
        data = gzip.decompress(self.path.read_bytes())
        for mock in (patch.object(browser, 'archive_path', return_value=self.path),
                     patch.object(browser, 'ARCHIVE_DIGEST', browser.digest_of(self.path)),
                     patch.object(browser, 'TAR_DIGEST', hashlib.sha256(data).hexdigest()),
                     patch.object(browser, 'TAR_SIZE', len(data))):
            mock.start()
            self.addCleanup(mock.stop)

    def test_reproducible_build_and_cache(self):
        os.utime(self.binary, (1111111111, 1111111111))
        self.binary.chmod(0o700)
        second = self.path.parent/'second.tar.gz'
        browser._pack(self.app, second)
        self.assertEqual(self.path.read_bytes(), second.read_bytes())
        with patch.object(browser, '_run') as run:
            self.assertEqual(browser.build(), self.path)
            run.assert_not_called()

    def test_other_compression_requires_the_exact_tar(self):
        data = gzip.decompress(self.path.read_bytes())
        self.path.write_bytes(gzip.compress(data, compresslevel=1, mtime=0))
        self.assertEqual(browser.verify_archive(self.path), self.path)
        for altered in (data[:-1], data+b'x', b'X'+data[1:]):
            self.path.write_bytes(gzip.compress(altered))
            with self.assertRaisesRegex(browser.SetupError, '校验'):
                browser.verify_archive(self.path)

    def test_corrupt_cache_and_bad_download_are_never_mounted(self):
        self.path.write_bytes(b'bad cache')
        self.path.with_name('Chromium-'+browser.VERSION+'.dmg').write_bytes(b'bad image')

        def bad_download(tool, *args, **kw):
            self.assertEqual(tool, '/usr/bin/curl')
            args[args.index('--output')+1].write_bytes(b'not the pinned browser')

        with patch.object(browser, '_run', side_effect=bad_download):
            with self.assertRaisesRegex(browser.SetupError, '镜像校验'):
                browser.build()
        self.assertFalse(list(self.path.parent.glob('.pack-*')))

    async def test_offline_install_checks_signature_and_reuses_cache(self):
        execute = browser._run
        tools = []

        def offline(tool, *args):
            tools.append(tool)
            if tool == '/usr/bin/tar':
                execute(tool, *args)
            else:
                self.assertEqual(tool, '/usr/bin/codesign')
                self.assertEqual(args[:-1], ('--verify', '--deep', '--strict'))
                self.assertTrue((args[-1]/'link').is_symlink())
                self.assertFalse(browser.cache(self.home).exists())

        with patch.object(browser, '_run', side_effect=offline):
            await browser.install(self.home)
            self.assertTrue(browser.installed(self.home))
            await browser.install(self.home)
        self.assertEqual(tools, ['/usr/bin/tar', '/usr/bin/codesign'])

    async def test_invalid_signature_leaves_no_installation(self):
        execute = browser._run

        def fail_signature(tool, *args):
            if tool == '/usr/bin/tar':
                return execute(tool, *args)
            self.assertEqual(tool, '/usr/bin/codesign')
            raise subprocess.CalledProcessError(1, tool)

        with patch.object(browser, '_run', side_effect=fail_signature):
            with self.assertRaisesRegex(browser.SetupError, '无法安装'):
                await browser.install(self.home)
        self.assertFalse(browser.cache(self.home).exists())
        self.assertFalse(list(browser.cache(self.home).parent.glob('.install-*')))

    async def test_cancel_during_unpack_keeps_lock_until_cleanup(self):
        started=asyncio.Event()
        finish=asyncio.Event()
        async def thread(*args):
            started.set()
            await finish.wait()
            raise browser.SetupError('failed during cleanup')
        with patch.object(asyncio, 'to_thread', side_effect=thread):
            pending=asyncio.create_task(browser.install(self.home))
            await asyncio.wait_for(started.wait(), 1)
            pending.cancel()
            await asyncio.sleep(0)
            self.assertFalse(pending.done())
            finish.set()
            with self.assertRaises(asyncio.CancelledError):
                await asyncio.wait_for(pending, 1)

    async def test_missing_or_swapped_bundle_stops_before_extraction(self):
        self.path.unlink()
        with patch.object(browser, '_run') as run:
            with self.assertRaisesRegex(browser.SetupError, '缺少'):
                await browser.install(self.home)
            self.path.symlink_to(self.binary)
            with self.assertRaisesRegex(browser.SetupError, '校验'):
                await browser.install(self.home)
            run.assert_not_called()
