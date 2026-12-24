"""Exercise the Codex account protocol offline, including actual child process cleanup."""
import asyncio
import json
import os
from pathlib import Path
import shlex
import sys
import tempfile
import unittest
from unittest.mock import patch

with patch("os.umask"), patch.object(Path, "mkdir"):
    import codex_account as account
    import writer


URL = ("https://auth.openai.com/oauth/authorize?response_type=code&state=fixture"
       "&redirect_uri=http%3A%2F%2F127.0.0.1%3A1455%2Fauth%2Fcallback")
REQUEST = {"id": "00112233-4455-6677-8899-aabbccddeeff"}
OTHER = {"id": "10112233-4455-6677-8899-aabbccddeeff"}
SECRET = "PRIVATE-TEST-OUTPUT"

# Deliberately put sensitive-looking text in the fake CLI output. None of it
# should be exposed to the client, including on failure or malformed replies.
FAKE = r'''
import json, os, sys, time
from pathlib import Path

home = Path.home()
session = Path(os.environ['CODEX_HOME']) / 'test-method'
mode = (home / 'mode').read_text()
args = sys.argv[1:]
if args == ['login', 'status']:
    if mode == 'status-error':
        print(SECRET)
        sys.exit(1)
    if not session.exists():
        print('Not logged in')
        sys.exit(1)
    print('Logged in using', session.read_text(), SECRET, file=sys.stderr)
elif args == ['logout']:
    print(SECRET)
    if mode == 'logout-error':
        sys.exit(1)
    session.unlink()
elif args[:3] == ['-a', 'never', 'exec']:
    Path(args[args.index('-o')+1]).write_text(json.dumps({'method': session.read_text()}))
elif args == ['app-server', '--listen', 'stdio://']:
    def send(**message):
        print(json.dumps(message), flush=True)
    def request(method):
        msg = json.loads(input())
        assert msg['method'] == method
        return msg

    init = request('initialize')
    if mode == 'start-timeout':
        time.sleep(30)
    if mode == 'bad-json':
        print(SECRET, flush=True)
        sys.exit(1)
    send(id=init['id'], result={'userAgent':SECRET})
    request('initialized')
    start = request('account/login/start')
    assert start['params'] == {'type':'chatgpt'}
    if mode == 'start-error':
        send(id=start['id'], error={'message':SECRET})
        sys.exit(1)
    url = URL if mode != 'bad-url' else URL.replace('auth.openai.com', 'example.invalid')
    send(id=start['id'], result={'type':'chatgpt','loginId':'pending','authUrl':url,'other':SECRET})
    send(method='account/login/completed', params={'loginId':'unrelated','success':False})
    if mode not in ('pending', 'denied'):
        if mode != 'missing-status':
            session.write_text('API key' if mode == 'wrong-method' else 'ChatGPT')
        send(method='account/login/completed', params={'loginId':'pending','success':True})
    else:
        if mode == 'denied':
            send(method='account/login/completed',
                 params={'loginId':'pending','success':False,'error':SECRET})
        cancel = request('account/login/cancel')
        assert cancel['params'] == {'loginId':'pending'}
        (home / 'cancelled').touch()
        send(id=cancel['id'], result={'status':'canceled'})
    time.sleep(30)
else:
    sys.exit(2)
'''


class AuthorizationURLTests(unittest.TestCase):
    def test_official_endpoint_and_local_callback(self):
        self.assertTrue(account.authorization_url(URL))
        self.assertTrue(account.authorization_url(URL.replace('127.0.0.1%3A1455', 'localhost%3A56147')))
        for value in (
            '', None, 23, URL+'#fragment', URL+'\n', URL+'\\x', URL+'x'*8192,
            URL.replace('https://', 'http://'), URL.replace('auth.', 'auth@auth.'),
            URL.replace('auth.', 'evil.'), URL.replace('.com/', '.com.invalid/'),
            URL.replace('.com/', '.com:445/'), URL.replace('/oauth/authorize', '/redirect'),
            URL.split('&redirect_uri')[0], URL+'&redirect_uri=http://localhost:1555/auth/callback',
            URL.replace('127.0.0.1', 'localhost.invalid'), URL.replace('127.0.0.1', '0.0.0.0'),
            URL.replace('1455', '65536'), URL.replace('1455', '0'), URL.replace('callback','other'),
        ):
            with self.subTest(value=str(value)[:120]):
                self.assertFalse(account.authorization_url(value))


class CodexAccountTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.home = Path(root.name)
        self.shared = self.home / '.codex'
        self.personal = self.home / 'codex-home'
        self.mode = self.home / 'mode'
        self.mode.write_text('normal')
        fake = self.home / 'fake.py'
        fake.write_text(f'URL={URL!r}\nSECRET={SECRET!r}\n'+FAKE)
        self.cli = self.home / 'codex'
        self.cli.write_text(f'#!/bin/sh\nexec {shlex.quote(sys.executable)} -I -B {shlex.quote(str(fake))} "$@"\n')
        self.cli.chmod(0o700)
        self.children = []
        spawn = asyncio.create_subprocess_exec

        async def checked_spawn(executable, *args, **kwargs):
            # Fail closed if discovery ever tries a real CLI or a caller credential.
            self.assertEqual(executable, str(self.cli))
            self.assertTrue(kwargs['start_new_session'])
            env = kwargs['env']
            self.assertEqual(env['HOME'], str(self.home))
            self.assertIn(Path(env['CODEX_HOME']), (self.shared, self.personal))
            self.assertFalse({'OPENAI_API_KEY', 'CODEX_API_KEY', 'DYLD_LIBRARY_PATH'} & env.keys())
            proc = await spawn(executable, *args, **kwargs)
            self.children.append((proc, Path(kwargs['cwd'])))
            return proc

        for override in (
            patch.dict(os.environ, {'HOME':str(self.home), 'PATH':'', 'OPENAI_API_KEY':SECRET,
                                     'CODEX_API_KEY':SECRET, 'DYLD_LIBRARY_PATH':SECRET}, clear=True),
            patch.multiple(writer, ACCOUNT_HOME=self.personal, _CLI_FILE=self.home/'codex-path',
                           _APP_CLI=str(self.cli), _CLI_DIRS=(), _BUNDLED_CLI=str(self.home/'missing')),
            patch.object(asyncio, 'create_subprocess_exec', checked_spawn),
        ):
            override.start()
            self.addCleanup(override.stop)
        self.accounts = account.Accounts()
        self.addAsyncCleanup(self.accounts.close)

    def assert_stopped(self):
        self.assertIsNone(self.accounts.current)
        self.assertTrue(self.children)
        for proc, cwd in self.children:
            self.assertIsNotNone(proc.returncode)
            self.assertFalse(cwd.exists())

    async def begin(self):
        reply = await self.accounts.handle('codexLogin', REQUEST)
        self.assertEqual(reply, {'url':URL})

    async def test_new_install_and_missing_cli(self):
        status = await self.accounts.handle('codexStatus', {})
        self.assertTrue(status['available'] and status['embedded'])
        self.assertFalse(status['logged'] or status['personal'])
        self.assertFalse(self.shared.exists() or self.personal.exists())
        self.cli.unlink()
        self.assertFalse((await account.status())['available'])
        with self.assertRaises(ValueError):
            await self.accounts.handle('codexLogin', REQUEST)
        self.assertEqual(self.children, [])

    async def test_login_uses_app_home_for_analysis_logout_restores_shared(self):
        self.shared.mkdir()
        session = self.shared/'test-method'
        session.write_text('API key')
        shared = await self.accounts.handle('codexStatus', {})
        self.assertEqual(shared, dict(available=True, embedded=True, personal=False,
                                      logged=True, method='apiKey'))
        with self.assertRaises(ValueError):
            await self.accounts.handle('codexLogout', {})
        await self.begin()
        login = await self.accounts.handle('codexWait', REQUEST)
        self.assertEqual(login, {**shared,'personal':True,'method':'chatgpt'})
        self.assertEqual(await account.status(), login)
        self.assertTrue(writer.personal_login())
        self.assertEqual(self.personal.stat().st_mode & 0o777, 0o700)
        self.assertEqual((self.personal/'.dataflow-active').stat().st_mode & 0o777, 0o600)
        _, answer = await writer.run_codex(b'offline', {})
        self.assertEqual(json.loads(answer), {'method':'ChatGPT'})
        self.mode.write_text('logout-error')
        with self.assertRaises(ValueError) as error:
            await self.accounts.handle('codexLogout', {})
        self.assertNotIn(SECRET, str(error.exception))
        self.assertTrue(writer.personal_login())
        self.mode.write_text('normal')
        self.assertEqual(await self.accounts.handle('codexLogout', {}), shared)
        self.assertFalse(writer.personal_login())
        self.assertFalse((self.personal/'test-method').exists())
        self.assertEqual(session.read_text(), 'API key')
        _, answer = await writer.run_codex(b'offline', {})
        self.assertEqual(json.loads(answer), {'method':'API key'})
        self.assert_stopped()

    async def test_reject_extra_parameters_and_invalid_ids(self):
        for operation in ('codexLogout', 'codexStatus'):
            with self.assertRaises(ValueError):
                await self.accounts.handle(operation, REQUEST)
        for operation in ('codexLogin', 'codexWait', 'codexCancel'):
            for body in ({}, {'id':3}, {'id':'a/b'}, {**REQUEST, 'url':URL}, {**REQUEST, 'token':SECRET}):
                with self.subTest(op=operation, keys=body.keys()), self.assertRaises(ValueError):
                    await self.accounts.handle(operation, body)
        self.assertEqual(self.children, [])

    async def test_untrusted_url_or_server_errors_never_reach_client(self):
        for mode in ('bad-url','bad-json','start-error'):
            self.mode.write_text(mode)
            with self.subTest(mode=mode), self.assertRaises(ValueError) as error:
                await self.accounts.handle('codexLogin', REQUEST)
            self.assertNotIn(SECRET, str(error.exception))
            self.assertNotIn('example.invalid', str(error.exception))
            self.assertFalse(writer.personal_login())
            self.assert_stopped()

    async def test_failure_and_unconfirmed_login_keep_shared_session(self):
        self.shared.mkdir()
        (self.shared/'test-method').write_text('ChatGPT')
        for mode in ('denied','missing-status','wrong-method','status-error'):
            self.mode.write_text(mode)
            await self.begin()
            with self.subTest(mode=mode), self.assertRaises(ValueError) as error:
                await self.accounts.handle('codexWait', REQUEST)
            self.assertNotIn(SECRET, str(error.exception))
            self.assertFalse(writer.personal_login())
            self.assert_stopped()
        with self.assertRaises(RuntimeError) as error:
            await account.status()
        self.assertNotIn(SECRET, str(error.exception))
        self.mode.write_text('normal')
        self.assertEqual((await account.status())['method'], 'chatgpt')

    async def test_duplicate_and_unrelated_requests_cannot_replace_pending_login(self):
        self.mode.write_text('pending')
        await self.begin()
        for operation, body in (('codexLogin',OTHER),('codexWait',OTHER),('codexLogout',{})):
            with self.assertRaises(ValueError):
                await self.accounts.handle(operation, body)
        await self.accounts.handle('codexCancel', OTHER)
        self.assertEqual(len(self.children), 1)
        self.assertIsNone(self.children[0][0].returncode)
        waiting = asyncio.create_task(self.accounts.handle('codexWait', REQUEST))
        await asyncio.sleep(0)
        await self.accounts.handle('codexCancel', REQUEST)
        with self.assertRaises(ValueError):
            await waiting
        self.assertTrue((self.home/'cancelled').exists())
        self.assertFalse(writer.personal_login())
        self.assert_stopped()

    async def test_login_timeout_and_cancelled_wait_reap_child(self):
        self.mode.write_text('start-timeout')
        with patch.object(account,'START_SECONDS',0.04), self.assertRaisesRegex(ValueError, '超时'):
            await self.accounts.handle('codexLogin', REQUEST)
        self.assert_stopped()
        self.mode.write_text('pending')
        with patch.object(account,'SIGN_IN_SECONDS',0.04):
            await self.begin()
            with self.assertRaisesRegex(ValueError, '超时'):
                await self.accounts.handle('codexWait', REQUEST)
        self.assert_stopped()
        await self.begin()
        waiting = asyncio.create_task(self.accounts.handle('codexWait', REQUEST))
        await asyncio.sleep(0)
        waiting.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await waiting
        self.assert_stopped()
        self.assertFalse(writer.personal_login())
