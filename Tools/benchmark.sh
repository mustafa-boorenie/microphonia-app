#!/bin/bash
set -eu
umask 077
# Preserve caller's working directory so relative references work.
root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ $# -gt 0 ]]; then
  /usr/bin/python3 -B "$root/Tools/reference-audio.py" --validate "$1"
fi
work="$(mktemp -d)"
if [[ "$work" != /* ]]; then work="$PWD/$work"; fi
# A cancelled subprocess may not run its Swift defer blocks.
trap 'rm -f "$work/benchmark" "$work"/benchmark-*; rmdir "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
(
  cd "$root"
  case "${CLEANUP:-apple}" in
    openwhispr|automatic)
      source Tools/local-model.sh
      compile_openwhispr Shared/Audio.swift Tools/metrics.swift Tools/AudioReview.swift "$root/Tools/Benchmark.swift" -o "$work/benchmark";;
    apple|rules)
      xcrun swiftc -swift-version 5 -target arm64-apple-macosx26.0 -O -DAPPLE_CLEANUP Core/*.swift Shared/Audio.swift Tools/metrics.swift Tools/AudioReview.swift "$root/Tools/Benchmark.swift" -o "$work/benchmark";;
    *) echo "Set CLEANUP to openwhispr, automatic, rules or apple." >&2; exit 1;;
  esac
)
BENCHMARK_AUDIO_DIR="$work" "$work/benchmark" "$HOME/Library/Application Support/Wispr Flow/flow.sqlite" "$@"
