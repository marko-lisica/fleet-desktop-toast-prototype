#!/bin/bash
# Build (if needed) and launch a toast variation.
#
# Usage: ./run.sh [style] [position]
#   style:    glass | solid     (default: glass)
#   position: top | bottom | center  (default: top)
#
# Examples:
#   ./run.sh glass top
#   ./run.sh solid center
#
# Each invocation launches a fresh instance (open -n), so you can compare
# several side by side. Click any button (or "Later"/"Close") to dismiss.
set -euo pipefail
cd "$(dirname "$0")"

STYLE="${1:-glass}"
POSITION="${2:-top}"
APP="build/Fleet Toast.app"

if [ ! -d "$APP" ]; then
  ./build-app.sh
fi

open -n "$APP" --args --style "$STYLE" --position "$POSITION"
echo "Launched: style=$STYLE position=$POSITION"
