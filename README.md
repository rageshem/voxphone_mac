# VOXPHONE – SIP softphone for Windows

Glass-style desktop softphone. Flutter UI + PJSIP (pjsua2) engine. Works with any standard SIP PBX
(Asterisk / PJSIP such as VOXCORE, FreeSWITCH, Kamailio-based, 3CX, …) over UDP, TCP or TLS.

## Features
- Multiple accounts, registration status, enable/disable, outbound proxy, STUN
- Transport UDP / TCP / TLS (server certificate verification), SRTP off / optional / required
- Dial pad with keyboard entry, in-call keypad, incoming call panel (answer / decline), call waiting
- Mute, hold / resume, blind transfer, attended (consult) transfer, several calls with swap
- Conference: Merge joins two calls (three-way) and adds more calls one by one, up to 8 people (you plus 7; one constant, `maxConfParticipants` in `lib/state/app_state.dart`); Split ends it
- Redial button (last dialled number)
- Direct IP calls: `1001@192.168.1.50`, `192.168.1.50:5060` or `[2001:db8::1]` work without a PBX or
  account (Settings → Network: "Allow direct IP calls"). To receive direct calls set "Local SIP port" to 5060.
- Three selectable looks (Settings → Appearance): Glass dark, Light frost, Soft UI
- DTMF: RFC 2833, SIP INFO or in-band tones, per account
- Codecs: every codec the PJSIP build contains, enable/disable and reorder in Settings
  (G.711 PCMU/PCMA, G.722, GSM, iLBC, Speex, L16; Opus if you build it in; G.729 only with a licensed library)
- Recents (missed / received / dialled), contacts, do-not-disturb, auto-answer, audio device selection
- Passwords stored in Windows Credential Manager (DPAPI), never in plain files or logs

## Build (Windows 10/11 x64)
Needs Flutter SDK 3.27 or newer (stable), Visual Studio 2022 with "Desktop development with C++", git.

1. `powershell -ExecutionPolicy Bypass -File tools\setup.ps1`   (creates the `windows\` runner, `flutter pub get`)
2. **UI only, no SIP traffic:** `flutter run -d windows --dart-define=MOCK=true`
3. **Real SIP engine:**
   - `powershell -ExecutionPolicy Bypass -File tools\build_pjsip.ps1 -Target C:\dev\pjproject`
   - `setx PJSIP_DIR C:\dev\pjproject`, open a new terminal
   - `flutter run -d windows`  /  `flutter build windows --release`
4. Tests: `flutter test`

Without `PJSIP_DIR` the app still builds (a stub plugin) and shows "The SIP engine could not start".

## Connecting to VOXCORE / Asterisk
Account: username = extension, password = extension secret, server = PBX address, transport UDP (default).
In VOXCORE the extension credentials are under Extensions → phone setup. For TLS/SRTP the PBX needs
a TLS transport and certificate first (VOXCORE v1 has UDP/TCP only).

## Status – read this
This source was written without a Flutter, Visual Studio or PBX available, so it has **not been compiled
or run**. Expect a first round of compile fixes in the native plugin (C++ against your PJSIP version) and
in the Dart code. Not yet verified against a real PBX: registration, call audio, DTMF, transfer.
Suggested first checks: MOCK mode UI → register against VOXCORE → call between two extensions →
DTMF to an IVR → hold → blind and attended transfer.

## Security notes
- Passwords: secure storage only; sent to PJSIP in memory; never logged or put in events.
- Dialled input is whitelisted in Dart **and** again in the native layer (no URI parameters, headers or spaces).
- TLS server certificate verification is on by default (set a CA file, or turn it off only for a lab PBX).
- PJSIP log level is low; SIP messages are not written to disk.

## Licence
PJSIP is GPLv2 or a commercial licence (Teluu). Distributing VOXPHONE as closed source needs the
commercial licence. Codec patents/licences (G.729, AMR, …) are your responsibility.

## Layout
- `lib/` UI and logic (`sip/` engine interface + models, `state/` app state and storage, `ui/` screens, `theme/glass.dart`)
- `packages/voxphone_sip/windows/` native PJSIP plugin (C++)
- `tools/` setup and PJSIP build scripts

## Single installer file
`powershell -ExecutionPolicy Bypass -File tools\build_installer.ps1` does everything for you (project setup, PJSIP engine,
app build, runtime bundling, optional signing, Inno Setup) and creates `dist\VOXPHONE-Setup-<version>.exe`.
The installer is never created without the SIP engine. Give users only that file. It installs to
Program Files without asking questions: adds Start-menu and desktop shortcuts, opens the Windows Firewall for
VOXPHONE (private/domain networks), installs the Visual C++ runtime if missing, starts the app when finished,
and uninstalls cleanly. Silent roll-out: `VOXPHONE-Setup-1.0.0.exe /VERYSILENT /NORESTART`.
Sign the installer with a code-signing certificate to avoid SmartScreen warnings.

## What the end user sees
1. Double-click `VOXPHONE-Setup-x.y.z.exe` (one Windows permission prompt), wait a few seconds.
2. VOXPHONE starts. On the first start a screen asks for server, extension and password and shows "Connected".
3. Done. No commands, no settings files, no extra downloads.

IT roll-out: `VOXPHONE-Setup.exe /VERYSILENT /SERVER=pbx.company.com /EXT=1001` pre-fills the first-run screen
(the user still types their password; the installer never stores one).

## Window size, ringtone and accounts

- **Window size:** Settings > Appearance > Window size: Compact (300 x 520), Small (340 x 600, default) or Large (420 x 740). The choice is remembered.
- **Ringtone:** Settings > Ringtone: four built-in tones, silent, or your own uncompressed `.wav` file on a local drive. It rings only while a call is waiting to be answered, and never in do-not-disturb.
- **Accounts:** up to 7 SIP accounts. PJSIP is built with 8 account slots (`PJSUA_MAX_ACC` in `tools\build_pjsip.ps1`) and one is used internally for direct IP calls. Raise that number and rebuild PJSIP for more.

## Credits

REM
