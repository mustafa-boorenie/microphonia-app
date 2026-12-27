#!/bin/bash
set -eu
umask 077
cd "$(dirname "$0")/.."
export CLEANUP="${CLEANUP:-automatic}"
if [[ $# -ne 0 || ( "$CLEANUP" != automatic && "$CLEANUP" != openwhispr ) ]]; then
  echo "Usage: CLEANUP=automatic|openwhispr bash Tools/check-memory.sh" >&2
  exit 1
fi
source Tools/local-model.sh
work=$(mktemp -d)
trap 'rm -f "$work/memory"; rmdir "$work"' EXIT
compile_openwhispr Tools/MemoryBench.swift -o "$work/memory"
"$work/memory"
