#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
swift test
for target in MicrophoniaMac microphonia; do
  sdk=macosx
  if [ "$target" = microphonia ]; then sdk=iphoneos; fi
  xcodebuild -project microphonia.xcodeproj -target "$target" -sdk "$sdk" -configuration Debug CODE_SIGNING_ALLOWED=NO build
done
