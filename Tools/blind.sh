#!/bin/bash
set -euo pipefail
umask 077
usage() {
  cat <<'USAGE'
Usage:
  bash Tools/blind.sh --install-openwhispr   Download and verify OpenWhispr (529 MB) if needed, then test it
  bash Tools/blind.sh --check-openwhispr     Test the installed model with synthetic text
  bash Tools/blind.sh --check                Test Apple Intelligence with synthetic text
  bash Tools/blind.sh dictations.json dev|holdout|all rules|apple|openwhispr|automatic NEW_OUTPUT_DIR
USAGE
}
compile_apple() {
  export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
  xcrun swiftc -O -swift-version 5 -target arm64-apple-macosx26.0 -DAPPLE_CLEANUP Core/*.swift Shared/Audio.swift Tools/Blind.swift -o "$1"
}
case "${1:-}" in
  -h|--help) usage; exit 0;;
  --check|--check-openwhispr|--install-openwhispr)
    if [[ $# -ne 1 ]]; then usage >&2; exit 1; fi;;
  --*) usage >&2; exit 1;;
  *) if [[ $# -ne 4 ]]; then usage >&2; exit 1; fi;;
esac
if [[ $# = 1 ]]; then
  cd "$(dirname "$0")/.."
  work=$(mktemp -d)
  trap 'rm -f "$work/run"; rmdir "$work"' EXIT
  mode=--check
  if [[ "$1" = --check ]]; then
    compile_apple "$work/run"
  else
    if [[ "$1" = --install-openwhispr ]]; then
      mode=--install-openwhispr
      echo "Preparing the OpenWhispr runtime and compiling the cleanup test…" >&2
    fi
    source Tools/local-model.sh
    compile_openwhispr Tools/Blind.swift -o "$work/run"
  fi
  "$work/run" "$mode"
  exit 0
fi
data="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
mkdir "$4"
out="$(cd "$4" && pwd)"
cd "$(dirname "$0")/.."
case "$3" in
  rules) swiftc -O -swift-version 5 Core/*.swift Tools/Blind.swift -o "$out/run";;
  openwhispr|automatic) source Tools/local-model.sh; compile_openwhispr Tools/Blind.swift -o "$out/run";;
  apple) compile_apple "$out/run";;
  *) exit 2;;
esac
CLEANUP="$3" "$out/run" "$data" "$2" "$out"
