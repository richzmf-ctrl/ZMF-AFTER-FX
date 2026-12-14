#!/bin/bash
set -euo pipefail
xcodebuild -version
command -v xcodegen >/dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen
xcodegen --version || true
mkdir -p Generated
python3 Scripts/icon.py
xcodegen generate
export SIM_SDK=$(xcrun --sdk iphonesimulator --show-sdk-version)
device=$(xcrun simctl list devices available -j | python3 -c '
import sys,json,os
pairs=[(d["name"]=="iPhone 16 Pro",tuple(map(int,r.split("iOS-")[1].split("-"))),d["udid"]) for r,ds in json.load(sys.stdin)["devices"].items() if ".iOS-" in r for d in ds if d["name"].startswith("iPhone") and 17<=int(r.split("iOS-")[1].split("-")[0])<=int(os.environ["SIM_SDK"].split(".")[0])]
print(max(pairs)[2])')
xcodebuild -project ZMFAfterFX.xcodeproj -scheme ZMFAfterFX -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO -resultBundlePath TestResults.xcresult test
