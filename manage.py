"""Manage only this Mac user's DataFlow launch agent."""
import argparse
import http.client
import json
import os
from pathlib import Path
import plistlib
import re
import socket
import subprocess
import sys
import tempfile
import time


LABEL = "local.dataflow.app"
DOMAIN = f"gui/{os.getuid()}"
TARGET = f"{DOMAIN}/{LABEL}"
HERE = Path(__file__).resolve().parent
PYTHON = HERE / ".venv/bin/python"
SERVER = HERE / "server.py"
PLIST = Path.home() / "Library/LaunchAgents" / f"{LABEL}.plist"
APP_DATA = Path.home() / "Library/Application Support/DataFlow"
FROZEN = bool(getattr(sys, "frozen", False))
# When launched by a packaged app, register that exact helper, even if the
# user has another copy in /Applications or has moved the app to ~/Applications.
BUNDLED = (Path(sys.executable) if FROZEN else
           Path("/Applications/DataFlow.app/Contents/Helpers/DataFlowService.app/Contents/MacOS/DataFlowService"))
USE_BUNDLE = FROZEN or (os.environ.get("DATAFLOW_FROM_SOURCE") != "1"
                        and BUNDLED.is_file() and os.access(BUNDLED, os.X_OK))
DATA = APP_DATA if USE_BUNDLE or (APP_DATA/"dataflow.sqlite").exists() else HERE/"private"
LOG = DATA / "server.log"
HOST, PORT = "127.0.0.1", 18082
AGENT = {
    "Label": LABEL,
    "ProgramArguments": [str(BUNDLED)] if USE_BUNDLE else [str(PYTHON), "-B", "-u", str(SERVER)],
    "WorkingDirectory": str(DATA) if USE_BUNDLE else str(HERE),
    "RunAtLoad": True,
    "KeepAlive": {"SuccessfulExit": False},
    "ThrottleInterval": 10,
    "Umask": 0o077,
    "StandardOutPath": "/dev/null",
    "StandardErrorPath": str(LOG),
}


def launch(*args):
    # launchctl print may include environment variables. Never print its output.
    return subprocess.run(["/bin/launchctl", *args], stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, timeout=30)


def loaded():
    result = launch("print", TARGET)
    if result.returncode:
        return None
    text = result.stdout.decode(errors="replace")
    path = re.search(r"^\s*path = (.+)$", text, re.M)
    if not path or Path(path[1]) != PLIST:
        raise RuntimeError("同名服务由其他配置管理，已保留原服务。")
    pid = re.search(r"^\s*pid = (\d+)$", text, re.M)
    return int(pid[1]) if pid else 0


def healthy():
    # Direct request, no system proxies, redirects, or response text in logs.
    conn = http.client.HTTPConnection(HOST, PORT, timeout=1)
    try:
        conn.request("GET", "/health")
        response = conn.getresponse()
        if response.status != 200:
            return False
        data = json.loads(response.read(4096))
        return isinstance(data, dict) and data.get("service") == "dataflow"
    except (OSError, http.client.HTTPException, ValueError):
        return False
    finally:
        conn.close()


def ready(pid):
    if pid and healthy():
        # A different program could serve the same endpoint on this port.
        return subprocess.run(
            ["/usr/sbin/lsof", "-nP", "-a", "-p", str(pid), f"-iTCP:{PORT}", "-sTCP:LISTEN", "-t"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5
        ).returncode == 0
    return False


def check_port():
    with socket.socket() as sock:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            sock.bind((HOST, PORT))
        except OSError:
            raise RuntimeError(f"{HOST}:{PORT} 已被占用或不可用，未终止其他程序。") from None


def stop():
    if loaded() is not None and launch("bootout", "--wait", TARGET).returncode:
        raise RuntimeError("无法注销 DataFlow，请检查当前用户的 launchd 会话。")
    PLIST.unlink(missing_ok=True)


def start(restart):
    if not USE_BUNDLE and (not PYTHON.is_file() or not os.access(PYTHON, os.X_OK) or not SERVER.is_file()):
        raise RuntimeError("未找到DataFlow脚本或专用 Python 环境。")
    if USE_BUNDLE and not (BUNDLED.is_absolute() and BUNDLED.is_file() and os.access(BUNDLED, os.X_OK)):
        raise RuntimeError("未找到当前应用的后台服务，请重新安装 DataFlow。")
    if DATA.is_symlink() or LOG.is_symlink():
        raise RuntimeError("数据目录或日志是符号链接，请检查路径。")
    # launchd opens the log before server.py can initialize a new source checkout.
    DATA.mkdir(parents=True, exist_ok=True, mode=0o700)
    pid = loaded()
    if pid is not None:
        if not restart and PLIST.is_file() and PLIST.read_bytes() == plistlib.dumps(AGENT) and ready(pid):
            return
        stop()
    check_port()
    PLIST.parent.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=PLIST.parent) as folder:
        tmp = Path(folder) / PLIST.name
        tmp.write_bytes(plistlib.dumps(AGENT))
        tmp.replace(PLIST)
    if launch("bootstrap", DOMAIN, str(PLIST)).returncode:
        raise RuntimeError("DataFlow注册失败，请检查当前用户的 launchd 会话。")
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        if ready(loaded()):
            return
        time.sleep(0.35)
    stop()
    check_port()
    raise RuntimeError(f"DataFlow未通过健康检查，已停止。请检查 {LOG}。")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["start", "stop", "restart", "status"])
    action = parser.parse_args().action
    os.umask(0o077)
    if action == "status":
        pid = loaded()
        if not ready(pid):
            if pid is None:
                check_port()
                raise RuntimeError("DataFlow未启动。")
            raise RuntimeError(f"DataFlow未就绪，请检查 {LOG}。")
    elif action == "stop":
        stop()
        print("DataFlow已停止，已取消登录时自动启动。")
        return
    else:
        start(action == "restart")
    print("DataFlow运行正常。")


def run():
    try:
        main()
    except RuntimeError as exc:
        sys.exit(str(exc))
    except (OSError, subprocess.TimeoutExpired):
        sys.exit("无法管理 DataFlow，请检查 launchd 和本机目录权限。")


if __name__ == "__main__":
    run()
