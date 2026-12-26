<#
  One-time project setup. Run from the VOXPHONE folder:
    powershell -ExecutionPolicy Bypass -File tools\setup.ps1

  `flutter create` generates the Windows runner (windows\ folder) that this repository does not ship.
  Existing lib\ and pubspec.yaml are kept.
#>
$ErrorActionPreference = "Stop"
Set-Location "$PSScriptRoot\.."

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw "Flutter SDK not found on PATH (https://docs.flutter.dev/get-started/install/windows)." }

if (-not (Test-Path "windows\runner")) {
  flutter create --platforms=windows --project-name voxphone --org com.pulse .
}
if (Test-Path "windows\runner\resources") {
  Copy-Item "assets\app_icon.ico" "windows\runner\resources\app_icon.ico" -Force
}
flutter pub get
Write-Host ""
Write-Host "Next:" -ForegroundColor Green
Write-Host "  UI only (no SIP):  flutter run -d windows --dart-define=MOCK=true"
Write-Host "  Real SIP:          build PJSIP (tools\build_pjsip.ps1), set PJSIP_DIR, then flutter run -d windows"
