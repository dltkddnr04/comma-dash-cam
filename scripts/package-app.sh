#!/bin/bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: scripts/package-app.sh [--no-dmg]

Builds the native SwiftPM executable and assembles a macOS .app bundle in dist/.
By default, also creates a drag-install DMG. Does not install into /Applications.

Environment:
  APP_VERSION   Bundle version (default: 0.1.0)
  SIGN_IDENTITY codesign identity (default: ad-hoc signing with '-').
                Use a Developer ID Application identity for notarizable builds.
  PYTHON_BIN    Python 3.12 used only to build the standalone log worker (default: python3.12).
USAGE
}

make_dmg=1
case "${1:-}" in
  "") ;;
  --no-dmg) make_dmg=0 ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

repo_root="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
app_version="${APP_VERSION:-0.1.0}"
sign_identity="${SIGN_IDENTITY:--}"
if [[ ! "$app_version" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]; then
  echo "APP_VERSION must use two or three numeric components (for example 0.1.0)." >&2
  exit 2
fi

dist_dir="$repo_root/dist"
app_name="Comma Dash Cam.app"
app_path="$dist_dir/$app_name"
release_binary_name="CommaDashCamApp"
mkdir -p "$dist_dir"

cd "$repo_root"
worker_build_dir="$repo_root/.build/rlog-worker"
PYTHON_BIN="${PYTHON_BIN:-python3.12}" "$repo_root/Workers/RLogWorker/build_worker.sh" "$worker_build_dir"
worker_path="$worker_build_dir/comma-rlog-worker"
if [[ ! -x "$worker_path" ]]; then
  echo "Expected standalone log worker was not produced: $worker_path" >&2
  exit 1
fi

swift build -c release --product CommaDashCamApp
bin_dir="$(swift build -c release --show-bin-path)"
binary_path="$bin_dir/$release_binary_name"
if [[ ! -x "$binary_path" ]]; then
  echo "Expected executable was not produced: $binary_path" >&2
  exit 1
fi

rm -rf "$app_path"
contents="$app_path/Contents"
mkdir -p "$contents/MacOS" "$contents/Helpers" "$contents/Resources/ThirdPartyNotices"
ditto "$binary_path" "$contents/MacOS/CommaDashCamApp"
ditto "$worker_path" "$contents/Helpers/comma-rlog-worker"
chmod 755 "$contents/Helpers/comma-rlog-worker"
ditto "$repo_root/Workers/RLogWorker/resources/licenses" "$contents/Resources/ThirdPartyNotices/SchemaLicenses"
ditto "$repo_root/Workers/RLogWorker/THIRD_PARTY_NOTICES.md" "$contents/Resources/ThirdPartyNotices/THIRD_PARTY_NOTICES.md"
ditto "$repo_root/Workers/RLogWorker/SCHEMA_PROVENANCE.md" "$contents/Resources/ThirdPartyNotices/SCHEMA_PROVENANCE.md"
cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>CommaDashCamApp</string>
  <key>CFBundleIdentifier</key><string>com.comma-dash-cam.app</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>Comma Dash Cam</string>
  <key>CFBundleDisplayName</key><string>Comma Dash Cam</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleSupportedPlatforms</key>
  <array><string>MacOSX</string></array>
  <key>CFBundleShortVersionString</key><string>$app_version</string>
  <key>CFBundleVersion</key><string>$app_version</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
printf 'APPL????' > "$contents/PkgInfo"

if [[ "$sign_identity" == "-" ]]; then
  codesign --force --deep --sign - "$app_path"
else
  codesign --force --deep --options runtime --timestamp --sign "$sign_identity" "$app_path"
fi
codesign --verify --deep --strict --verbose=2 "$app_path"

echo "Created app bundle: $app_path"
echo "Launch with: open \"$app_path\""

if [[ "$make_dmg" -eq 1 ]]; then
  dmg_root="$dist_dir/.dmg-root"
  dmg_path="$dist_dir/Comma Dash Cam.dmg"
  rm -rf "$dmg_root" "$dmg_path"
  mkdir -p "$dmg_root"
  ditto "$app_path" "$dmg_root/$app_name"
  ln -s /Applications "$dmg_root/Applications"
  hdiutil create -volname "Comma Dash Cam" -srcfolder "$dmg_root" -ov -format UDZO "$dmg_path"
  rm -rf "$dmg_root"
  echo "Created drag-install disk image: $dmg_path"
fi
