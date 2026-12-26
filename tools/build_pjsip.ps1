<#
  Builds PJSIP (static, x64, Release) with the audio codecs VOXPHONE can offer.
  Run once from a "x64 Native Tools Command Prompt for VS 2022" PowerShell, or any shell where
  msbuild.exe is on the PATH. Needs: Visual Studio 2022 (Desktop C++), git.

    powershell -ExecutionPolicy Bypass -File tools\build_pjsip.ps1 -Target C:\dev\pjproject

  Afterwards set the environment variable PJSIP_DIR to that folder and run `flutter build windows`.

  TLS
    SIP over TLS (Transport = TLS in an account) uses the Windows built-in Schannel library: nothing extra to install.
    Schannel checks server certificates against the Windows certificate store (a CA file in the app settings is ignored).
    A self-signed server certificate must be added to 'Trusted Root Certification Authorities' on the PC,
    or the TLS certificate check in VOXPHONE switched off (lab use only).

  Codec notes
    Built in:   G.711 (PCMU/PCMA), G.722, GSM, iLBC, Speex, L16.
    Opus:       add -OpusDir <folder with opus headers + opus.lib> to enable it.
    G.729:      needs a third-party library with its own licence (not included, off by default).
  Licence: PJSIP is GPLv2 or a paid commercial licence from Teluu. Read it before you distribute VOXPHONE.
#>
param(
  [string]$Target = "$PSScriptRoot\..\build\pjproject",
  [string]$Tag = "2.15",
  [string]$OpusDir = "",
  [switch]$Clean          # rebuild every library from scratch (needed after the settings in config_site.h change)
)

$ErrorActionPreference = "Stop"
if (-not (Get-Command msbuild.exe -ErrorAction SilentlyContinue)) {
  # Find Visual Studio's MSBuild automatically, so no special prompt is needed.
  $vw = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
  $mb = if (Test-Path $vw) { & $vw -latest -products * -requires Microsoft.Component.MSBuild -find "MSBuild\**\Bin\MSBuild.exe" | Select-Object -First 1 }
  if (-not $mb) { throw "Visual Studio 2022 with the 'Desktop development with C++' workload was not found." }
  $env:PATH = "$(Split-Path $mb);$env:PATH"
}
if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) { throw "git.exe not found." }

if (-not (Test-Path "$Target\.git")) {
  git clone --depth 1 --branch $Tag https://github.com/pjsip/pjproject.git $Target
}

$cfg = @"
#define PJ_HAS_IPV6                  1
#define PJMEDIA_HAS_VIDEO            0
#define PJSUA_MAX_CALLS              8
#define PJSUA_MAX_ACC                8
#define PJMEDIA_HAS_G711_CODEC       1
#define PJMEDIA_HAS_G722_CODEC       1
#define PJMEDIA_HAS_GSM_CODEC        1
#define PJMEDIA_HAS_ILBC_CODEC       1
#define PJMEDIA_HAS_SPEEX_CODEC      1
#define PJMEDIA_HAS_L16_CODEC        1
#define PJMEDIA_HAS_SRTP             1
#define PJ_HAS_SSL_SOCK              1
#define PJ_SSL_SOCK_IMP              PJ_SSL_SOCK_IMP_SCHANNEL
"@
if ($OpusDir -ne "") { $cfg += "`r`n#define PJMEDIA_HAS_OPUS_CODEC 1`r`n" }
Set-Content -Path "$Target\pjlib\include\pj\config_site.h" -Value $cfg -Encoding ASCII

$sln = Join-Path $Target "pjproject-vs14.sln"
if (-not (Test-Path $sln)) { throw "Solution not found: $sln" }

$extra = @()
if ($OpusDir -ne "") { $extra += "/p:OPUS_DIR=$OpusDir" }

# Build every static library the plugin links (a single solution target does not build its dependencies).
$targets = "pjlib;pjlib_util;pjnath;pjmedia;pjmedia_audiodev;pjmedia_videodev;pjmedia_codec;pjsip_core;pjsip_simple;pjsip_ua;pjsua_lib;pjsua2_lib;libsrtp;libgsmcodec;libilbccodec;libresample;libspeex;libg7221codec;libmilenage"
if ($Clean) { $targets = (($targets -split ";" | ForEach-Object { "$($_):Rebuild" }) -join ";") }
msbuild $sln /m /p:Configuration=Release /p:Platform=x64 /p:PlatformToolset=v143 "/t:$targets" @extra
if ($LASTEXITCODE -ne 0) { throw "PJSIP build failed." }

# Visual Studio leaves each library in its own component folder; gather them in one place for the plugin.
$root = (Resolve-Path $Target).Path
$out = Join-Path $root "lib"
New-Item -ItemType Directory -Force -Path $out | Out-Null
foreach ($d in "pjlib","pjlib-util","pjnath","pjmedia","pjsip","third_party") {
  Get-ChildItem (Join-Path $root "$d\lib\*x86_64-x64-vc*-Release.lib") -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -notlike "libpjproject*" } | Copy-Item -Destination $out -Force
}
$n = @(Get-ChildItem "$out\*-Release.lib").Count
if ($n -lt 10) { throw "Only $n PJSIP libraries were produced; expected at least 10." }
Write-Host "PJSIP ready: $n libraries in $out" -ForegroundColor Green
