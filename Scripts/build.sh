#!/usr/bin/env bash
# Build Hatrack.app into build/. With --install, replace /Applications/Hatrack.app and relaunch.
#
#   ./Scripts/build.sh              build only
#   ./Scripts/build.sh --install    build, install to /Applications, launch
#
# Signing: first "Developer ID Application" identity found, else ad hoc.
# Override with HATRACK_SIGNING_IDENTITY="<identity>" or HATRACK_SIGNING_IDENTITY=- for ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Hatrack.app
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

# Pick an SDK. The macOS 27 SDK turns SwiftUI's @State into a macro whose compiler plugin ships
# only with Xcode, so with just the Command Line Tools the default SDK cannot build SwiftUI code.
# In that case use the newest installed SDK that can (the Command Line Tools keep older ones).
# Set SDKROOT yourself to skip this.
sdk_works() {
  SDKROOT="$1" swiftc -typecheck -target arm64-apple-macos14 -swift-version 5 - >/dev/null 2>&1 <<'SWIFT'
import SwiftUI
struct Probe: View {
  @State private var on = false
  var body: some View {
    if #available(macOS 26, *) { Text("").glassEffect() } else { Text("") }
  }
}
SWIFT
}
if [[ -z "${SDKROOT:-}" ]]; then
  DEFAULT_SDK="$(xcrun --sdk macosx --show-sdk-path)"
  if sdk_works "$DEFAULT_SDK"; then
    export SDKROOT="$DEFAULT_SDK"
  else
    for sdk in $(ls -d "$(xcode-select -p)"/SDKs/MacOSX[0-9]*.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX[0-9]*.sdk 2>/dev/null | sort -t X -k 2 -Vr -u); do
      if sdk_works "$sdk"; then export SDKROOT="$sdk"; break; fi
    done
    if [[ -z "${SDKROOT:-}" ]]; then
      echo "error: no installed macOS SDK can build Hatrack (needs the macOS 26 SDK or later)." >&2
      echo "Install or update the Command Line Tools (xcode-select --install), or install Xcode." >&2
      exit 1
    fi
    echo "Default SDK needs Xcode for SwiftUI macros; using $SDKROOT"
  fi
fi

for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos14" -swift-version 5 Sources/*.swift -o "build/Hatrack-$arch"
done
lipo -create build/Hatrack-arm64 build/Hatrack-x86_64 -output "$APP/Contents/MacOS/Hatrack"

ID="${HATRACK_SIGNING_IDENTITY:-$(security find-identity -v -p codesigning | grep -o '"Developer ID Application[^"]*"' | head -1 | tr -d '"' || true)}"
# HATRACK_SIGNING_IDENTITY=- forces ad hoc signing.
if [[ -n "$ID" && "$ID" != "-" ]]; then
  codesign --force --options runtime --timestamp --sign "$ID" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"
[[ "$ID" == "-" ]] && ID=""
echo "Built $APP (signed: ${ID:-ad hoc})"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Hatrack || true
  sleep 0.5
  rm -rf /Applications/Hatrack.app
  cp -R "$APP" /Applications/
  open -g /Applications/Hatrack.app
  echo "Installed /Applications/Hatrack.app"
fi
