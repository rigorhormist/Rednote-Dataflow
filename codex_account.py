"""Codex-managed browser login. Only status and the official login URL reach Swift."""
import asyncio
import json
import os
from pathlib import Path
import re
import signal
import tempfile
from urllib.parse import parse_qs, urlsplit

import writer

SIGN_IN_SECONDS = 180
START_SECONDS = 12
_FAILED = "未能完成 ChatGPT 登录，请重新尝试。"
_TIMEOUT = "登录已超时，请重新登录。"
_NO_CLI = "找不到 Codex，请重新安装 DataFlow 或检查自定义路径。"


def authorization_url(value):
    try:
        if not isinstance(value, str) or not 0 < len(value) <= 8192 or not value.isascii() or any(
                x.isspace() or ord(x) < 32 or x in '\\#' for x in value):
            return False
        url = urlsplit(value)
        if (url.scheme != 'https' or url.hostname != 'auth.openai.com'
                or url.path != '/oauth/authorize'
                or url.port not in (None, 443) or url.username is not None):
            return False
        callbacks = parse_qs(url.query, keep_blank_values=True).get('redirect_uri', [])
        return len(callbacks) == 1 and bool(re.fullmatch(
            r'http://(?:localhost|127\.0\.0\.1):[1-9][0-9]{0,4}/auth/callback', callbacks[0]
        )) and urlsplit(callbacks[0]).port is not None
    except ValueError:
        return False


async def _stop(proc):
    if proc.returncode is not None:
        return
    try:
        os.killpg(proc.pid, signal.SIGTERM)
        await asyncio.wait_for(proc.wait(), 1.5)
    except asyncio.TimeoutError:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    except ProcessLookupError:
        pass
    await proc.wait()


async def _command(cli, personal, *args):
    with tempfile.TemporaryDirectory(prefix='dataflow-status-') as tmp:
        env = writer.cli_env(cli, tmp, personal=personal)
        proc = await asyncio.create_subprocess_exec(
            cli, *args, stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT, cwd=tmp, env=env, start_new_session=True)
        try:
            output, _ = await asyncio.wait_for(proc.communicate(), 6)
            # Output may contain a partially masked API key. Never return or log it.
            return proc.returncode, output.lower()
        finally:
            await _stop(proc)


async def status(*, personal=None):
    cli = writer.find_cli()
    if personal is None:
        personal = writer.personal_login()
    state = dict(available=bool(cli), logged=False, method='none', personal=personal,
                 embedded=bool(cli and cli == writer._APP_CLI))
    # A clean install must not create or populate a shared CLI home.
    if not cli or (not personal and not (Path.home() / '.codex').is_dir()):
        return state
    try:
        code, output = await _command(cli, personal, 'login', 'status')
        if code == 0:
            state.update(logged=True, method='chatgpt' if b'chatgpt' in output else
                         'apiKey' if b'api key' in output or b'api_key' in output else 'other')
        elif b'not logged in' not in output:
            raise RuntimeError("无法确认 Codex 登录状态，请检查版本或自定义路径。")
        return state
    except (OSError, asyncio.TimeoutError):
        raise RuntimeError("无法检查 Codex 登录状态，请重试。") from None


def _send(process, method, seq=None, **params):
    obj = dict(method=method, params=params)
    if seq is not None:
        obj['id'] = seq
    process.stdin.write(json.dumps(obj).encode() + b'\n')


async def _receive(process, seq=None, login=None):
    while True:
        line = await process.stdout.readline()
        if not line:
            raise RuntimeError(_FAILED)
        msg = json.loads(line)
        if not isinstance(msg, dict):
            raise RuntimeError(_FAILED)
        if seq is not None and msg.get('id') == seq:
            if not isinstance(msg.get('result'), dict):
                raise RuntimeError(_FAILED)
            return msg['result']
        if login and msg.get('method') == 'account/login/completed':
            params = msg.get('params')
            if isinstance(params, dict) and params.get('loginId') == login:
                if params.get('success') is not True:
                    raise RuntimeError(_FAILED)
                return params


async def _begin(proc):
    _send(proc, 'initialize', 1, clientInfo=dict(name='dataflow', title='DataFlow', version='1.6.4'))
    await _receive(proc, seq=1)
    _send(proc, 'initialized')
    _send(proc, 'account/login/start', 2, type='chatgpt')
    reply = await _receive(proc, seq=2)
    login = reply.get('loginId')
    url = reply.get('authUrl')
    if (reply.get('type') != 'chatgpt' or not isinstance(login, str) or not 0 < len(login) < 160
            or not authorization_url(url)):
        raise RuntimeError("无法核实 OpenAI 登录地址，请更新 DataFlow 后重试。")
    return login, url


async def _authorize(cli, ready):
    with tempfile.TemporaryDirectory(prefix='dataflow-login-') as tmp:
        env = writer.cli_env(cli, tmp, personal=True)
        proc = await asyncio.create_subprocess_exec(
            cli, 'app-server', '--listen', 'stdio://', stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
            cwd=tmp, env=env, start_new_session=True)
        pending = None
        try:
            pending, url = await asyncio.wait_for(_begin(proc), START_SECONDS)
            if ready.cancelled():
                raise asyncio.CancelledError
            ready.set_result({'url': url})
            await asyncio.wait_for(_receive(proc, login=pending), SIGN_IN_SECONDS)
            pending = None
            checked = await status(personal=True)
            if not checked['logged'] or checked['method'] != 'chatgpt':
                raise RuntimeError(_FAILED)
            (writer.ACCOUNT_HOME / '.dataflow-active').touch(mode=0o600)
            return checked
        finally:
            if pending and proc.returncode is None:
                try:
                    _send(proc, 'account/login/cancel', 3, loginId=pending)
                    await asyncio.wait_for(_receive(proc, seq=3), 0.6)
                except (OSError, ValueError, RuntimeError, asyncio.TimeoutError):
                    pass
            await _stop(proc)


class Accounts:
    """At most one short-lived stdio app-server, never a public listener."""
    def __init__(self):
        self.current = None
        self.lock = asyncio.Lock()

    async def close(self):
        if self.current:
            _, task = self.current
            self.current = None
            if not task.done():
                task.cancel()
            await asyncio.gather(task, return_exceptions=True)

    async def _run(self, cli, ready):
        try:
            return await _authorize(cli, ready)
        except asyncio.TimeoutError:
            return _TIMEOUT
        except RuntimeError as exc:
            return str(exc) if str(exc) in (_FAILED, _TIMEOUT) else "无法建立安全的 ChatGPT 登录，请重试。"
        except Exception:
            return _FAILED
        finally:
            if not ready.done():
                ready.set_result(None)

    async def _login(self, ident):
        async with self.lock:
            if self.current and not self.current[1].done():
                raise ValueError("已有登录在进行，请先完成或取消。")
            cli = writer.find_cli()
            if not cli:
                raise ValueError(_NO_CLI)
            ready = asyncio.get_running_loop().create_future()
            task = asyncio.create_task(self._run(cli, ready))
            self.current = ident, task
        try:
            done, _ = await asyncio.wait([ready, task], return_when=asyncio.FIRST_COMPLETED)
            if ready in done and ready.result():
                return ready.result()
            return await self._wait(ident)
        except asyncio.CancelledError:
            await self._cancel(ident)
            raise

    async def _cancel(self, ident):
        async with self.lock:
            if self.current and self.current[0] == ident:
                await self.close()
        return {'ok': True}

    async def _wait(self, ident):
        if not self.current or self.current[0] != ident:
            raise ValueError("登录已取消或过期，请重新登录。")
        entry = self.current
        try:
            state = await asyncio.shield(entry[1])
            if isinstance(state, str):
                raise ValueError(state)
            return state
        except asyncio.CancelledError:
            if entry[1].cancelled():
                raise ValueError("已取消登录。") from None
            await self._cancel(ident)
            raise
        finally:
            if self.current is entry and entry[1].done():
                self.current = None

    async def _logout(self):
        async with self.lock:
            if self.current and not self.current[1].done():
                raise ValueError("请先完成或取消当前登录。")
            if not writer.personal_login():
                raise ValueError("本机共享登录由 Codex 管理。")
            cli = writer.find_cli()
            if not cli:
                raise ValueError(_NO_CLI)
            try:
                code, _ = await _command(cli, True, 'logout')
                if code:
                    raise ValueError("退出失败，请检查登录状态。")
                (writer.ACCOUNT_HOME / '.dataflow-active').unlink(missing_ok=True)
            except (OSError, asyncio.TimeoutError):
                raise ValueError("暂时无法退出，请重试。") from None
            return await status()

    async def handle(self, op, body):
        if op in ('codexStatus', 'codexLogout'):
            if body:
                raise ValueError("无需提供账号信息。")
            return await (status() if op == 'codexStatus' else self._logout())
        if set(body) != {'id'} or not isinstance(body['id'], str) or not re.fullmatch(
                r'[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12}', body['id']):
            raise ValueError("请重新发起登录。")
        return await {'codexLogin': self._login, 'codexWait': self._wait,
                      'codexCancel': self._cancel}[op](body['id'])
