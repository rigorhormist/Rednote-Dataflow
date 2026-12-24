#!/bin/bash
# Build the local Apple Silicon helper, including DataFlow's login fix.
# No global Go installation, user configuration, account or browser required.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

# xpzouying/xiaohongshu-mcp v2.8.0. The Go archive checksum comes from
# https://go.dev/dl/?mode=json and go.mod requires Go 1.27.4 or later.
commit=795641f9ef051d8514b0ded54caf5a1658ce01b2
source_sha=ad788a92e7cb350bd08e2629aaaa95eb22715edc750b810d2fd491f23874bbc7
toolchain=go1.27.5.darwin-arm64.tar.gz
toolchain_sha=fc3e42ad253316ca380b8c79650e5949a2070035240bcba14020400eef19d2b0
cache="$PWD/.build/xhs-native"
output="$cache/xiaohongshu-mcp"
fix="$PWD/scripts/xhs-login.patch"
recipe="$PWD/scripts/build-xhs-native.sh"
stamp="$cache/build.sha256"
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo '请在 Apple Silicon Mac 上原生运行构建脚本。' >&2
    exit 1
fi
for directory in .build "$cache" "$cache/home" "$cache/gopath" "$cache/cache" "$cache/tmp"; do
    [[ ! -L "$directory" ]] || { echo "拒绝在符号链接中构建 $directory" >&2; exit 1; }
    mkdir -p "$directory"
done
for file in "$output" "$stamp"; do
    [[ ! -L "$file" && ( ! -e "$file" || -f "$file" ) ]] ||
        { echo '构建目标必须是普通文件。' >&2; exit 1; }
done
[[ -f "$fix" && -s "$fix" && ! -L "$fix" ]] || { echo '缺少 scripts/xhs-login.patch。' >&2; exit 1; }

# The recipe pins the exact source and toolchain. A changed recipe, patch or
# executable invalidates this local cache. Never use a cached digest as a path.
inputs() {
    /usr/bin/shasum -a 256 "$recipe" "$fix" | /usr/bin/awk '{print $1}'
}
manifest() {
    printf '%s\n' "$input_sha"
    /usr/bin/shasum -a 256 "$1" | /usr/bin/awk '{print $1}'
}
input_sha="$(inputs)"
if [[ -x "$output" && -f "$stamp" ]] && manifest "$output" | /usr/bin/cmp -s - "$stamp" &&
        /usr/bin/codesign --verify --strict "$output"; then
    echo "$output"
    exit 0
fi
work="$(mktemp -d "$cache/work.XXXXXXXX")"
trap '/usr/bin/find "$work" -depth -delete' EXIT

check_digest() {
    [[ -f "$1" && ! -L "$1" ]] &&
        printf '%s  %s\n' "$2" "$1" | /usr/bin/shasum -a 256 -c --status
}

fetch() {
    local file="$cache/$1" url="$2" digest="$3"
    [[ ! -L "$file" && ! -d "$file" ]] || { echo "无效的缓存文件 $file" >&2; exit 1; }
    if check_digest "$file" "$digest"; then return; fi
    echo "正在获取 $1…" >&2
    /usr/bin/curl --disable --fail --silent --show-error --location \
        --proto '=https' --proto-redir '=https' --connect-timeout 20 --max-time 300 \
        --retry 2 --retry-all-errors --output "$work/download" "$url"
    check_digest "$work/download" "$digest" || { echo "$1 的 SHA-256 校验失败。" >&2; exit 1; }
    mv "$work/download" "$file"
}

fetch upstream.zip "https://codeload.github.com/xpzouying/xiaohongshu-mcp/zip/$commit" "$source_sha"
fetch "$toolchain" "https://go.dev/dl/$toolchain" "$toolchain_sha"
# Extract only the module and its single embedded asset. The archive includes
# unrelated examples with filenames that macOS unzip cannot always represent.
/usr/bin/unzip -oq "$cache/upstream.zip" '*.go' '*/go.mod' '*/go.sum' \
    '*/browser/browser_version.txt' '*/LICENSE' -d "$work"
/usr/bin/tar -xzf "$cache/$toolchain" -C "$work"
cd "$work/xiaohongshu-mcp-$commit"
/usr/bin/shasum -a 256 go.mod go.sum > "$work/inputs.sha256"
cp xiaohongshu/login.go "$work/original.go"
/usr/bin/patch -f -F 0 -p1 -i "$fix" xiaohongshu/login.go
if /usr/bin/cmp -s xiaohongshu/login.go "$work/original.go"; then
    echo '登录补丁未生效。' >&2
    exit 1
fi

run_go() {
    /usr/bin/env -i HOME="$cache/home" PATH="$work/go/bin:$PATH" TMPDIR="$cache/tmp" \
        GOENV=off GOWORK=off GOTOOLCHAIN=local GOOS=darwin GOARCH=arm64 CGO_ENABLED=0 \
        GOPATH="$cache/gopath" GOCACHE="$cache/cache" GOPROXY=https://proxy.golang.org \
        "$work/go/bin/go" "$@"
}
run_go mod download
run_go mod verify
run_go build -mod=readonly -trimpath -buildvcs=false -ldflags='-s -w -buildid=' -o "$work/mcp" .
/usr/bin/shasum -a 256 -c "$work/inputs.sha256"
/usr/bin/codesign --verify --strict "$work/mcp"
[[ "$(inputs)" == "$input_sha" ]] || { echo '构建期间脚本或补丁有变动，请重新运行。' >&2; exit 1; }
chmod 755 "$work/mcp"
manifest "$work/mcp" > "$work/build.sha256"
mv "$work/mcp" "$output"
mv "$work/build.sha256" "$stamp"
echo "$output"
