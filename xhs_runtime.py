"""One lazy, authenticated loopback MCP process belonging to this DataFlow service."""
import asyncio
import os
from pathlib import Path
import secrets
import socket
import subprocess
import sys
import time

from model import PRIVATE, ROOT
import xhs_browser


class Unavailable(RuntimeError):
    pass


def external():
    """Legacy installations must explicitly select their existing local service."""
    try:
        return (PRIVATE/"xhs-mode").read_text(encoding="ascii").strip() == "external"
    except FileNotFoundError:
        return False
    except (UnicodeError, OSError):
        raise Unavailable("无法读取小红书服务设置，请检查 xhs-mode。") from None


def executable():
    if getattr(sys, "frozen", False):
        return Path(sys.executable).with_name("xiaohongshu-mcp")
    return ROOT/".build/xhs/xiaohongshu-mcp"


def _listening(pid, port):
    # Check the owner before sending a credential. Never adopt another listener.
    try:
        result = subprocess.run(
            ["/usr/sbin/lsof", "-nP", "-a", "-p", str(pid), "-iTCP:"+str(port),
             "-sTCP:LISTEN", "-Fn"], capture_output=True, timeout=3)
        fields = [v for v in result.stdout.splitlines() if v.startswith((b"p", b"n"))]
        return result.returncode == 0 and fields == [
            f"p{pid}".encode(), f"n127.0.0.1:{port}".encode()]
    except (OSError, subprocess.TimeoutExpired):
        return False


class NativeXHS:
    def __init__(self, home, binary):
        self.home = home
        self.binary = binary
        self.cookies = home/"session.json"
        self.lock = asyncio.Lock()
        self.proc = None
        self.endpoint = None
        self._scan_stamp = None
        self._scan_until = 0

    def stamp(self):
        try:
            info = self.cookies.stat()
            return info.st_mtime_ns, info.st_size
        except OSError:
            return None

    def waiting(self):
        return time.monotonic() < self._scan_until and self.stamp() == self._scan_stamp

    def issued(self, seconds, stamp):
        self._scan_stamp = stamp
        self._scan_until = time.monotonic() + seconds

    def configured(self):
        return self.stamp() is not None and xhs_browser.installed(self.home)

    async def connect(self, *, login=False):
        async with self.lock:
            if self.proc and self.proc.returncode is None and self.endpoint:
                if xhs_browser.installed(self.home):
                    return self.endpoint
                # A cache cleaner may have removed the runtime during a session.
                # Always restore from our payload rather than letting MCP fetch it.
                await self._stop()
            if not login and not self.configured():
                raise Unavailable("请打开「账号管理」，用小红书 App 扫码登录。")
            if not self.binary.is_file() or not os.access(self.binary, os.X_OK):
                raise Unavailable("缺少小红书组件，请重新构建或安装完整的 DataFlow。")
            try:
                self.home.mkdir(mode=0o700, parents=True, exist_ok=True)
                if self.home.is_symlink() or self.cookies.is_symlink():
                    raise Unavailable("小红书数据目录或会话文件异常，已停止启动。")
                self.home.chmod(0o700)
                if login:
                    await xhs_browser.install(self.home)
                await self._start()
                return self.endpoint
            except xhs_browser.SetupError as exc:
                raise Unavailable(str(exc)) from None
            except OSError:
                raise Unavailable("小红书组件无法启动，请检查本机权限和磁盘空间。") from None

    async def _start(self):
        self.endpoint = None
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        tmp = self.home/"tmp"
        tmp.mkdir(mode=0o700, exist_ok=True)
        token = secrets.token_hex(32)
        env = {"HOME":str(self.home), "TMPDIR":str(tmp), "GIN_MODE":"release",
               "PATH":"/usr/bin:/bin:/usr/sbin:/sbin", "LANG":"zh_CN.UTF-8",
               "COOKIES_PATH":str(self.cookies), "AUTH_TOKEN":token}
        self.proc = await asyncio.create_subprocess_exec(
            str(self.binary), "-port", f"127.0.0.1:{port}", "-headless=true",
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            env=env, cwd=self.home, umask=0o077)
        try:
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline and self.proc.returncode is None:
                if await asyncio.to_thread(_listening, self.proc.pid, port) and self.proc.returncode is None:
                    self.endpoint = (f"http://127.0.0.1:{port}", "Bearer "+token)
                    return
                await asyncio.sleep(0.18)
            raise Unavailable("小红书组件未能在本机启动，请重新打开账号页后重试。")
        finally:
            if not self.endpoint:
                await self._stop()

    async def _stop(self):
        proc, self.proc, self.endpoint = self.proc, None, None
        if proc and proc.returncode is None:
            try:
                proc.terminate()
                await asyncio.wait_for(proc.wait(), 6)
            except asyncio.TimeoutError:
                if proc.returncode is None:
                    proc.kill()
                await proc.wait()
            except ProcessLookupError:
                await proc.wait()

    async def close(self):
        async with self.lock:
            await self._stop()


native = NativeXHS(PRIVATE/"xiaohongshu", executable())
