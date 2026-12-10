# Windows equivalent of scripts/bootstrap.sh
# Usage: powershell -ExecutionPolicy Bypass -File scripts\bootstrap.ps1 [-Platforms "windows,android"]
param([string]$Platforms = "android,linux,windows,macos")
$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

Write-Host "==> flutter create (platforms: $Platforms)"
flutter create --no-pub --org com.celeautech --project-name celeau_cloud --platforms $Platforms .
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "==> flutter pub get"
flutter pub get
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "==> Launcher icons from assets/icon/"
dart run flutter_launcher_icons
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

if (",$Platforms," -like "*,ios,*") {
    Write-Host "==> iOS: Info.plist settings and launcher icons"
    dart run scripts/ios_setup.dart
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    dart run flutter_launcher_icons -f scripts/icons_ios.yaml
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

Write-Host "Done. Run: flutter run"
