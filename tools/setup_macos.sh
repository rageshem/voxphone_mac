#!/bin/bash
# Creates the macOS runner project (flutter create) and applies the VOXPHONE settings: name, microphone and network
# permissions, minimum macOS version, app icon. Run once from the project folder (CI runs it for you):
#   bash tools/setup_macos.sh
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -d macos/Runner ]; then
  flutter create --platforms=macos --org com.pulse --project-name voxphone .
fi

PB=/usr/libexec/PlistBuddy
set_bool() { "$PB" -c "Set :$2 $3" "$1" 2>/dev/null || "$PB" -c "Add :$2 bool $3" "$1"; }

# Sandbox permissions: network client+server (SIP over UDP/TCP/TLS) and the microphone.
for f in macos/Runner/DebugProfile.entitlements macos/Runner/Release.entitlements; do
  set_bool "$f" com.apple.security.network.client true
  set_bool "$f" com.apple.security.network.server true
  set_bool "$f" com.apple.security.device.audio-input true
done

INFO=macos/Runner/Info.plist
"$PB" -c "Set :NSMicrophoneUsageDescription VOXPHONE needs the microphone so the other person can hear you during calls." "$INFO" 2>/dev/null ||
  "$PB" -c "Add :NSMicrophoneUsageDescription string VOXPHONE needs the microphone so the other person can hear you during calls." "$INFO"
"$PB" -c "Set :LSMinimumSystemVersion 11.0" "$INFO" 2>/dev/null || "$PB" -c "Add :LSMinimumSystemVersion string 11.0" "$INFO"

# App name and identifier.
CFG=macos/Runner/Configs/AppInfo.xcconfig
if [ -f "$CFG" ]; then
  sed -i '' -E 's/^PRODUCT_NAME *=.*/PRODUCT_NAME = VOXPHONE/' "$CFG"
  sed -i '' -E 's/^PRODUCT_BUNDLE_IDENTIFIER *=.*/PRODUCT_BUNDLE_IDENTIFIER = com.pulse.voxphone/' "$CFG"
  sed -i '' -E 's/^PRODUCT_COPYRIGHT *=.*/PRODUCT_COPYRIGHT = Copyright (c) Pulse. All rights reserved./' "$CFG"
  echo "VOXPHONE app name: $(grep '^PRODUCT_NAME' "$CFG")"
fi

# Minimum macOS version for the Pods (the SIP plugin needs 11.0).
if [ -f macos/Podfile ]; then
  sed -i '' -E "s/^platform :osx, .*/platform :osx, '11.0'/" macos/Podfile
fi
if [ -f macos/Runner.xcodeproj/project.pbxproj ]; then
  sed -i '' -E 's/MACOSX_DEPLOYMENT_TARGET = [0-9.]+;/MACOSX_DEPLOYMENT_TARGET = 11.0;/' macos/Runner.xcodeproj/project.pbxproj
fi

# App icon from assets/logo.png (sips and iconutil come with macOS).
ICONSET=macos/Runner/Assets.xcassets/AppIcon.appiconset
if [ -d "$ICONSET" ] && [ -f assets/logo.png ]; then
  for s in 16 32 64 128 256 512 1024; do sips -z $s $s assets/logo.png --out "$ICONSET/app_icon_$s.png" >/dev/null; done
  echo "VOXPHONE icon: written to $ICONSET"
fi
echo "macOS project ready."
