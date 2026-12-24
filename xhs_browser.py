"""Build a pinned Chromium archive and install it offline on explicit login."""
import asyncio
import gzip
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zlib

VERSION = "148.0.7778.215"
NAME = f"Chromium-{VERSION}.tar.gz"
URL = f"https://cdn.one-world.ai/browsers/{VERSION}/macos-arm64.dmg"
# Original DMG, verified against the publisher's release and the service mirror.
DIGEST = "b72f091e2e1a7583eed389c4b8e3534ed355e568af8c8bbf8fc30a25e23ca679"
# Normalized app from this exact DMG. Alternate zlib builds may encode the
# same tar differently, so allow only an identical uncompressed tar in that case.
ARCHIVE_DIGEST = "580101e33150ac51c6473e78e40729a1a51dbabe00a6d304b02895463c5de6b6"
TAR_DIGEST = "aa7487dd5773b0119ead6cd6e3e53cc6a4de96ce372a8908ff94336e9e4a9132"
TAR_SIZE = 385146880
BIN = Path("Chromium.app/Contents/MacOS/Chromium")


class SetupError(RuntimeError):
    pass


def cache(home):
    return home / "Library/Caches/xiaohongshu-mcp/browser" / VERSION


def installed(home):
    return (cache(home)/BIN).is_file() and os.access(cache(home)/BIN, os.X_OK)


def _run(*args, timeout=45):
    subprocess.run(args, check=True, timeout=timeout, stdin=subprocess.DEVNULL,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                   env={"PATH":"/usr/bin:/bin:/usr/sbin:/sbin"})


def archive_path():
    if getattr(sys, "frozen", False):
        return Path(sys.executable).parent.parent/"Resources"/NAME
    return Path(__file__).resolve().parent/".build/xhs"/NAME


def _digest(stream, expected_size=None):
    digest = hashlib.sha256()
    size = 0
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        size += len(chunk)
        if expected_size is not None and size > expected_size:
            return None
        digest.update(chunk)
    if expected_size is not None and size != expected_size:
        return None
    return digest.hexdigest()


def digest_of(archive):
    with archive.open("rb") as stream:
        return _digest(stream)


def verify_archive(archive):
    if not archive.is_symlink() and archive.is_file() and archive.stat().st_size <= TAR_SIZE:
        if digest_of(archive) == ARCHIVE_DIGEST:
            return archive
        try:
            with gzip.open(archive, "rb") as stream:
                if _digest(stream, TAR_SIZE) == TAR_DIGEST:
                    return archive
        except (OSError, EOFError, zlib.error):
            pass
    raise SetupError("随包浏览器校验未通过，请重新构建或安装 DataFlow。")


def _unpack(archive, target, scratch):
    verify_archive(archive)
    staging = scratch / "ready"
    staging.mkdir(mode=0o700)
    _run("/usr/bin/tar", "--no-xattrs", "--no-mac-metadata", "-xzf", archive, "-C", staging)
    if not (staging/BIN).is_file() or not os.access(staging/BIN, os.X_OK):
        raise SetupError("未找到可用的浏览器，请检查安装包。")
    _run("/usr/bin/codesign", "--verify", "--deep", "--strict", staging/"Chromium.app")
    if target.is_symlink() or target.exists():
        raise SetupError("浏览器缓存目录已存在，未替换其内容。")
    staging.rename(target)


def _install(home):
    target = cache(home)
    target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        archive = archive_path()
        if not archive.is_file():
            raise SetupError("缺少随包浏览器，请重新构建或安装完整的 DataFlow。")
        with tempfile.TemporaryDirectory(prefix=".install-", dir=target.parent) as tmp:
            _unpack(archive, target, Path(tmp))
    except (OSError, subprocess.SubprocessError):
        raise SetupError("无法安装小红书专用浏览器，请检查磁盘空间和系统权限后重试。") from None


async def install(home):
    if not installed(home):
        # A worker thread cannot be cancelled mid-extraction. Keep the runtime
        # lock until the atomic rename or cleanup finishes, even on a quick retry.
        unpack = asyncio.create_task(asyncio.to_thread(_install, home))
        try:
            await asyncio.shield(unpack)
        except asyncio.CancelledError:
            await asyncio.gather(unpack, return_exceptions=True)
            raise


# Only the build script mounts the original disk image or accesses the network.
def _pack(app, archive):
    import tarfile

    def normalize(member):
        member.uid = member.gid = member.mtime = 0
        member.uname = member.gname = ""
        member.mode = 0o755 if member.mode & 0o111 else 0o644
        return member

    # tarfile.add sorts the directory entries and preserves framework symlinks.
    with archive.open("xb") as output, gzip.GzipFile(
            filename="", mode="wb", fileobj=output, compresslevel=5, mtime=0) as stream:
        with tarfile.open(fileobj=stream, mode="w", format=tarfile.PAX_FORMAT) as payload:
            payload.add(app, arcname="Chromium.app", filter=normalize)


def build():
    path = archive_path()
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    image = path.with_name(f"Chromium-{VERSION}.dmg")
    if any(p.is_symlink() or p.is_dir() for p in (path, image)):
        raise SetupError("浏览器构建缓存路径不可用。")
    if path.is_file():
        try:
            return verify_archive(path)
        except SetupError:
            pass  # Regenerate a damaged cache only from the verified DMG.
    scratch = Path(tempfile.mkdtemp(prefix=".pack-", dir=path.parent))
    mount = scratch / "volume"
    try:
        if not image.is_file() or digest_of(image) != DIGEST:
            print("正在获取并校验 Chromium 安装镜像…", flush=True)
            payload = scratch / "browser.dmg"
            _run("/usr/bin/curl", "--disable", "--fail", "--silent", "--location",
                 "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "20",
                 "--retry", "2", "--max-time", "300", "--max-filesize", "150000000",
                 "--output", payload, URL, timeout=950)
            if digest_of(payload) != DIGEST:
                raise SetupError("浏览器镜像校验失败，已停止构建。")
            payload.replace(image)
        print("正在从已校验的镜像准备 Chromium 离线包…", flush=True)
        mount.mkdir()
        _run("/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", mount, image)
        try:
            _pack(mount/"Chromium.app", scratch/NAME)
        finally:
            _run("/usr/bin/hdiutil", "detach", mount, "-quiet")
        verify_archive(scratch/NAME).replace(path)
        return path
    finally:
        if not os.path.ismount(mount):
            shutil.rmtree(scratch, ignore_errors=True)


if __name__ == "__main__":
    try:
        print(build())
    except SetupError as exc:
        sys.exit(str(exc))
    except (OSError, subprocess.SubprocessError):
        sys.exit("无法准备浏览器离线包，请检查网络、磁盘空间和系统权限。")
