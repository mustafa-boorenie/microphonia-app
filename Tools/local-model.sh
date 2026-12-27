# Sourced from the project root. SwiftPM verifies the same binary as the Xcode targets.
compile_openwhispr() {
  if ! command -v xcrun >/dev/null; then
    echo "Use an Apple Silicon Mac with macOS 26 and Xcode 26 or newer." >&2
    return 1
  fi
  if [[ -n "${DEVELOPER_DIR:-}" && ! -d "$DEVELOPER_DIR" ]]; then
    echo "DEVELOPER_DIR points to a missing directory. Run 'unset DEVELOPER_DIR' or select your Xcode 26 installation." >&2
    return 1
  fi
  if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  fi
  local package=Packages/LocalLLM
  local build="$package/.build"
  if ! xcrun swift package --package-path "$package" --scratch-path "$PWD/$build" resolve >&2; then
    echo "Could not resolve llama.cpp. Check Xcode 26 is selected and GitHub is reachable, then retry." >&2
    return 1
  fi
  local framework="$PWD/$build/artifacts/localllm/llama/llama.xcframework/macos-arm64_x86_64"
  if [[ ! -f "$framework/llama.framework/llama" ]]; then
    echo "Missing llama.cpp Mac binary. Reset the LocalLLM Swift package cache and retry." >&2
    return 1
  fi
  xcrun swiftc -O -swift-version 5 -target arm64-apple-macosx26.0 -DLOCAL_CLEANUP \
    -F "$framework" -framework llama -Xlinker -rpath -Xlinker "$framework" \
    "$package"/Sources/LocalLLM/*.swift Core/*.swift "$@"
}
