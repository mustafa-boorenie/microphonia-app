#!/bin/bash
# Never upload clips, references, review files, identifiers or the library.
set -euo pipefail
umask 077
[[ "$(uname -s)" = Darwin ]] || { echo "Use your Mac to run Apple's model benchmarks."; exit 1; }
root="$(cd "$(dirname "$0")/.." && pwd)"
usage() {
  echo "Usage: bash Tools/evaluate-mac.sh [verified.json | --review verified.json]" >&2
  exit 1
}
review=0
if [[ "${1:-}" = --review ]]; then
  [[ $# = 2 ]] || usage
  review=1
  shift
fi
[[ $# -le 1 && "${1:-}" != --* ]] || usage
if [[ $# = 1 ]]; then
  [[ -f "$1" && -r "$1" ]] || { echo "Provide a readable reference file." >&2; usage; }
  verified=$1
  if [[ "$verified" != /* ]]; then verified="$PWD/$verified"; fi
  set -- "$verified"
fi
if [[ "$review" = 1 ]]; then
  echo "Warning! Review files contain private text. Keep them local and out of uploads." >&2
fi
out=$(mktemp -d "$HOME/Desktop/microphonia-results.XXXXXXXX")
printf 'Results folder: %s\n' "$out"
cd "$root"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift test
bash Tools/test-metrics.sh
db="$HOME/Library/Application Support/Wispr Flow/flow.sqlite"
[[ -f "$db" ]] || { echo "No local Wispr database. Keep your existing history signed in."; exit 1; }
if [[ "$review" = 1 ]]; then
  base="$HOME/Library/Application Support/microphonia-reviews"
  mkdir -p "$base"
  private=$(mktemp -d "$base/run.XXXXXXXX")
  printf 'Private reviews stay outside the Desktop ZIP in %s\n' "$private"
  echo "Give only review.json to a trusted local reviewer. Keep each key.json private."
fi
work=$(mktemp -d)
if [[ "$work" != /* ]]; then work="$PWD/${work:?}"; fi
# Keep the archive input private. Other files can appear on the Desktop mid-run.
reports="$work/${out##*/}"
cleanup_reports() {
  rm -f "$work/cohort" "$reports.zip" "$reports/speech.json" "$reports/dictation.json"
  if [[ -d "$reports" ]]; then rmdir "$reports"; fi
  rmdir "$work"
}
trap cleanup_reports EXIT
mkdir "$reports"
overall=0
for engine in speech dictation; do
  echo "Replaying eligible audio with $engine. This may take several minutes, including a 60-second idle memory check."
  code=0
  if [[ "$review" = 1 ]]; then set -- "$verified" "$private/$engine"; fi
  ASR="$engine" BENCHMARK_COHORT_FILE="$work/cohort" \
    bash Tools/benchmark.sh "$@" > "$reports/$engine.json" || code=$?
  if [[ "$code" = 2 ]]; then
    if [[ "$overall" = 0 ]]; then overall=2; fi
    echo "$engine has partial evidence. Accuracy requires matched verified references."
  elif [[ "$code" = 3 ]]; then
    overall=3
  elif [[ "$code" != 0 ]]; then
    echo "$engine failed. Check the benchmark diagnostics above." >&2
    exit "$code"
  fi
  if [[ "$review" = 1 && ! -f "$private/$engine/review.json" ]]; then
    echo "No $engine review was produced. Every requested clip needs a matched pair."
  fi
done
if [[ "$overall" != 0 ]]; then
  echo "Partial scores may cover different clips and cannot be ranked."
fi
/usr/bin/ditto -c -k --keepParent "$reports" "$reports.zip"
for target in "$out/speech.json" "$out/dictation.json" "$out.zip"; do
  if [[ -e "$target" || -L "$target" ]]; then
    echo "A results file already exists. Leaving it untouched." >&2
    exit 1
  fi
done
# Also refuse overwrites if a new file arrives after the checks above.
set -o noclobber
for engine in speech dictation; do
  cat "$reports/$engine.json" > "$out/$engine.json"
done
cat "$reports.zip" > "$out.zip"
echo "Aggregate metrics only: $out.zip"
echo "Review before sharing. No text, audio or reference files are included."
open -R "$out.zip"
exit "$overall"
