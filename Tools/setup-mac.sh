#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then echo "Run this on your Mac."; exit 1; fi
if [[ "$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ]]; then echo "macOS 26 or newer is required."; exit 1; fi
if ! version="$(xcodebuild -version)" || ! grep -Eq '^Xcode (2[6-9]|[3-9][0-9])([.]|$)' <<< "$version"; then
  echo "Install and open Xcode 26 or newer, then select it in Xcode > Settings > Locations > Command Line Tools."
  exit 1
fi
if [[ ! -e LocalSigning.xcconfig ]]; then
  read -r -p 'Apple Developer Team ID (10 uppercase letters or digits): ' team
  if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then echo "Invalid team ID."; exit 1; fi
  printf 'DEVELOPMENT_TEAM = %s\nFLOW_ID = com.flowlocal.%s.dictate\n' "$team" "$team" > LocalSigning.xcconfig
fi
xcodebuild -list -project microphonia.xcodeproj
open microphonia.xcodeproj
