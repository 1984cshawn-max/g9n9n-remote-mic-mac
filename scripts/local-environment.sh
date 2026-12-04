#!/bin/bash
# Source from build-local.sh / test-local.sh. No global xcode-select changes.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK_PATH="${REMOTE_MIC_SDK:-$(xcrun --sdk macosx --show-sdk-path)}"
SDK_PATH="$(cd "$SDK_PATH" && pwd -P)"
# Some Command Line Tools previews ship the 27 SDK without SwiftUIMacros.
# The installed 26.5 SDK uses SwiftUI's stable property-wrapper API.
if [[ -z "${REMOTE_MIC_SDK:-}" ]] && [[ "$SDK_PATH" == *MacOSX27* ]] && [[ ! -f /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib ]] && [[ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then
    SDK_PATH=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi
cd "$ROOT"
