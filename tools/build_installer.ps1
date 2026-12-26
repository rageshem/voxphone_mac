<#
  ONE command that produces the finished installer for your users:

    powershell -ExecutionPolicy Bypass -File tools\build_installer.ps1

  It does everything itself: prepares the Flutter project, builds the SIP engine (PJSIP) if it is not
  built yet, builds the app, bundles the Microsoft runtime (signature checked), signs the files when a
  code-signing certificate is configured, and creates  dist\VOXPHONE-Setup-<version>.exe

  End users only run that .exe. They never touch PJSIP, environment variables or the command line.

  Needs once on the build PC: Flutter SDK, Visual Studio 2022 with "Desktop development with C++", git.
  Inno Setup 6 is installed automatically through winget when it is missing.

  Optional code signing (removes the Windows SmartScreen warning). Set ONE of:
    VOX_SIGN_THUMBPRINT   thumbprint of a certificate in the Windows certificate store (preferred)
    VOX_SIGN_PFX + VOX_SIGN_PASSWORD   a .pfx file and its password
  Without a certificate the installer is built unsigned and the script says so at the end.
#>
$ErrorActionPreference = "Stop"
Set-Location "$PSScriptRoot\.."
$root = (Get-Location).Path

function Need($cmd, $hint) {
  if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) { throw "$cmd not found. $hint" }
}
function Run($exe, [string[]]$arguments) {
  & $exe @arguments
  if ($LASTEXITCODE -ne 0) { throw "$exe failed (exit code $LASTEXITCODE)." }
}

# --- 0. Build tools: installed automatically when missing (first run only)
function Add-Path($dir) { if ($dir -and (Test-Path $dir) -and ($env:PATH -notlike "*$dir*")) { $env:PATH = "$dir;$env:PATH" } }

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
  Add-Path "$env:ProgramFiles\Git\cmd"
}
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
  if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { throw "Git is missing and winget is not available. Install Git from https://git-scm.com/download/win and run again." }
  Write-Host "Installing Git..." -ForegroundColor Cyan
  winget install --id Git.Git -e --silent --accept-package-agreements --accept-source-agreements | Out-Null
  Add-Path "$env:ProgramFiles\Git\cmd"
}
Need git "Git could not be installed automatically. Install it from https://git-scm.com/download/win"

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
  $fl = "$root\build\flutter"
  if (-not (Test-Path "$fl\bin\flutter.bat")) {
    Write-Host "Downloading the Flutter SDK (one time, a few minutes)..." -ForegroundColor Cyan
    Run git @("clone", "--depth", "1", "--branch", "stable", "https://github.com/flutter/flutter.git", $fl)
  }
  Add-Path "$fl\bin"
  Run flutter @("--version")
  Run flutter @("precache", "--windows")
}
Need flutter "Flutter could not be set up automatically. See https://docs.flutter.dev/get-started/install/windows"

# Visual Studio C++ tools (needed to compile the app and the SIP engine)
$vw = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$hasVc = (Test-Path $vw) -and (& $vw -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath)
if (-not $hasVc) {
  Write-Host "The Visual Studio C++ build tools are required (about 6 GB download, needs administrator rights)." -ForegroundColor Yellow
  if ((Read-Host "Install them now? (Y/N)") -notmatch '^[Yy]') { throw "Install 'Visual Studio Build Tools 2022' with the 'Desktop development with C++' workload, then run this again." }
  if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { throw "winget is not available. Install the Build Tools manually from https://visualstudio.microsoft.com/downloads/" }
  winget install --id Microsoft.VisualStudio.2022.BuildTools -e --accept-package-agreements --accept-source-agreements --override "--wait --quiet --norestart --add Microsoft.VisualStudio.Workload.VCTools --add Microsoft.VisualStudio.Component.VC.ATL --includeRecommended"
  if ($LASTEXITCODE -ne 0) { throw "The Visual Studio Build Tools installation did not finish (exit code $LASTEXITCODE). Run this script from an administrator PowerShell and try again." }
}

# The secure-storage plugin needs the ATL headers (a separate Visual Studio component).
$vsPath = & $vw -latest -products * -property installationPath
$hasAtl = & $vw -latest -products * -requires Microsoft.VisualStudio.Component.VC.ATL -property installationPath
if (-not $hasAtl) {
  Write-Host "Adding the Visual Studio ATL component (small download). Approve the Windows administrator prompt." -ForegroundColor Cyan
  $setup = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\setup.exe"
  $argList = "modify --installPath `"$vsPath`" --add Microsoft.VisualStudio.Component.VC.ATL --quiet --norestart"
  $pr = Start-Process -FilePath $setup -ArgumentList $argList -Verb RunAs -Wait -PassThru
  if ($pr.ExitCode -notin 0, 3010) { throw "Adding the ATL component failed (exit code $($pr.ExitCode)). Open 'Visual Studio Installer' > Modify > Individual components > 'C++ ATL for latest v143 build tools (x86 & x64)' and install it." }
}

# Flutter plugins on Windows need symbolic-link support (Windows 'Developer Mode').
# Read the setting itself: creating a test link from Windows PowerShell fails even when it is on.
$devKey = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock"
$devOn = (Get-ItemProperty -Path $devKey -Name AllowDevelopmentWithoutDevLicense -ErrorAction SilentlyContinue).AllowDevelopmentWithoutDevLicense -eq 1
if (-not $devOn) {
  $tmp = Join-Path $env:TEMP ("vox_link_" + [guid]::NewGuid().ToString("N"))
  cmd /c "mklink /D `"$tmp`" `"$env:TEMP`"" 2>$null | Out-Null   # mklink honours Developer Mode for normal users
  if (Test-Path $tmp) { cmd /c "rmdir `"$tmp`"" | Out-Null; $devOn = $true }
}
if (-not $devOn) {
  $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  if ($admin) {
    reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock" /t REG_DWORD /f /v AllowDevelopmentWithoutDevLicense /d 1 | Out-Null
    Write-Host "Windows Developer Mode switched on (needed by Flutter plugins)." -ForegroundColor Cyan
  } else {
    Start-Process "ms-settings:developers"
    throw "Developer Mode is off. Turn it on in the Windows settings window that just opened (or run this script as administrator once), then run it again."
  }
}

# --- 1. Flutter project files (windows\ runner, packages, app icon)
Run powershell @("-ExecutionPolicy", "Bypass", "-File", "$root\tools\setup.ps1")

# --- 2. SIP engine: build PJSIP automatically when needed, so the installer always contains it
if (-not $env:PJSIP_DIR) { $env:PJSIP_DIR = "$root\build\pjproject" }
$libs = @(Get-ChildItem "$env:PJSIP_DIR\lib\*x86_64-x64-vc*-Release.lib" -ErrorAction SilentlyContinue)
if ($libs.Count -eq 0) {
  Write-Host "Building the SIP engine (PJSIP). This takes a while the first time..." -ForegroundColor Cyan
  Run powershell @("-ExecutionPolicy", "Bypass", "-File", "$root\tools\build_pjsip.ps1", "-Target", $env:PJSIP_DIR)
  $libs = @(Get-ChildItem "$env:PJSIP_DIR\lib\*x86_64-x64-vc*-Release.lib" -ErrorAction SilentlyContinue)
}
if ($libs.Count -eq 0) { throw "The SIP engine was not built. The installer is not created without it." }

# --- 3. The app
# A moved or renamed project folder leaves a CMake cache that still points at the old path. It is removed, so
# CMake starts clean instead of stopping with "The current CMakeCache.txt directory ... is different".
$cmakeCache = "$root\build\windows\x64\CMakeCache.txt"
if (Test-Path $cmakeCache) {
  $m = Select-String -Path $cmakeCache -Pattern '^CMAKE_HOME_DIRECTORY:INTERNAL=(.+)$' | Select-Object -First 1
  $cachedSrc = if ($m) { $m.Matches[0].Groups[1].Value.Trim() } else { "" }
  $wantSrc = "$root\windows"
  if (($cachedSrc -replace '\\', '/').TrimEnd('/') -ine ($wantSrc -replace '\\', '/').TrimEnd('/')) {
    Write-Host "The project folder was moved or renamed: clearing the old build files..." -ForegroundColor Yellow
    Remove-Item "$root\build\windows" -Recurse -Force
  }
}
Run flutter @("build", "windows", "--release")
$rel = "$root\build\windows\x64\runner\Release"
if (-not (Test-Path "$rel\voxphone.exe")) { throw "voxphone.exe was not produced." }
if (-not (Test-Path "$rel\voxphone_sip_plugin.dll")) { throw "The SIP plugin is missing from the build." }

# --- 4. Code signing (optional)
$signed = $false
function Get-SignTool {
  $c = Get-Command signtool.exe -ErrorAction SilentlyContinue
  if ($c) { return $c.Source }
  $kits = "${env:ProgramFiles(x86)}\Windows Kits\10\bin"
  if (Test-Path $kits) {
    return (Get-ChildItem "$kits\*\x64\signtool.exe" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName)
  }
}
function Sign-File($file) {
  if (-not ($env:VOX_SIGN_THUMBPRINT -or $env:VOX_SIGN_PFX)) { return }
  $st = Get-SignTool
  if (-not $st) { throw "signtool.exe not found (install the Windows SDK) but a signing certificate is configured." }
  $a = @("sign", "/fd", "SHA256", "/tr", "http://timestamp.digicert.com", "/td", "SHA256")
  if ($env:VOX_SIGN_THUMBPRINT) { $a += @("/sha1", $env:VOX_SIGN_THUMBPRINT) }
  else { $a += @("/f", $env:VOX_SIGN_PFX, "/p", $env:VOX_SIGN_PASSWORD) }
  Run $st ($a + $file)
  $script:signed = $true
}
Sign-File "$rel\voxphone.exe"
Sign-File "$rel\voxphone_sip_plugin.dll"

# --- 5. Microsoft Visual C++ runtime, verified before it is bundled
$redist = "$root\installer\vc_redist.x64.exe"
if (-not (Test-Path $redist)) {
  Invoke-WebRequest -Uri "https://aka.ms/vs/17/release/vc_redist.x64.exe" -OutFile $redist
}
$sig = Get-AuthenticodeSignature $redist
if ($sig.Status -ne "Valid" -or $sig.SignerCertificate.Subject -notmatch "Microsoft Corporation") {
  Remove-Item $redist -Force
  throw "vc_redist.x64.exe does not have a valid Microsoft signature. Not bundled."
}

# --- 6. Inno Setup (installed automatically when missing)
function Find-Iscc {
  @(
    (Get-Command ISCC.exe -ErrorAction SilentlyContinue).Source,
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
  ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}
$iscc = Find-Iscc
if (-not $iscc -and (Get-Command winget -ErrorAction SilentlyContinue)) {
  Write-Host "Installing Inno Setup..." -ForegroundColor Cyan
  winget install --id JRSoftware.InnoSetup -e --silent --accept-package-agreements --accept-source-agreements | Out-Null
  $iscc = Find-Iscc
}
if (-not $iscc) { throw "Inno Setup 6 not found and could not be installed. Get it from https://jrsoftware.org/isdl.php" }

$ver = ((Select-String -Path "$root\pubspec.yaml" -Pattern '^version:\s*([0-9.]+)').Matches[0].Groups[1].Value)
Run $iscc @("/DAppVersion=$ver", "$root\installer\voxphone.iss")

$out = "$root\dist\VOXPHONE-Setup-$ver.exe"
Sign-File $out

Write-Host ""
Write-Host "Installer: $out" -ForegroundColor Green
Write-Host "SHA-256:   $((Get-FileHash $out -Algorithm SHA256).Hash)"
if ($signed) { Write-Host "Signed:    yes" -ForegroundColor Green }
else { Write-Host "Signed:    NO - Windows SmartScreen will warn users. Set VOX_SIGN_THUMBPRINT (or VOX_SIGN_PFX + VOX_SIGN_PASSWORD) and run again." -ForegroundColor Yellow }
