#!/bin/bash
# Exercise the shell and the real synthetic checks without Xcode, weights or a network.
set -euo pipefail
trap 'echo "Blind CLI test failed at line $LINENO." >&2' ERR
umask 077
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export FIXTURE="$work/Mac project"
mkdir -p "$FIXTURE/Tools" "$FIXTURE/bin" "$FIXTURE/Xcode Developer"
cp Tools/{blind.sh,benchmark.sh,check-memory.sh,local-model.sh} "$FIXTURE/Tools/"

cat > "$work/Stub.swift" <<'SWIFT'
import Foundation
enum ModelStore {
  enum Failure: Error { case integrity }
  static let file = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FIXTURE"]!)
    .appendingPathComponent("model")
  static var installed: Bool { FileManager.default.fileExists(atPath: file.path) }
  static func verify(_ url: URL) throws {
    guard try Data(contentsOf: url) == Data("good".utf8) else { throw Failure.integrity }
  }
  static func download() async throws {
    print("stub download")
    if ProcessInfo.processInfo.environment["OFFLINE"] == "1" { throw URLError(.notConnectedToInternet) }
    try Data("good".utf8).write(to: file)
  }
}
struct LocalDecoder {
  static let shared = LocalDecoder()
  func generate(_ prompt: String, model: URL) async throws -> String {
    try ModelStore.verify(model)
    return prompt.components(separatedBy: "<transcript>\n").last!
      .components(separatedBy: "\n</transcript>").first!
  }
}
SWIFT
swiftc -swift-version 5 -module-cache-path "$work/cache" -DLOCAL_CLEANUP \
  Core/*.swift Tools/Blind.swift "$work/Stub.swift" -o "$FIXTURE/probe"

cat > "$FIXTURE/bin/xcrun" <<'SH'
#!/bin/bash
set -eu
[[ "$DEVELOPER_DIR" = "$FIXTURE/Xcode Developer" ]]
slice="$PWD/Packages/LocalLLM/.build/artifacts/localllm/llama/llama.xcframework/macos-arm64_x86_64"
case "$*" in
  "swift package "*" resolve")
    if [[ "${RESOLVE_FAIL:-}" = 1 ]]; then exit 1; fi
    mkdir -p "$slice/llama.framework"
    touch "$slice/llama.framework/llama";;
  "swiftc "*"-DLOCAL_CLEANUP "*)
    [[ "$*" = *"-F $slice -framework llama -Xlinker -rpath -Xlinker $slice "* ]]
    if [[ "$*" == *"Tools/MemoryBench.swift"* || "$*" == *"Tools/Benchmark.swift"* ]]; then
      printf '%s\n' '#!/bin/bash' 'echo "Local $CLEANUP"' > "${!#}"
      chmod +x "${!#}"
    else
      cp "$FIXTURE/probe" "${!#}"
    fi;;
  "swiftc "*"-DAPPLE_CLEANUP "*)
    if [[ "$*" = *"Benchmark.swift"* ]]; then
      [[ "$*" = *"$FIXTURE/Tools/Benchmark.swift"* && "$*" = *"Tools/AudioReview.swift"* ]]
    fi
    cat > "${!#}" <<'PROBE'
#!/bin/bash
if [[ -n "${SIMULATE_INTERRUPT:-}" ]]; then
  echo "$BENCHMARK_AUDIO_DIR" > "$FIXTURE/temp-path"
  touch "$BENCHMARK_AUDIO_DIR/benchmark-123.caf" "$BENCHMARK_AUDIO_DIR/benchmark-123.ogg.wav"
  exit 130
fi
echo "Apple $*"
PROBE
    chmod +x "${!#}";;
  *) exit 2;;
esac
SH
chmod +x "$FIXTURE/bin/xcrun"
export PATH="$FIXTURE/bin:$PATH" DEVELOPER_DIR="$FIXTURE/Xcode Developer"
cd "$work"
probe() { bash "$FIXTURE/Tools/blind.sh" "$@"; }
reject() {
  if probe "$@" > "$work/error" 2>&1; then echo "Unexpected success: $*" >&2; exit 1; fi
  grep -Fq -- '--install-openwhispr' "$work/error"
}
[[ "$(probe --check)" = 'Apple --check' ]]
# The lightweight Mac benchmark must compile without resolving model weights.
[[ "$(CLEANUP=rules RESOLVE_FAIL=1 bash "$FIXTURE/Tools/benchmark.sh")" = 'Apple '* ]]
status=0
SIMULATE_INTERRUPT=1 CLEANUP=rules bash "$FIXTURE/Tools/benchmark.sh" || status=$?
[[ "$status" = 130 && -s "$FIXTURE/temp-path" && ! -e "$(cat "$FIXTURE/temp-path")" ]]
if CLEANUP=unknown bash "$FIXTURE/Tools/benchmark.sh" 2> "$work/error"; then exit 1; fi
grep -q 'rules' "$work/error"
[[ "$(probe --help)" = *"--install-openwhispr"* ]]
[[ "$(CLEANUP=automatic bash "$FIXTURE/Tools/benchmark.sh")" = 'Local automatic' ]]
[[ "$(CLEANUP= bash "$FIXTURE/Tools/check-memory.sh")" = 'Local automatic' ]]
[[ "$(CLEANUP=openwhispr bash "$FIXTURE/Tools/check-memory.sh")" = 'Local openwhispr' ]]
if CLEANUP=apple bash "$FIXTURE/Tools/check-memory.sh" 2> "$work/error"; then exit 1; fi
reject --install-openwhispr extra
reject --check-openwhispr
reject missing.json dev openwhispr "trial folder"
[[ ! -e "$FIXTURE/model" ]]
OFFLINE=1 reject --install-openwhispr
grep -q 'stub download' "$work/error"
[[ ! -e "$FIXTURE/model" ]]
output=$(probe --install-openwhispr)
[[ "$output" = *"stub download"* && "$output" = *"Sample cleanup"* ]]
[[ "$(grep -c 'terms preserved' <<< "$output")" = 4 ]]
for flag in --install-openwhispr --check-openwhispr; do
  output=$(OFFLINE=1 probe "$flag")
  [[ "$output" != *"stub download"* && "$output" = *"Sample cleanup"* ]]
done
printf '%s' '[{"raw":"Please send it today.","cleaned":"Please send it today."},{"raw":"please call me","cleaned":"Please call me."}]' > short.json
probe short.json all automatic "automatic trial"
CLEANUP=automatic probe short.json all openwhispr "standard trial"
python3 - <<'PYTEST'
import json
from pathlib import Path
def engines(name):
    keys = json.loads(Path(name, "key.json").read_text())
    return sorted((row["engine"], row["availability"]) for row in keys)
assert engines("automatic trial") == [("OpenWhispr 0.8B", "available"), ("Rules", "disabled")]
assert engines("standard trial") == [("OpenWhispr 0.8B", "available")] * 2
PYTEST
printf 'bad!' > "$FIXTURE/model"
reject --check-openwhispr
[[ "$(cat "$FIXTURE/model")" = 'bad!' ]]
output=$(probe --install-openwhispr)
[[ "$output" = *"stub download"* && "$(cat "$FIXTURE/model")" = good ]]
# A stale runtime from an earlier run must not mask a failed SwiftPM resolution.
if RESOLVE_FAIL=1 probe --install-openwhispr > "$work/error" 2>&1; then exit 1; fi
grep -q 'llama.cpp' "$work/error"
if DEVELOPER_DIR="$work/missing" probe --check-openwhispr > "$work/error" 2>&1; then exit 1; fi
grep -q DEVELOPER_DIR "$work/error"
echo "OpenWhispr installation and check routing passed."
