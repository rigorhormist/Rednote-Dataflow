#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 022
identity="${1:--}"
scripts/build-xhs.sh
scripts/build-codex.sh
if [[ ! -x .build/freezer/bin/python ]]; then
    uv venv --python .venv/bin/python .build/freezer
fi
uv pip install --python .build/freezer/bin/python -r requirements-freezer.txt
.build/freezer/bin/python -B -m PyInstaller \
    --name DataFlowService --windowed --onedir --noconfirm --log-level WARN \
    --osx-bundle-identifier studio.dataflow.service --target-arch arm64 \
    --distpath .build/helper --specpath .build/freezer-spec --workpath .build/freezer-work \
    --collect-data mcp --collect-data jsonschema_specifications --collect-submodules uvicorn \
    --copy-metadata mcp --copy-metadata uvicorn --copy-metadata starlette --copy-metadata anyio \
    --add-data "$PWD/Resources/WorldCities.json.gz:Resources" --exclude-module tkinter \
    "$PWD/server.py"
helper=".build/helper/DataFlowService.app"
browser_image="$(.venv/bin/python -B -c 'import xhs_browser as b; print(b.verify_archive(b.archive_path()))')"
install -m 644 "$browser_image" "$helper/Contents/Resources/"
plutil -insert LSBackgroundOnly -bool YES "$helper/Contents/Info.plist"
swift build -c release --product DataFlowContent
reader="$helper/Contents/MacOS/DataFlowContent"
install -m 755 "$(swift build -c release --show-bin-path)/DataFlowContent" "$reader"
xcrun strip -S -x "$reader"
codesign --force --options runtime --timestamp=none --sign "$identity" "$reader"
xhs="$helper/Contents/MacOS/xiaohongshu-mcp"
install -m 755 .build/xhs/xiaohongshu-mcp "$xhs"
codesign --force --options runtime --timestamp=none --sign "$identity" "$xhs"
codex="$helper/Contents/MacOS/codex"
install -m 755 .build/codex/codex "$codex"
codesign --force --options runtime --timestamp=none --sign "$identity" "$codex"
codesign --verify --strict "$codex"
if [[ "$identity" == "-" ]]; then
    codesign --force --sign - "$helper"
else
    # Sign from the inside out. All embedded Python modules share the app's team.
    # This is a local installation, not an upload to Apple's notary service.
    frameworks="$helper/Contents/Frameworks"
    find "$frameworks" -type f \( -name '*.so' -o -name '*.dylib' \) \
        -exec codesign --force --options runtime --timestamp=none --sign "$identity" {} +
    codesign --force --options runtime --timestamp=none --sign "$identity" "$frameworks/Python.framework"
    scripts/sign-local.sh "$identity" "$helper"
fi
codesign --verify --deep --strict "$helper"
