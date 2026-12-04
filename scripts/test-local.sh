#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/local-environment.sh"
mkdir -p "$ROOT/.build/self-test"
FILES=(ATVVProtocol VoiceBridgeDeviceProfile DeviceProfileCatalog BluetoothLifecycle RemoteButtons AppSettings LaunchAtLoginManager VoiceFunctionKeyLatch LocalMicrophoneCapture LocalMicrophoneArbitration ExternalMicrophoneProfile RemoteVoiceFunctionMapper AppLogger TestTone UpdatePolicy AudioPathDiagnostics BlackHoleAudioGuard)
SOURCES=()
for name in "${FILES[@]}"; do SOURCES+=("$ROOT/Sources/XiaomiRemoteBridgeMac/$name.swift"); done
swiftc -sdk "$SDK_PATH" "${SOURCES[@]}" "$ROOT/Tests/SelfTest/main.swift" -o "$ROOT/.build/self-test/RemoteMicSelfTest"
OVB_DEVICE_PROFILES_DIR="$ROOT/device-profiles" "$ROOT/.build/self-test/RemoteMicSelfTest"
python3 "$ROOT/scripts/run-google-self-tests.py" "$SDK_PATH"
python3 "$ROOT/scripts/validate-device-profiles.py"
swift build --build-system native --sdk "$SDK_PATH"
