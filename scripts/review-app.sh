#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
export DATAFLOW_VISUAL_TEST=1
export DATAFLOW_REVIEW_FOLDER="${DATAFLOW_REVIEW_FOLDER:-$PWD/.impeccable/review}"
scripts/build-app.sh debug
mkdir -p "$DATAFLOW_REVIEW_FOLDER"
rm -f "$DATAFLOW_REVIEW_FOLDER/.complete"
.venv/bin/python -B scripts/review-data.py
test -s "$DATAFLOW_REVIEW_FOLDER/.complete"
