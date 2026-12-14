#!/bin/bash
set -euo pipefail
app=ZMFAfterFX
name="$app-V0.1.0.ipa"
mkdir -p dist/Payload
xcodebuild -project "$app.xcodeproj" -scheme "$app" -configuration Release -destination "generic/platform=iOS" -archivePath dist/device.xcarchive archive CODE_SIGNING_ALLOWED=NO ARCHS=arm64
ditto "dist/device.xcarchive/Products/Applications/$app.app" "dist/Payload/$app.app"
cd dist
bundle="Payload/$app.app"
xcrun lipo "$bundle/$app" -verify_arch arm64
python3 - <<'PY'
import plistlib
from pathlib import Path
bundle=Path("Payload/ZMFAfterFX.app")
with (bundle / "Info.plist").open("rb") as f:
    doc=plistlib.load(f)
assert doc["CFBundleSupportedPlatforms"]==["iPhoneOS"]
assert doc["CFBundleShortVersionString"]=="0.1.0"
assert doc["CFBundleIdentifier"]=="com.zmftech.afterfx"
for file in Path("../Benchmarks").glob("*.editdna"):
    assert (bundle/file.name).is_file(), file.name
PY
if codesign -d "$bundle" 2>/dev/null; then codesign --remove-signature "$bundle"; fi
zip -qry "$name" Payload
unzip -tq "$name"
shasum -a 256 "$name" > "$name.sha256"
