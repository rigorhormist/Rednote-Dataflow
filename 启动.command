#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
umask 077
app="/Applications/DataFlow.app"
if [[ -d "$PWD/dist/Standalone/DataFlow.app" ]]; then
    app="$PWD/dist/Standalone/DataFlow.app"
fi
if [[ ! -d "$app" ]]; then
    app="$PWD/.build/Preview/DataFlow.app"
    if [[ ! -d "$app" ]]; then scripts/build-app.sh debug; fi
fi
# The selected app owns its helper. Never start Docker or use a sibling checkout.
open "$app"
