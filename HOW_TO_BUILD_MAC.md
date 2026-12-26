# VOXPHONE for macOS - how to build (stage 1, untested)

This folder is a copy of the Windows source with a macOS port of the SIP plugin. Nothing here has been compiled on a Mac yet.
Apple Silicon (arm64) Macs, macOS 11 or newer. Intel Macs are not covered.

## Option A: GitHub (no Mac needed)
1. Put the CONTENT of this folder at the root of a PRIVATE GitHub repository (include the hidden `.github` folder).
2. Actions > "Build VOXPHONE macOS" > Run workflow (about 20-30 minutes the first time).
3. Download `VOXPHONE-mac-1.1.N.zip` from the pre-release. Unzip, right-click VOXPHONE > Open (first start only,
   because the app is ad-hoc signed, not notarised).

## Option B: on a Mac
```
xcode-select --install                 # once
bash tools/build_pjsip_macos.sh        # SIP engine -> build/pjsip_mac
bash tools/setup_macos.sh              # creates macos/ runner, permissions, name, icon
flutter pub get
flutter build macos --release
```
The app is `build/macos/Build/Products/Release/VOXPHONE.app`.

## What is where
- `packages/voxphone_sip/macos/Classes/voxphone_sip_core.cpp` - the SIP engine, ported from the Windows plugin.
- `.../voxphone_shim.h` - small replacements for the Flutter C++ types that only exist on Windows.
- `.../VoxphoneSipMacPlugin.mm` - Flutter glue, ringtone (NSSound), sound-device fingerprint (CoreAudio).
- `tools/build_pjsip_macos.sh`, `tools/setup_macos.sh`, `.github/workflows/macos-app.yml`.

## Known gaps (stage 1)
- Window: the frosted-glass effect is Windows only; the custom minimise/close buttons sit next to the Mac traffic lights.
- No video, no Dock/menu-bar polish, no notarisation (needs an Apple Developer account, 99 USD/year).
- Licence: PJSIP is GPLv2 or a paid Teluu licence.
