#!/bin/bash
set -euo pipefail
mkdir -p Screenshots
device=$(xcrun simctl list devices available -j | python3 -c '
import json, subprocess, sys
devices = json.load(sys.stdin)["devices"]
for runtime in sorted(devices, reverse=True):
    if "iOS-26-" not in runtime: continue
    phones = [d for d in devices[runtime] if d["name"].startswith("iPhone")]
    if not phones: continue
    preferred = ["iPhone 13 mini", "iPhone 12 mini", "iPhone SE (3rd generation)", "iPhone 16e", "iPhone 17e", "iPhone 16"]
    if not any(d["name"] == preferred[0] for d in phones):
        created = subprocess.run(["xcrun", "simctl", "create", "Diary Mini", "com.apple.CoreSimulator.SimDeviceType.iPhone-13-mini", runtime], text=True, stdout=subprocess.PIPE)
        if created.returncode == 0:
            phones.append({"name": preferred[0], "udid": created.stdout.strip()})
    phone = min(phones, key=lambda d: preferred.index(d["name"]) if d["name"] in preferred else len(preferred))
    print(runtime, phone["name"], file=sys.stderr)
    print(phone["udid"])
    break
else: sys.exit("No iOS 26 simulator available")')
# Boot and compile in parallel. Keep the boot screen and compiler time out of the recording.
xcrun simctl bootstatus "$device" -b &
boot=$!
tests=(-only-testing:DiaryUITests)
if [[ "${DIARY_UI_TARGET:-}" == "accessibility" ]]; then
  tests=(
    -only-testing:DiaryUITests/DiaryUITests/testDayAndWeekAccessibility
    -only-testing:DiaryUITests/DiaryUITests/testLargestTypeKeepsTheEntireAssignmentAndNextLessonSeparate
    -only-testing:DiaryUITests/DiaryUITests/testAccessibleTextInGradesFoodAndDay
  )
fi
build=(
  -project PaperlessDiary.xcodeproj -scheme PaperlessDiary
  -configuration Debug -destination "platform=iOS Simulator,id=$device"
  -derivedDataPath "$PWD/DerivedData" -parallel-testing-enabled NO
  "${tests[@]}"
  CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=-
)
xcodebuild build-for-testing "${build[@]}"
wait "$boot"
python3 -c 'import time; print(time.time())' > Screenshots/recording-start.txt
xcrun simctl io "$device" recordVideo --codec=h264 "$PWD/Screenshots/interactions.mp4" &
recorder=$!
stop_recording() {
  kill -INT "$recorder" 2>/dev/null || true
  wait "$recorder" || true
}
trap stop_recording EXIT
status=0
xcodebuild test-without-building "${build[@]}" \
  -resultBundlePath "$PWD/DiaryUI.xcresult" \
  | tee "$RUNNER_TEMP/ui-test.log" || status=$?
stop_recording
trap - EXIT
if [[ -d DiaryUI.xcresult ]]; then
  xcrun xcresulttool export attachments --path DiaryUI.xcresult --output-path Screenshots/attachments
fi
exit "$status"
