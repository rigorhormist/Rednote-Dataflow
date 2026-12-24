#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-release}"
case "$mode" in
    debug) config=debug ;;
    standalone|release) config=release ;;
    *) echo "Expected debug, standalone or release" >&2; exit 1 ;;
esac
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
swift build -c "$config"
bin="$(swift build -c "$config" --show-bin-path)"
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.build.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/DataFlow.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
install -m 755 "$bin/DataFlow" "$contents/MacOS/DataFlow"
cp scripts/Info.plist "$contents/Info.plist"
if [[ -n "${DATAFLOW_VERSION:-}" ]]; then
    plutil -replace CFBundleVersion -string "$DATAFLOW_VERSION" "$contents/Info.plist"
fi
install -m 644 LICENSE "$contents/Resources/DataFlow-LICENSE.txt"
install -m 644 Resources/Paradev-LICENSE.txt Resources/DockOptics.metal.txt Resources/Bloub-LICENSE.txt Resources/WorldCities-LICENSE.txt Resources/Xiaohongshu-MCP-{LICENSE,NOTICES}.txt Resources/Chromium-NOTICES.txt "$contents/Resources/"
install -m 644 Resources/{Xiaohongshu,Codex}.svg Resources/Account-Logos.txt LOBEHUB-LICENSE "$contents/Resources/"
chmod 644 "$contents/Info.plist"
xcrun actool --compile "$contents/Resources" --app-icon AppIcon --platform macosx \
 --minimum-deployment-target 26.0 --target-device mac --output-partial-info-plist "$stage/icon.plist" \
 --output-format human-readable-text "$PWD/Design/AppIcon.icon"
test -s "$contents/Resources/AppIcon.icns"
test -s "$contents/Resources/Assets.car"
dest="dist/DataFlow.app"
if [[ "$config" == debug ]]; then
    if [[ "${DATAFLOW_VISUAL_TEST:-0}" == 1 ]]; then
        dest=".build/Review/DataFlow.app"
        plutil -replace CFBundleIdentifier -string studio.dataflow.review "$contents/Info.plist"
        plutil -insert LSUIElement -bool YES "$contents/Info.plist"
    else
        scripts/build-xhs.sh
        swift build -c release --product DataFlowContent
        dest=".build/Preview/DataFlow.app"
        plutil -insert DataFlowServiceRoot -string "$PWD" "$contents/Info.plist"
        plutil -replace CFBundleIdentifier -string studio.dataflow.preview "$contents/Info.plist"
    fi
    plutil -remove CFBundleURLTypes "$contents/Info.plist"
    codesign --force --sign - "$app"
else
    # Strip build-machine paths from Swift debug symbols before signing.
    xcrun strip -S -x "$contents/MacOS/DataFlow"
    if [[ "$mode" == standalone ]]; then
        identity=-
        dest="dist/Standalone/DataFlow.app"
    else
        identity="${DATAFLOW_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/ {print $2}')}"
        [[ "$identity" =~ ^[0-9A-Fa-f]{40}$ ]] || { echo '请指定本机 Developer ID Application 签名身份。' >&2; exit 1; }
    fi
    scripts/build-service.sh "$identity"
    install -m 644 Resources/Codex-{LICENSE,NOTICES}.txt "$contents/Resources/"
    mkdir -p "$contents/Helpers"
    ditto .build/helper/DataFlowService.app "$contents/Helpers/DataFlowService.app"
    .venv/bin/python -B scripts/check-service.py "$contents/Helpers/DataFlowService.app/Contents/MacOS/DataFlowService"
    if [[ "$identity" == "-" ]]; then
        codesign --force --sign - "$app"
    else
        scripts/sign-local.sh "$identity" "$app"
        codesign --verify --strict -R='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
    fi
fi
codesign --verify --strict --deep "$app"
mkdir -p "$(dirname "$dest")"
if [[ -d "$dest" ]]; then
  [[ "$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" == "$(plutil -extract CFBundleIdentifier raw "$contents/Info.plist")" ]] || exit 1
  mv "$dest" "$stage/replaced.app"
fi
mv "$app" "$dest"
codesign --verify --strict --deep "$dest"
echo "$PWD/$dest"
