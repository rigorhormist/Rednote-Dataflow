#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
helper="/Applications/DataFlow.app/Contents/Helpers/DataFlowService.app/Contents/MacOS/DataFlowService"
if [[ -x "$PWD/dist/Standalone/DataFlow.app/Contents/Helpers/DataFlowService.app/Contents/MacOS/DataFlowService" ]]; then
  helper="$PWD/dist/Standalone/DataFlow.app/Contents/Helpers/DataFlowService.app/Contents/MacOS/DataFlowService"
fi
if [[ -x "$helper" ]]; then
  "$helper" --manage stop
else
  .venv/bin/python -B manage.py stop
fi
echo 'DataFlow 后台已停止。保留本机登录信息和记录。'
