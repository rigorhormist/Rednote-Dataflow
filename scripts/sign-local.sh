#!/bin/bash
set -euo pipefail
identity="$1"
bundle="$2"
for try in 1 2; do
    if codesign --force --options runtime --timestamp --sign "$identity" "$bundle"; then
        exit 0
    fi
done
echo "本机安装使用无时间戳的 Developer ID 签名。" >&2
codesign --force --options runtime --timestamp=none --sign "$identity" "$bundle"
