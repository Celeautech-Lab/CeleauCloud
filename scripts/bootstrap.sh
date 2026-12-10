#!/usr/bin/env bash
# Generates the native platform folders (android/, ios/, linux/, windows/,
# macos/) with `flutter create`, then the launcher icons. Files already in the
# repository (AndroidManifest.xml, macOS entitlements, window titles...) are
# kept: flutter create never overwrites an existing file unless --overwrite is
# passed. For iOS, the generated Info.plist is then completed by
# scripts/ios_setup.dart (display name and privacy strings).
#
# Usage: scripts/bootstrap.sh [platforms]
#   default: android,linux,windows,macos (+ ios on macOS)
set -euo pipefail
cd "$(dirname "$0")/.."

DEFAULT_PLATFORMS="android,linux,windows,macos"
if [[ "$(uname -s)" == "Darwin" ]]; then
  DEFAULT_PLATFORMS="${DEFAULT_PLATFORMS},ios"
fi
PLATFORMS="${1:-${DEFAULT_PLATFORMS}}"

echo "==> flutter create (platforms: ${PLATFORMS})"
flutter create --no-pub --org com.celeautech --project-name celeau_cloud \
  --platforms "${PLATFORMS}" .

echo "==> flutter pub get"
flutter pub get

echo "==> Launcher icons from assets/icon/"
dart run flutter_launcher_icons

if [[ ",${PLATFORMS}," == *",ios,"* ]]; then
  echo "==> iOS: Info.plist settings and launcher icons"
  dart run scripts/ios_setup.dart
  dart run flutter_launcher_icons -f scripts/icons_ios.yaml
fi

echo "Done. Run: flutter run"
