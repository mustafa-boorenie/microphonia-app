#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/tests" "$work/score"; rmdir "$work"' EXIT
swiftc -swift-version 5 Core/*.swift Tools/metrics.swift Tools/AudioReview.swift Tools/metrics-tests.swift -o "$work/tests"
"$work/tests"
swiftc -swift-version 5 Core/*.swift Tools/metrics.swift Tools/TextScore.swift -o "$work/score"
TEXT_SCORE="$work/score" python3 -B Tools/test-text-score.py
