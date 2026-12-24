#!/bin/bash
# Keep the upstream executable intact in the cache. Sign only the installed copy.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077

version=0.180.0
name="codex-$version-darwin-arm64.tgz"
url="https://registry.npmjs.org/@openai/codex/-/$name"
archive_hash=d1aceda1320d5ef95be559d97745e5d3c9034989377f0840efa3bd6b3c5c0e94
binary_hash=80203a1d83c9e8ec14ae4089f33adc3cd0d9df1007498cb129f14b2fe811316c
cache="$PWD/.build/codex"
for path in "$cache" "$cache/$name" "$cache/codex"; do
    if [[ -L "$path" || ( -e "$path" && "$path" != "$cache" && ! -f "$path" ) ]]; then
        echo "Codex 构建路径已被占用，请检查 $path。" >&2
        exit 1
    fi
done
mkdir -p "$cache"
stage="$(mktemp -d "$cache/.stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

matches_sha256() {
    [[ -f "$1" && "$(/usr/bin/shasum -a 256 "$1" | cut -d ' ' -f 1)" == "$2" ]]
}

if ! matches_sha256 "$cache/codex" "$binary_hash" || [[ ! -x "$cache/codex" ]]; then
    if ! matches_sha256 "$cache/$name" "$archive_hash"; then
        echo "正在下载 Codex CLI $version…"
        /usr/bin/curl --fail --location --show-error --silent --retry 3 --proto '=https' \
            --connect-timeout 20 --max-time 900 --output "$stage/$name" "$url"
        matches_sha256 "$stage/$name" "$archive_hash" || { echo "Codex 压缩包校验失败。" >&2; exit 1; }
        mv -f "$stage/$name" "$cache/$name"
    fi
    /usr/bin/tar -xOf "$cache/$name" package/vendor/aarch64-apple-darwin/bin/codex > "$stage/codex"
    matches_sha256 "$stage/codex" "$binary_hash" || { echo "Codex 可执行文件校验失败。" >&2; exit 1; }
    chmod 755 "$stage/codex"
    mv -f "$stage/codex" "$cache/codex"
fi
/usr/bin/codesign --verify --strict "$cache/codex"
cd "$stage"
mkdir .codex tmp
actual="$(/usr/bin/env -i HOME="$stage" CODEX_HOME="$stage/.codex" TMPDIR="$stage/tmp" \
    PATH=/usr/bin:/bin "$cache/codex" --version)"
[[ "$actual" == "codex-cli $version" ]] || { echo "Codex 版本不匹配。" >&2; exit 1; }
echo "已校验 $actual (macOS arm64)"
