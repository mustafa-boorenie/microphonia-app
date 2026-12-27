#!/bin/bash
# Exercise the wrapper with synthetic files, without a Mac, speech assets or Wispr.
set -Eeuo pipefail
trap 'echo "Mac evaluation test failed at line $LINENO." >&2' ERR
umask 077
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export HOME="$work/test home" TMPDIR="$work/temp files" FIXTURE="$work/Mac project"
export SUPPORT="$HOME/Library/Application Support"
mkdir -p "$HOME/Desktop" "$SUPPORT/Wispr Flow" "$TMPDIR" "$FIXTURE/Tools" "$work/bin"
touch "$SUPPORT/Wispr Flow/flow.sqlite"
printf '{}\n' > "$work/verified refs.json"
sed 's|/usr/bin/ditto|ditto|' Tools/evaluate-mac.sh > "$FIXTURE/Tools/evaluate-mac.sh"
printf '#!/bin/bash\necho Darwin\n' > "$work/bin/uname"
printf '#!/bin/bash\n[[ "$PWD" = "$FIXTURE" && "$*" = test ]]\n' > "$work/bin/swift"
printf '[[ "$PWD" = "$FIXTURE" ]]\n' > "$FIXTURE/Tools/test-metrics.sh"
cat > "$work/bin/ditto" <<'SH'
#!/bin/bash
set -eu
cohort=$(cat "$FIXTURE/cohort-path")
out=$(cat "$FIXTURE/desktop-path")
[[ "$1 $2 $3" = '-c -k --keepParent' && "$4" = "${cohort%/*}/${out##*/}" && "$5" = "$4.zip" ]]
# Verify the entire archive input, even hidden entries.
shopt -s dotglob
files=("$4"/*)
[[ ${#files[@]} = 2 ]]
for engine in speech dictation; do
  [[ "$(cat "$4/$engine.json")" = "{\"aggregate\":\"$engine\"}" ]]
done
echo synthetic-zip > "$5"
SH
cat > "$work/bin/open" <<'SH'
#!/bin/bash
set -eu
[[ "$1" = -R && "$2" = "$(cat "$FIXTURE/desktop-path").zip" && "$(cat "$2")" = synthetic-zip ]]
echo opened
SH
chmod +x "$work/bin/"*
cat > "$FIXTURE/Tools/benchmark.sh" <<'SH'
#!/bin/bash
set -eu
[[ "$PWD" = "$FIXTURE" && "$CLEANUP" = "$EXPECTED_CLEANUP" && "$#" = "$EXPECTED_ARGS" ]]
[[ "$(umask)" = *77 && "$BENCHMARK_COHORT_FILE" = "$TMPDIR/"*/cohort ]]
if [[ $# -gt 0 ]]; then [[ "$1" -ef "$FIXTURE/../verified refs.json" ]]; fi
if [[ "$ASR" = speech ]]; then
  [[ ! -e "$BENCHMARK_COHORT_FILE" ]]
  echo "$BENCHMARK_COHORT_FILE" > "$FIXTURE/cohort-path"
  echo digest > "$BENCHMARK_COHORT_FILE"
  # Simulate files arriving in the visible folder during a long benchmark.
  out=$(sed -n 's/^Results folder: //p' "$FIXTURE/log")
  [[ "$out" = "$HOME/Desktop/microphonia-results."* && -d "$out" ]]
  echo "$out" > "$FIXTURE/desktop-path"
  echo private-reference > "$out/verified.json"
  echo private-sidecar > "$out/.sidecar"
  case "${COLLISION:-}" in
    report) echo existing > "$out/dictation.json";;
    zip) echo existing > "$out.zip";;
  esac
  status=${SPEECH:-0}
else
  [[ "$ASR" = dictation && "$(cat "$FIXTURE/cohort-path")" = "$BENCHMARK_COHORT_FILE" ]]
  [[ "$(cat "$BENCHMARK_COHORT_FILE")" = digest ]]
  status=${DICTATION:-0}
fi
if [[ "$status" = 1 ]]; then echo "cohort mismatch" >&2; exit 1; fi
if [[ $# = 2 ]]; then
  grep -qi 'private text' "$FIXTURE/log"
  [[ "$2" = "$SUPPORT/microphonia-reviews/"*/"$ASR" && ! -e "$2" ]]
  private=${2%/*}
  [[ "$(LC_ALL=C ls -ld "$private")" = drwx------* ]]
  if [[ "$ASR" = speech ]]; then echo "$private" > "$FIXTURE/private"; fi
  [[ "$(cat "$FIXTURE/private")" = "$private" ]]
  if [[ "$ASR" != "${MISSING:-}" ]]; then
    mkdir "$2"
    echo secret-review > "$2/review.json"
    echo secret-key > "$2/key.json"
  fi
fi
echo "{\"aggregate\":\"$ASR\"}"
exit "$status"
SH

cd "$work"
export PATH="$work/bin:$PATH" CLEANUP=rules EXPECTED_CLEANUP=rules
unset SPEECH DICTATION MISSING COLLISION
evaluate() {
  local expected=$1 status=0
  export EXPECTED_ARGS=$2
  shift 2
  bash "$FIXTURE/Tools/evaluate-mac.sh" "$@" > "$FIXTURE/log" 2>&1 || status=$?
  if [[ "$status" != "$expected" ]]; then cat "$FIXTURE/log" >&2; exit 1; fi
  if [[ "$EXPECTED_ARGS" = invalid ]]; then
    grep -q -- '--review' "$FIXTURE/log"
    return
  fi
  local cohort out engine
  cohort=$(cat "$FIXTURE/cohort-path")
  [[ ! -e "${cohort%/*}" ]]
  out=$(cat "$FIXTURE/desktop-path")
  [[ "$(cat "$out/verified.json")" = private-reference && "$(cat "$out/.sidecar")" = private-sidecar ]]
  if [[ "$status" = 1 ]]; then
    ! grep -q opened "$FIXTURE/log" || exit 1
    [[ ! -e "$out/speech.json" ]]
    case "${COLLISION:-}" in
      report) [[ "$(cat "$out/dictation.json")" = existing && ! -e "$out.zip" ]];;
      zip) [[ "$(cat "$out.zip")" = existing && ! -e "$out/dictation.json" ]];;
      *) grep -q 'cohort mismatch' "$FIXTURE/log"; [[ ! -e "$out.zip" && ! -e "$out/dictation.json" ]];;
    esac
  else
    grep -q opened "$FIXTURE/log"
    for engine in speech dictation; do
      [[ "$(cat "$out/$engine.json")" = "{\"aggregate\":\"$engine\"}" ]]
    done
  fi
}
evaluate 1 invalid --review
evaluate 1 invalid --review ""
evaluate 1 invalid --review missing.json
evaluate 1 invalid --review "verified refs.json" extra
SPEECH=2 DICTATION=2 evaluate 2 0
evaluate 0 1 "verified refs.json"
[[ ! -e "$SUPPORT/microphonia-reviews" ]]
CLEANUP=openwhispr EXPECTED_CLEANUP=openwhispr evaluate 0 2 --review "verified refs.json"
first=$(cat "$FIXTURE/private")
grep -Fq "$first" "$FIXTURE/log"
grep -q 'review.json' "$FIXTURE/log"
grep -q 'key.json' "$FIXTURE/log"
for engine in speech dictation; do
  [[ -f "$first/$engine/review.json" && -f "$first/$engine/key.json" ]]
done
SPEECH=2 DICTATION=2 MISSING=dictation evaluate 2 2 --review "$work/verified refs.json"
second=$(cat "$FIXTURE/private")
[[ "$first" != "$second" && -f "$second/speech/review.json" && ! -e "$second/dictation" ]]
grep -q 'different clips' "$FIXTURE/log"
grep -q 'No dictation review' "$FIXTURE/log"
SPEECH=3 DICTATION=2 evaluate 3 1 "verified refs.json"
DICTATION=1 evaluate 1 1 "verified refs.json"
COLLISION=report evaluate 1 1 "verified refs.json"
COLLISION=zip evaluate 1 1 "verified refs.json"
echo "Mac evaluation wrapper tests passed."
