# VOXPHONE - How to build the installer on a new Windows PC

This guide takes a clean Windows PC from nothing to the finished installer
`dist\VOXPHONE-Setup-<version>.exe`.

VOXPHONE = Flutter app (Dart) + native SIP plugin (C++) + PJSIP engine (built from source) + Inno Setup installer.

---------------------------------------------------------------------------

## 1. What you need

| Item | Why | Size |
|---|---|---|
| Windows 10 / 11, 64-bit | build and run | |
| Free disk space: **15 GB** | tools + build output | |
| Internet connection | downloads Flutter, PJSIP, Visual C++ runtime | |
| Administrator rights (once) | installing Visual Studio Build Tools | |
| Git | fetches Flutter and PJSIP | small |
| Visual Studio 2022 Build Tools with **Desktop development with C++** and **C++ ATL** | compiles the app and the SIP engine | about 6 GB |
| Flutter SDK (stable channel) | builds the app | about 2 GB |
| Inno Setup 6 | creates the installer | small |
| Windows **Developer Mode** ON | Flutter plugins need symbolic links | |

Versions the project was built with (keep them the same for repeatable builds):

- PJSIP **2.15** (pinned in `tools\build_pjsip.ps1`, parameter `-Tag`)
- Dart SDK `>=3.6.0 <4.0.0` (set in `pubspec.yaml`)
- Flutter: **write down the output of `flutter --version` from the PC that built the last release here:** `________`

> Tip: `build_installer.ps1` can download Flutter by itself into the project folder (`build\flutter`),
> but that adds about 2 GB to the project folder. Install Flutter once in `C:\dev\flutter` (step 4) instead.

---------------------------------------------------------------------------

## 2. Open PowerShell as administrator

Start menu -> type `powershell` -> right-click **Windows PowerShell** -> **Run as administrator**.
The prompt must start with `PS C:\...>`. When you copy commands, copy only the command, not the prompt.

Allow scripts for this window only:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
```

---------------------------------------------------------------------------

## 3. Install the tools

### 3.1 Git
```powershell
winget install --id Git.Git -e --silent --accept-package-agreements --accept-source-agreements
```
Close and reopen PowerShell (as administrator) so `git` is found, then check:
```powershell
git --version
```

### 3.2 Visual Studio 2022 Build Tools (C++ and ATL)
```powershell
winget install --id Microsoft.VisualStudio.2022.BuildTools -e --accept-package-agreements --accept-source-agreements --override "--wait --quiet --norestart --add Microsoft.VisualStudio.Workload.VCTools --add Microsoft.VisualStudio.Component.VC.ATL --includeRecommended"
```
This is a large download (about 6 GB) and can take 15-30 minutes. If you already have Visual Studio 2022:
open **Visual Studio Installer -> Modify**, tick **Desktop development with C++**, and under *Individual components*
tick **C++ ATL for latest v143 build tools (x86 & x64)**.

Check:
```powershell
& "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
```
A folder path is printed when the C++ tools are installed.

### 3.3 Inno Setup 6
```powershell
winget install --id JRSoftware.InnoSetup -e --silent --accept-package-agreements --accept-source-agreements
```

### 3.4 Windows Developer Mode (needed for Flutter plugins)
```powershell
reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock" /t REG_DWORD /f /v AllowDevelopmentWithoutDevLicense /d 1
```
(Or: Settings -> System -> For developers -> **Developer Mode** ON.)

---------------------------------------------------------------------------

## 4. Install the Flutter SDK

```powershell
New-Item -ItemType Directory -Force C:\dev | Out-Null
git clone --depth 1 --branch stable https://github.com/flutter/flutter.git C:\dev\flutter
```
To build with an exact Flutter version instead of the newest stable, clone without `--depth 1`
and run `git -C C:\dev\flutter checkout <version>`.

Add Flutter to your PATH permanently (current user):
```powershell
[Environment]::SetEnvironmentVariable("Path", [Environment]::GetEnvironmentVariable("Path","User") + ";C:\dev\flutter\bin", "User")
```
**Close PowerShell and open a new administrator PowerShell**, then:
```powershell
flutter --version
flutter precache --windows
flutter doctor -v
```
In `flutter doctor`, the entries **Flutter**, **Windows Version** and **Visual Studio - develop Windows apps**
must have a green tick. Android and Chrome entries may show warnings; VOXPHONE does not need them.

---------------------------------------------------------------------------

## 5. Get the source

Copy or clone the repository to a short path without special characters, for example:

```powershell
cd C:\dev
git clone <your-repo-url> VOXPHONE
cd C:\dev\VOXPHONE
```
(or copy the project folder from a USB drive or network share to `C:\dev\VOXPHONE`).

The repository must contain: `lib\`, `packages\`, `windows\`, `assets\`, `installer\`, `tools\`, `test\`,
`pubspec.yaml`, `pubspec.lock`.

---------------------------------------------------------------------------

## 6. Build the installer (one command)

From the project folder:

```powershell
powershell -ExecutionPolicy Bypass -File tools\build_installer.ps1
```

The script does everything in order and stops with a clear message on any failure:

1. checks Git, Flutter, Visual Studio C++ tools, ATL and Developer Mode (and installs what it can),
2. prepares the Flutter project (`tools\setup.ps1`),
3. downloads and builds the PJSIP SIP engine (first time only, about 10-25 minutes; result is kept in `build\pjproject`),
4. builds the app (`flutter build windows --release`),
5. signs the files (only if a certificate is configured, see section 9),
6. downloads Microsoft's Visual C++ runtime and verifies its signature,
7. builds the installer with Inno Setup.

Result (the script prints these at the end):

```
Installer: <project>\dist\VOXPHONE-Setup-<version>.exe
SHA-256:   <hash>
```

The version number comes from `pubspec.yaml` (`version: 1.0.0+1` gives `1.0.0`).
Change it there before a new release.

---------------------------------------------------------------------------

## 7. Manual steps (only if you want to run the stages yourself)

```powershell
cd C:\dev\VOXPHONE

# 1. Project files and dependencies
powershell -ExecutionPolicy Bypass -File tools\setup.ps1

# 2. SIP engine (PJSIP 2.15). Use -Clean to rebuild everything from scratch.
powershell -ExecutionPolicy Bypass -File tools\build_pjsip.ps1 -Target C:\dev\pjproject

# 3. Tell the plugin where PJSIP is (current window only)
$env:PJSIP_DIR = "C:\dev\pjproject"

# 4. The app
flutter build windows --release

# 5. The installer
& "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" /DAppVersion=1.0.0 installer\voxphone.iss
```

Run the app for development (no installer):
```powershell
flutter run -d windows                    # real SIP (needs PJSIP built, step 2-3)
flutter run -d windows --dart-define=MOCK=true   # user interface only, no SIP engine
```
Run the tests:
```powershell
flutter test
```

---------------------------------------------------------------------------

## 8. Check the result

1. Verify the file: `Get-FileHash .\dist\VOXPHONE-Setup-<version>.exe -Algorithm SHA256`
   and keep the hash with the release.
2. Install it on a **clean PC** (not the build PC).
3. Test: register an account, make and receive a call, hang up from each side, check the audio devices.
4. Check the firewall has exactly one rule:
   ```powershell
   Get-NetFirewallRule -DisplayName "VOXPHONE" | Measure-Object
   ```
   Count must be 1 (the installer removes the old rule before adding its own).
5. **Save a SIP log** is off by default (Settings -> Network & security). Turn it on only for troubleshooting,
   because the log contains numbers and server addresses.

---------------------------------------------------------------------------

## 9. Optional: sign the installer (removes the SmartScreen warning)

Needs a code-signing certificate and the Windows SDK (`signtool.exe`). Set ONE of the following
in the same PowerShell window before running `build_installer.ps1`:

```powershell
# a) certificate installed in the Windows certificate store (preferred)
$env:VOX_SIGN_THUMBPRINT = "<certificate thumbprint>"

# b) a .pfx file
$env:VOX_SIGN_PFX = "C:\secure\codesign.pfx"
$env:VOX_SIGN_PASSWORD = "<password>"
```
Never store the certificate, the .pfx or its password in the repository.

---------------------------------------------------------------------------

## 10. Troubleshooting

| Message / problem | Fix |
|---|---|
| `running scripts is disabled` | Run `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force`, or start scripts with `powershell -ExecutionPolicy Bypass -File ...` |
| `'Get-...' is not recognized` or commands fail right after pasting | You are in Command Prompt, or you pasted the prompt text (`PS C:\...>`). Use PowerShell and paste only the command. |
| `git` / `flutter` not found right after installing | Close PowerShell and open a new one (PATH is read at start). |
| `Visual Studio 2022 with the 'Desktop development with C++' workload was not found` | Repeat step 3.2. |
| Error mentioning `atlbase.h` | The ATL component is missing: step 3.2 (Individual components -> C++ ATL x64). |
| `Building with plugins requires symlink support` | Turn on Developer Mode (step 3.4) and open a new PowerShell. |
| `Only N PJSIP libraries were produced` / PJSIP build fails | Run `tools\build_pjsip.ps1 -Clean`. Check that the C++ workload is installed. |
| After changing the PJSIP settings, strange link errors | Rebuild PJSIP with `-Clean`. |
| `vc_redist.x64.exe does not have a valid Microsoft signature` | The download was blocked or replaced by a proxy. Delete `installer\vc_redist.x64.exe` and run again on a trusted network. |
| `winget` is not available | Install "App Installer" from the Microsoft Store, or install each tool manually from its website. |
| Windows SmartScreen warns on the installer | Normal for unsigned files; sign it (section 9). |
| Project folder is over 2 GB | `build\flutter` is a copy of the Flutter SDK that the script downloaded because `flutter` was not on PATH. Install Flutter in `C:\dev\flutter` (step 4) and delete `build\flutter`. |

---------------------------------------------------------------------------

## 11. What to keep in the repository

Keep: `lib\`, `packages\voxphone_sip\`, `windows\` (without `windows\flutter\ephemeral`), `assets\`,
`installer\voxphone.iss`, `installer\THIRD_PARTY_NOTICES.txt`, `tools\`, `test\`, `pubspec.yaml`,
`pubspec.lock`, `analysis_options.yaml`, `.metadata`, `.gitignore`, `README.md`, this file.

Do not keep (generated, can be rebuilt): `build\`, `dist\`, `.dart_tool\`, `.idea\`, `*.iml`,
`windows\flutter\ephemeral\`, `installer\vc_redist.x64.exe`.

Keep the finished installer and its SHA-256 hash outside the repository (release storage).

---------------------------------------------------------------------------

## 12. Licence note

PJSIP is licensed GPLv2 or under a paid commercial licence from Teluu. Read it before distributing VOXPHONE
outside your organisation. Third-party notices are in `installer\THIRD_PARTY_NOTICES.txt`.
