#!/bin/bash
# Keep caller paths relative to their original working directory.
set -euo pipefail
umask 077
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -f "$work/score"; rmdir "$work"' EXIT
swiftc -O -swift-version 5 "$root"/Core/*.swift "$root"/Tools/{metrics,TextScore}.swift -o "$work/score"
"$work/score" "$@"
