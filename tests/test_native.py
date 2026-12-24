"""Exercise the native service boundary without a browser, a login or a network."""
import asyncio
import base64
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import AsyncMock, patch

from test_workspace import server, model
import transport
import xhs_browser
import xhs_runtime


class NativeTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.native = xhs_runtime.NativeXHS(self.base/'native', self.base/'test-helper')
        for flag in (patch.object(xhs_runtime,'PRIVATE',self.base),
                     patch.object(xhs_runtime,'native',self.native)):
            flag.start()
            self.addCleanup(flag.stop)

    async def test_clean_install_is_idle(self):
        with patch.object(xhs_browser, "install", new_callable=AsyncMock) as browser:
            self.assertEqual(await transport.call("status",{}), {"is_logged_in":False})
            with self.assertRaisesRegex(transport.XhsError, "扫码"):
                await transport.read_tool("search_feeds",{"keyword":"无网络"})
            with self.assertRaisesRegex(transport.XhsError, "组件"):
                await transport.call("loginCode",{})
            browser.assert_not_called()
        self.assertFalse(self.native.home.exists())

    def test_external_access_requires_opt_in(self):
        (self.base/"backend-path").write_text("/example")
        self.assertFalse(xhs_runtime.external())
        (self.base/"xhs-mode").write_text("external\n")
        self.assertTrue(xhs_runtime.external())

    async def test_opening_sheet_does_not_wait_for_network_or_refresh_stale_identity(self):
        db=model.Store(':memory:')
        self.addCleanup(db.db.close)
        ws=server.Workspace(db)
        ws.network=AsyncMock()
        local={'localOnly':True}
        async with ws.identity_lock:
            self.assertEqual(await asyncio.wait_for(ws.handle('status',local),1),{'logged':False,'name':''})
            ws.identity={'is_logged_in':True,'username':'测试','user_id':'private'}
            ws.login_time=server.now()
            self.assertEqual(await ws.handle('status',local),{'logged':True,'name':'测试'})
            ws.login_time-=121
            self.assertEqual(await ws.handle('status',local),{'logged':False,'name':''})
        ws.network.assert_not_called()

    def account_workspace(self):
        db=model.Store(':memory:')
        self.addCleanup(db.db.close)
        ws=server.Workspace(db)
        ws.network=AsyncMock(return_value={'is_logged_in':True,'username':'测试','user_id':'private'})
        return ws

    async def test_account_hints_are_local_only_and_never_read_session_contents(self):
        ws=self.account_workspace()
        flags={'localOnly':True,'includeState':True}
        empty={'logged':False,'name':''}
        async with ws.identity_lock:
            self.assertEqual(await asyncio.wait_for(ws.handle('status',flags),1),dict(empty,state='missing'))
            self.native.home.mkdir()
            self.native.cookies.write_bytes(b'placeholder')
            with patch.object(Path,'open',side_effect=AssertionError('local status read a file')):
                self.assertEqual(await ws.handle('status',flags),dict(empty,state='saved'))
                self.assertEqual(await ws.handle('status',{'localOnly':True}),empty)
            self.native.cookies.write_bytes(b'')
            self.assertEqual(await ws.handle('status',flags),dict(empty,state='unknown'))
            self.native.cookies.unlink()
            self.native.cookies.symlink_to(self.base/'unrelated')
            self.assertEqual(await ws.handle('status',flags),dict(empty,state='unknown'))
        ws.network.assert_not_called()

    async def test_account_is_confirmed_only_for_the_same_recent_session(self):
        ws=self.account_workspace()
        flags={'localOnly':True,'includeState':True}
        self.native.home.mkdir()
        self.native.cookies.write_bytes(b'first')
        with patch.object(server,'now',return_value=1500) as clock:
            self.assertEqual(await ws.handle('status',{'refresh':True}),{'logged':True,'name':'测试'})
            clock.return_value=1620
            self.assertEqual(await ws.handle('status',flags),{'state':'checked','logged':True,'name':'测试'})
            clock.return_value=1621
            self.assertEqual(await ws.handle('status',flags),{'state':'saved','logged':False,'name':''})
            await ws.handle('status',{'refresh':True})
            other=self.base/'new'
            other.write_bytes(b'other')
            other.replace(self.native.cookies)
            self.assertEqual(await ws.handle('status',flags),{'state':'saved','logged':False,'name':''})
            ws.network.return_value={'is_logged_in':False,'username':'stale'}
            await ws.handle('status',{'refresh':True})
            self.assertEqual(await ws.handle('status',flags),{'state':'checked','logged':False,'name':''})
            self.native.cookies.unlink()
            self.assertEqual(await ws.handle('status',flags),{'state':'missing','logged':False,'name':''})
        self.assertEqual(ws.network.await_count,3)

    async def test_external_account_never_uses_native_session_or_previous_mode(self):
        ws=self.account_workspace()
        flags={'localOnly':True,'includeState':True}
        self.native.home.mkdir()
        self.native.cookies.write_bytes(b'native')
        await ws.handle('status',{'refresh':True})
        marker=self.base/'xhs-mode'
        marker.write_text('external\n')
        with patch.object(Path,'open',side_effect=AssertionError('local status read a file')):
            self.assertEqual(await ws.handle('status',flags),{'state':'unknown','logged':False,'name':''})
        await ws.handle('status',{'refresh':True})
        self.assertEqual(await ws.handle('status',flags),{'state':'checked','logged':True,'name':'测试'})
        marker.unlink()
        self.assertEqual(await ws.handle('status',flags),{'state':'saved','logged':False,'name':''})
        self.assertEqual(ws.network.await_count,2)

    async def test_refresh_failure_and_late_result_after_relogin_do_not_reconfirm_old_name(self):
        ws=self.account_workspace()
        flags={'localOnly':True,'includeState':True}
        self.native.home.mkdir()
        self.native.cookies.write_bytes(b'original')
        await ws.handle('status',{'refresh':True})
        ws.network.side_effect=transport.XhsError('暂时不可用')
        with self.assertRaises(transport.XhsError):
            await ws.handle('status',{'refresh':True})
        self.assertEqual(await ws.handle('status',flags),{'state':'saved','logged':False,'name':''})
        started=asyncio.Event()
        finish=asyncio.Event()
        async def slow(action,params):
            if action=='loginCode':return {'is_logged_in':True}
            started.set()
            await finish.wait()
            return {'is_logged_in':True,'username':'过时账号'}
        ws.network.side_effect=slow
        pending=asyncio.create_task(ws.handle('status',{'refresh':True}))
        await asyncio.wait_for(started.wait(),1)
        await ws.handle('loginCode',{})
        finish.set()
        await pending
        self.assertEqual(await ws.handle('status',flags),{'state':'saved','logged':False,'name':''})

    async def test_cancelled_request_releases_lock_and_allows_immediate_retry(self):
        db=model.Store(':memory:')
        self.addCleanup(db.db.close)
        ws=server.Workspace(db)
        for op,lock in [('loginCode',ws.login_lock), ('status',ws.identity_lock)]:
            started=asyncio.Event()
            stopped=asyncio.Event()
            async def slow(*args):
                started.set()
                try:
                    await asyncio.Event().wait()
                finally:
                    stopped.set()
            async def disconnect():
                await started.wait()
                self.assertTrue(lock.locked())
                return {'type':'http.disconnect'}
            request=unittest.mock.Mock(receive=disconnect)
            ws.network=slow
            response=await asyncio.wait_for(server.account_request(request,ws.handle(op,{})),1)
            self.assertEqual(response.status_code,499)
            self.assertTrue(stopped.is_set())
            self.assertFalse(lock.locked())
            request.receive=asyncio.Event().wait
            ws.network=AsyncMock(return_value={'is_logged_in':True})
            reply=await asyncio.wait_for(server.account_request(request,ws.handle(op,{})),1)
            self.assertTrue(reply['logged'])

    async def test_queue_time_is_part_of_login_budget(self):
        db=model.Store(':memory:')
        self.addCleanup(db.db.close)
        ws=server.Workspace(db)
        request=unittest.mock.Mock(receive=asyncio.Event().wait)
        with patch.object(transport,'call',new_callable=AsyncMock) as call:
            async with ws.lanes, ws.lanes:
                with self.assertRaisesRegex(transport.XhsError,'超时'):
                    await server.account_request(request,ws.handle('loginCode',{}),timeout=.01)
            self.assertFalse(ws.login_lock.locked())
            call.assert_not_called()

    async def test_browser_rejects_tampered_image_before_mount(self):
        dmg=self.base/'browser.dmg'
        dmg.write_bytes(b'not a disk image')
        with patch.object(xhs_browser, 'archive_path',return_value=dmg), patch.object(xhs_browser,'_run') as runner:
            with self.assertRaisesRegex(xhs_browser.SetupError,'校验'):
                await xhs_browser.install(self.native.home)
            runner.assert_not_called()
        self.assertFalse(xhs_browser.installed(self.native.home))

    async def test_concurrent_starts_one_loopback_service_and_shutdown(self):
        self.native.binary.touch(mode=0o700)
        child=AsyncMock()
        child.pid=321
        child.returncode=None
        child.terminate=unittest.mock.Mock()
        with patch.object(xhs_browser,'installed',return_value=True), \
             patch.object(xhs_browser,'install',new_callable=AsyncMock) as browser, \
             patch.object(xhs_runtime,'_listening',return_value=True), \
             patch.object(asyncio,'create_subprocess_exec',new_callable=AsyncMock,return_value=child) as launch:
            first, second=await asyncio.gather(*(self.native.connect(login=True) for _ in range(2)))
            self.assertEqual(first,second)
            self.assertTrue(first[0].startswith("http://127.0.0.1:"))
            launch.assert_awaited_once()
            browser.assert_awaited_once()
            args,options=launch.await_args
            self.assertIn(first[0].removeprefix('http://'),args)
            token=options["env"]["AUTH_TOKEN"]
            self.assertNotIn(token,repr(args))
            self.assertEqual('Bearer '+token,first[1])
            self.assertEqual(options['stderr'],subprocess.DEVNULL)
            self.assertEqual(options['umask'],0o077)
            self.assertEqual(options['env']['COOKIES_PATH'],str(self.native.home/'session.json'))
            self.assertEqual(options['env']['HOME'],str(self.native.home))
            self.assertNotIn("CODEX_HOME",options['env'])
            self.assertEqual(self.native.home.stat().st_mode & 0o777,0o700)
            await self.native.close()
            await self.native.close()
            child.terminate.assert_called_once()
            self.assertIsNone(self.native.endpoint)

    def test_process_must_own_exact_loopback_listener(self):
        for sample,want in ((b'p50\nf10\nn127.0.0.1:6789\n',True),(b'p50\nf10\nn*:6789\n',False),
                            (b'p51\nn127.0.0.1:6789',False),(b'p50\nn127.0.0.1:6790',False)):
            with patch.object(subprocess,'run',return_value=subprocess.CompletedProcess([],0,sample)):
                self.assertEqual(xhs_runtime._listening(50,6789),want)

    async def test_scan_does_not_create_a_new_browser_on_every_poll(self):
        db=model.Store(':memory:')
        self.addCleanup(db.db.close)
        ws=server.Workspace(db)
        self.native.home.mkdir()
        self.native.cookies.write_bytes(b'fixture')
        image="data:image/png;base64,"+base64.b64encode(b'\x89PNG\r\n\x1a\nfixture').decode()
        ws.network=AsyncMock(side_effect=[
            {'img':image, 'is_logged_in':False,'timeout':'4m0s','extra':'not public'},
            {'is_logged_in':True,'username':'用户','user_id':'private'},
        ])
        self.assertEqual(await ws.handle('loginCode',{}),{'image':image,'expires':240})
        for _ in range(2):
            self.assertEqual(await ws.handle('status',{'refresh':True,'polling':True}),{'logged':False,'name':''})
        self.assertEqual(ws.network.await_count,1)
        self.native.cookies.write_bytes(b'new fixture')
        self.assertEqual(await ws.handle('status',{'refresh':True,'polling':True}),{'logged':True,'name':'用户'})
        self.assertEqual(ws.network.await_count,2)
        with self.assertRaises(ValueError):
            await ws.handle("loginCode",{"url":"forbidden"})

    def test_reject_unsafe_or_expired_challenges(self):
        self.assertEqual(transport.login_code({'is_logged_in':True,'img':'drop'}),{'logged':True})
        for data,timeout in [('https://example.com/qr','1m0s'),('data:image/svg+xml;base64,AAA=','2m0s'),
                             ('data:image/png;base64,???','1m0s'),('data:image/png;base64,iVBORw0KGgo=','0s'),
                             ('data:image/png;base64,iVBORw0KGgo=','12m0s')]:
            with self.assertRaises(transport.XhsError):
                transport.login_code({'img':data,'timeout':timeout})
