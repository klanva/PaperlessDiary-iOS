#!/bin/bash
set -euo pipefail
mkdir -p Screenshots
device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
for runtime in sorted(devices, reverse=True):
    if "iOS-26-" not in runtime: continue
    phones = [d for d in devices[runtime] if d["name"].startswith("iPhone")]
    if not phones: continue
    preferred = ["iPhone SE (3rd generation)", "iPhone 16e", "iPhone 17e", "iPhone 16"]
    phone = min(phones, key=lambda d: preferred.index(d["name"]) if d["name"] in preferred else len(preferred))
    print(runtime, phone["name"], file=sys.stderr)
    print(phone["udid"])
    break
else: sys.exit("No iOS 26 simulator available")')
xcrun simctl bootstatus "$device" -b
status=0
xcodebuild test -project PaperlessDiary.xcodeproj -scheme PaperlessDiary \
  -configuration Debug -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath "$PWD/DerivedData" -resultBundlePath "$PWD/DiaryUI.xcresult" \
  -parallel-testing-enabled NO -only-testing:DiaryUITests \
  CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=- \
  | tee "$RUNNER_TEMP/ui-test.log" || status=$?
if [[ -d DiaryUI.xcresult ]]; then
  xcrun xcresulttool export attachments --path DiaryUI.xcresult --output-path Screenshots
fi
exit "$status"
