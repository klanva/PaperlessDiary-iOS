import argparse
import json
import os
import re
import sys
import urllib.parse
import xml.etree.ElementTree as ET

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def check_balanced_delimiters(text: str, path: str) -> list[str]:
    errs = []
    stack = []
    pairs = {"(": ")", "{": "}", "[": "]"}
    closing = {")": "(", "}": "{", "]": "["}
    i = 0
    n = len(text)
    in_line_comment = False
    in_block_comment = 0
    in_string = False
    in_multiline_string = False

    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""
        if in_line_comment:
            if ch == "\n":
                in_line_comment = False
            i += 1
            continue
        if in_block_comment > 0:
            if ch == "/" and nxt == "*":
                in_block_comment += 1
                i += 2
                continue
            if ch == "*" and nxt == "/":
                in_block_comment -= 1
                i += 2
                continue
            i += 1
            continue
        if in_multiline_string:
            if text[i : i + 3] == '"""':
                in_multiline_string = False
                i += 3
                continue
            if ch == "\\":
                if nxt == "(":
                    stack.append("{_INTERP")
                i += 2
                continue
            i += 1
            continue
        if in_string:
            if ch == "\\":
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
            continue

        if ch == "/" and nxt == "/":
            in_line_comment = True
            i += 2
            continue
        if ch == "/" and nxt == "*":
            in_block_comment = 1
            i += 2
            continue
        if text[i : i + 3] == '"""':
            in_multiline_string = True
            i += 3
            continue
        if ch == '"':
            in_string = True
            i += 1
            continue

        if ch in pairs:
            stack.append(ch)
        elif ch in closing:
            if not stack or stack[-1] != closing[ch]:
                if ch == ")":
                    pass
                else:
                    errs.append(f"{path}: unmatched '{ch}' around offset {i}")
                    break
            else:
                stack.pop()
        i += 1

    if in_string or in_multiline_string:
        errs.append(f"{path}: unclosed string literal")
    if in_block_comment > 0:
        errs.append(f"{path}: unclosed block comment")
    return errs


def audit_files() -> tuple[list[str], int]:
    errors = []
    swift_count = 0

    for dp, dirs, fns in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in {'.git', '.build', 'DerivedData', 'dist', 'Screenshots', 'Payload', '__pycache__'} and not d.endswith('.xcresult')]
        for fn in sorted(fns):
            if not fn.endswith((".swift", ".json", ".plist", ".entitlements")):
                continue
            fp = os.path.join(dp, fn)
            rel = os.path.relpath(fp, ROOT)
            with open(fp, "r", encoding="utf-8") as f:
                txt = f.read()

            if fn.endswith(".json"):
                try:
                    json.loads(txt)
                except Exception as exc:
                    errors.append(f"{rel}: invalid JSON: {exc}")
            elif fn.endswith(".plist") or fn.endswith(".entitlements"):
                try:
                    ET.fromstring(txt)
                except Exception as exc:
                    errors.append(f"{rel}: invalid XML plist/entitlements: {exc}")
            elif fn.endswith(".swift"):
                swift_count += 1
                if os.path.getsize(fp) == 0:
                    errors.append(f"{rel}: empty swift file")
                for marker in ("TODO", "FIXME", "Not implemented", "fatalError("):
                    if marker in txt and fn != "verify_project.py":
                        errors.append(f"{rel}: contains forbidden placeholder '{marker}'")
                if rel.startswith(os.path.join("Sources", "DiaryCore")):
                    for bad_imp in (
                        "import UIKit",
                        "import SwiftUI",
                        "import WebKit",
                        "import QuickLook",
                        "import WidgetKit",
                        "import ActivityKit",
                        "import CoreHaptics",
                        "import Charts",
                    ):
                        if bad_imp in txt:
                            errors.append(f"{rel}: DiaryCore must not import {bad_imp}")

                # Enforce centralized Liquid Glass HIG hygiene:
                # 1) No direct `.glassEffect` calls outside LiquidGlassStyle.swift (cards/rows stay clean)
                norm_rel = rel.replace("\\", "/")
                if ".glassEffect(" in txt and norm_rel != "App/Design/LiquidGlassStyle.swift":
                    errors.append(f"{norm_rel}: direct .glassEffect() outside App/Design/LiquidGlassStyle.swift violates two-layer HIG rule")
                if norm_rel.startswith("App/"):
                    if ".navigationBarHidden(" in txt:
                        errors.append(f"{norm_rel}: deprecated .navigationBarHidden( found")
                    if "showsIndicators: false" in txt:
                        errors.append(f"{norm_rel}: use .scrollIndicators(.hidden) instead of showsIndicators: false")
                    for banned in ("UIScreen.main", "ObservableObject", "NavigationView", "DiaryGlassAppearance"):
                        if banned in txt:
                            errors.append(f"{norm_rel}: Apple HIG / Swift 6 audit forbids '{banned}'")
                if norm_rel == "WidgetExtension/LessonLiveActivityWidget.swift" and ".activityBackgroundTint(.black" in txt:
                    errors.append(f"{norm_rel}: remove dark .activityBackgroundTint so iOS 26/27 uses native Liquid Glass on Lock Screen")
                if norm_rel.startswith("App/Views/") or norm_rel.startswith("App/System/"):
                    for eng in ("Live Activity", "Live Activities", "CoreHaptics", "Taptic Engine"):
                        if eng in txt:
                            errors.append(f"{norm_rel}: user-facing copy must stay pure Russian (found '{eng}')")
                errors.extend(check_balanced_delimiters(txt, rel))

    return errors, swift_count


def audit_platform_and_hig() -> list[str]:
    errs = []

    info_plist_path = os.path.join(ROOT, "App", "Info.plist")
    with open(info_plist_path, "r", encoding="utf-8") as f:
        info_txt = f.read()
    if "UIDesignRequiresCompatibility" in info_txt:
        errs.append("App/Info.plist: UIDesignRequiresCompatibility disables iOS 26/27 Liquid Glass")
    for req_key in ("NSSupportsLiveActivities", "NSFaceIDUsageDescription", "paperlessdiary", "UIApplicationShortcutItems"):
        if req_key not in info_txt:
            errs.append(f"App/Info.plist: missing '{req_key}'")

    glass_path = os.path.join(ROOT, "App", "Design", "LiquidGlassStyle.swift")
    with open(glass_path, "r", encoding="utf-8") as f:
        glass_txt = f.read()
    for token in (
        "accessibilityReduceTransparency",
        "accessibilityReduceMotion",
        "colorSchemeContrast",
        "floatingGlassClearCapsule",
        "Glass.clear",
        "matchedTransitionSource",
        "navigationTransition(.zoom",
        "#if compiler(>=6.2)",
        "if #available(iOS 26.0, *)",
        "GlassEffectContainer",
        ".tabBarMinimizeBehavior(.onScrollDown)",
        ".tabViewBottomAccessory",
        ".scrollEdgeEffectStyle(.soft",
        "SliderTick",
        "SliderTickContentForEach",
        "AdaptiveTickSlider",
        "adaptiveSheetChrome",
    ):
        if token not in glass_txt:
            errs.append(f"App/Design/LiquidGlassStyle.swift: missing '{token}'")

    required_tokens_by_file = {
        "App/Views/Planner/HomeworkPlannerView.swift": ["swipeActions", "contentTransition(.numericText())"],
        "App/Design/SubjectVisuals.swift": ["SubjectIconBadge", "SubjectVisuals"],
        "App/Views/Diary/LessonDetailSheet.swift": ["LessonDetailSheet", "SubjectIconBadge"],
        "App/Views/Auth/LoginView.swift": ["adaptiveZoomTransitionSource", "adaptiveZoomSheetTransition", "adaptiveGlassButton(prominent: true)"],
        "App/Views/Grades/GradesTabView.swift": [".searchable(", "contentTransition(.numericText())", "adaptiveSheetChrome", "thresholds.minForFive", "GradeDestinationView", "nearThresholdInsights", ".pickerStyle(.segmented)"],
        "App/Views/Grades/GradeDestinationView.swift": ["SubjectDetailView", "focusedMarkID", "requestedPeriod"],
        "App/Views/Food/SpendingChart.swift": ["chartXSelection", "spending.window", "accessibilityValue"],
        "App/State/LessonHistoryLoader.swift": ["Task.checkCancellation", "LessonHistoryEntry.entries", "savedOnly"],
        "App/Views/Grades/SubjectDetailView.swift": [".chartXSelection(", "thresholds.minForFive", "adaptiveSoftScrollEdge", "quickTargetPlanCard", "adaptiveZoomSheetTransition"],
        "App/Views/Grades/GradeSheets.swift": ["AdaptiveTickSlider", "contentTransition(.numericText())", "GradeThresholds", "GradeForecastHeroRow"],
        "App/Views/Diary/SubjectHistoryView.swift": [".searchable(", "ContentUnavailableView.search", "initialSubjectName"],
        "App/Views/Diary/DiaryTabView.swift": ["SchoolDateSheet", "embedInNavigationStack", "stepDiaryDay", "LessonDetailSheet", "adaptiveZoomSheetTransition"],
        "App/Views/Schedule/ScheduleTabView.swift": ["StructuredScheduleRow", "schedule.countdown", "SchoolDateSheet", "BreakTimelinePill", "adaptiveSoftScrollEdge", "SchoolWeekPicker", "vm.liveLesson", "SubjectIconBadge"],
        "App/Design/SchoolWeekPicker.swift": ["DatePicker", ".datePickerStyle(.graphical)", "DragGesture", "accessibilityReduceMotion", "floatingGlassCapsule", "sliderDetent", "accessibilityAddTraits"],
        "App/Views/Food/FoodTabView.swift": ["AdaptiveTickSlider", "adaptiveSheetChrome", "embedInNavigationStack", "floatingGlassClearCapsule", "appleWalletPassCard", "appleCardSpendingWidget", "adaptiveZoomSheetTransition"],
        "App/Views/More/MoreAndSettingsView.swift": ["AdaptiveTickSlider", "contentTransition(.numericText())", "DiaryAccentTheme", "embedInNavigationStack: false", "gradeRoundingCutoff"],
        "App/Views/MainTabView.swift": ["vm.followBells()", "globalBannerError"],
        "App/Views/Auth/ESIAWebLoginView.swift": ["WKUIDelegate", "createWebViewWith"],
        "App/State/AppViewModel.swift": ["import Observation", "@Observable", "syncPendingWidgetOverridesIfNeeded", "bellBoundaryDates", "func followBells"],
        "App/State/DiaryPreferences.swift": ["import Observation", "@Observable", "DiaryAccentTheme", "hapticsIntensity", "gradeRoundingCutoff"],
        "Shared/DiaryControlIntents.swift": ["ToggleHomeworkWidgetIntent"],
        "WidgetExtension/HomeworkWidget.swift": ["Button(intent: ToggleHomeworkWidgetIntent("],
        "Sources/DiaryCore/Persistence/SharedWidgetSnapshot.swift": ["bellBoundaryDates", "toggleTaskCompletion", "consumePendingWidgetOverrides"],
        "App/System/LessonLiveActivityController.swift": ["import Observation", "@Observable"],
        "App/System/BiometricLockManager.swift": ["import Observation", "@Observable"],
        "Sources/DiaryCore/Networking/DiaryAPIClient.swift": ["getJournalAllPages", "forceRefreshToken", "formatTransferAmount"],
        "Sources/DiaryCore/Domain/GradeCalculator.swift": ["GradeThresholds", "defaultCutoff: Double = 0.60"],
    }
    for rel_path, tokens in required_tokens_by_file.items():
        full_p = os.path.join(ROOT, rel_path.replace("/", os.sep))
        with open(full_p, "r", encoding="utf-8") as f:
            content = f.read()
        for t in tokens:
            if t not in content:
                errs.append(f"{rel_path}: missing required feature '{t}'")

    diary_view_path = os.path.join(ROOT, "App", "Views", "Diary", "DiaryTabView.swift")
    with open(diary_view_path, "r", encoding="utf-8") as f:
        if ".onLongPressGesture" in f.read():
            errs.append("App/Views/Diary/DiaryTabView.swift: remove competing .onLongPressGesture (conflicts with contextMenu & scrolling)")

    haptics_path = os.path.join(ROOT, "App", "Haptics", "HapticsManager.swift")
    with open(haptics_path, "r", encoding="utf-8") as f:
        hap_txt = f.read()
    for token in ("CHHapticEngine", "supportsHaptics", "CHHapticPattern", "taskComplete", "gradeUpgrade"):
        if token not in hap_txt:
            errs.append(f"App/Haptics/HapticsManager.swift: missing '{token}'")

    proj_path = os.path.join(ROOT, "project.yml")
    with open(proj_path, "r", encoding="utf-8") as f:
        proj_txt = f.read()
    for token in ("PaperlessDiaryWidgets", "embed: true", "PaperlessDiary.entitlements", "PaperlessDiaryWidgets.entitlements", 'iOS: "18.0"'):
        if token not in proj_txt:
            errs.append(f"project.yml: missing '{token}'")

    ci_path = os.path.join(ROOT, ".github", "workflows", "build-ipa.yml")
    with open(ci_path, "r", encoding="utf-8") as f:
        ci_txt = f.read()
    for token in ("runs-on: ${{ inputs.macos", "default: macos-26", "|| 'macos-26' }}", "swift test", "bash scripts/generate_project.sh", "scripts/verify_ipa.py", "DerivedData"):
        if token not in ci_txt:
            errs.append(f".github/workflows/build-ipa.yml: missing '{token}'")

    with open(os.path.join(ROOT, "scripts", "generate_project.sh"), encoding="utf-8") as f:
        generator = f.read()
    for token in ("xcodegen.artifactbundle.zip", "shasum -a 256 -c", '"$binary" generate'):
        if token not in generator:
            errs.append(f"scripts/generate_project.sh: missing '{token}'")
    if ci_txt.count("bash scripts/generate_project.sh") != 2:
        errs.append("Use the same project generator for the release and simulator jobs")

    intents_path = os.path.join(ROOT, "App", "System", "DiaryAppIntents.swift")
    with open(intents_path, "r", encoding="utf-8") as f:
        int_txt = f.read()
    if "AppShortcutsProvider" not in int_txt or "\\(.applicationName)" not in int_txt:
        errs.append("App/System/DiaryAppIntents.swift: AppShortcutsProvider must include \\(.applicationName) in phrases")

    return errs


def verify_against_har(har_path: str) -> tuple[list[str], list[str]]:
    if not os.path.exists(har_path):
        return [f"Missing HAR at {har_path}"], []

    with open(har_path, "r", encoding="utf-8", errors="replace") as f:
        har = json.load(f)

    entries = har.get("log", {}).get("entries", [])
    by_path = {}
    for e in entries:
        url = e.get("request", {}).get("url", "")
        u = urllib.parse.urlparse(url)
        resp_txt = e.get("response", {}).get("content", {}).get("text", "")
        status = e.get("response", {}).get("status", 0)
        if u.path.startswith("/api/") and status == 200 and resp_txt:
            by_path.setdefault(u.path, []).append((u.query, json.loads(resp_txt)))

    src_text = []
    for dp, _, fns in os.walk(os.path.join(ROOT, "Sources", "DiaryCore")):
        for fn in fns:
            if fn.endswith(".swift"):
                with open(os.path.join(dp, fn), "r", encoding="utf-8") as f:
                    src_text.append(f.read())
    all_core = "\n".join(src_text)

    checked = []
    mismatches = []

    expected_endpoints = {
        "/api/journal/person/related-person-list": ["p_page"],
        "/api/group/group/get-list-period": ["p_group_ids[]", "p_page"],
        "/api/journal/subject/list-studied": ["p_groups[]", "p_page"],
        "/api/journal/schedule/list-by-education": ["p_educations[]", "p_datetime_from", "p_datetime_to"],
        "/api/journal/lesson/list-by-education": ["p_educations[]", "p_datetime_from", "p_datetime_to"],
        "/api/journal/lesson/list-by-subject": ["p_educations[]", "p_groups[]", "p_subjects[]"],
        "/api/journal/esa/sso-key-url": ["p_redirect_url"],
    }
    android_endpoints = [
        "person/related-child-list",
        "estimate/table",
        "acs/list",
        "api/user/auth/login",
        "api/filekit/file/download",
        "fps/api/netrika/mobile/v1/",
        "\"accounts/\"",
        "\"sales/\"",
        "\"accounts/transfer\"",
    ]
    for ep in android_endpoints:
        if ep not in all_core:
            mismatches.append(f"Android endpoint missing in DiaryAPIClient: {ep}")
        else:
            checked.append(f"DEX endpoint verified in DiaryAPIClient: {ep}")

    for path, req_params in expected_endpoints.items():
        if path not in by_path:
            mismatches.append(f"Endpoint missing in HAR: {path}")
            continue
        short = path.replace("/api/journal/", "")
        if short not in all_core and path not in all_core:
            mismatches.append(f"Endpoint not referenced in DiaryAPIClient: {path}")
        for qp in req_params:
            if qp not in all_core:
                mismatches.append(f"Query param '{qp}' for {path} missing in DiaryAPIClient")
        _, payload = by_path[path][0]
        data = payload.get("data", {})
        items = data.get("items", []) if isinstance(data, dict) else []
        if items:
            sample = items[0]
            checked.append(f"{path}: {len(items)} items, keys={list(sample.keys())[:8]}")
        else:
            checked.append(f"{path}: 200 OK (keys={list(data.keys()) if isinstance(data, dict) else type(data).__name__})")

    sched_items = by_path.get("/api/journal/schedule/list-by-education", [(None, {})])[0][1].get("data", {}).get("items", [])
    lesson_items = by_path.get("/api/journal/lesson/list-by-education", [(None, {})])[0][1].get("data", {}).get("items", [])
    checked.append(f"HAR schedule raw items={len(sched_items)}, lesson items={len(lesson_items)}")
    return mismatches, checked


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Check project structure and optional local response shapes.")
    parser.add_argument("--har", metavar="PATH", help="Local portal capture for response-shape checks. Never add it to Git.")
    args = parser.parse_args()
    file_errs, swift_cnt = audit_files()
    hig_errs = audit_platform_and_hig()
    har_errs, har_info = verify_against_har(args.har) if args.har else ([], [])
    if not args.har:
        print("No private portal capture supplied. Running offline project checks only.")
    print(f"Audited Swift files: {swift_cnt}")
    for line in har_info:
        print("  HAR:", line)
    all_errs = file_errs + hig_errs + har_errs
    if all_errs:
        for e in all_errs:
            print("ERROR:", e)
        sys.exit(1)
    print("Project structure and local response shapes passed." if args.har else "Offline project checks passed.")
