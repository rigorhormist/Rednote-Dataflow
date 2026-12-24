#!/bin/bash
# Stage the compiled helper and the browser payload. The app build signs a copy.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077

scripts/build-xhs-native.sh
output=.build/xhs/xiaohongshu-mcp
if [[ -L .build/xhs || -L "$output" || ( -e "$output" && ! -f "$output" ) ]]; then
    echo "构建路径已被占用，请检查 $output。" >&2
    exit 1
fi
mkdir -p .build/xhs
install -m 755 .build/xhs-native/xiaohongshu-mcp "$output"
.venv/bin/python -B xhs_browser.py
