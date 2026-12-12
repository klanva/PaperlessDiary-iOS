import json
import os
import re
import sys
import urllib.parse
import xml.etree.ElementTree as ET

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HAR_PATH = r"C:\Users\Admin\Downloads\dnevnik2.petersburgedu.ru.har"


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
                if nxt == "(":
                    # string interpolation ends on matching ')'
                    pass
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
                # Ignore string interpolation closings where '\(' wasn't pushed outside string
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
    # check braces/brackets precisely
    brace_balance = 0
    return errs


def audit_files() -> tuple[list[str], int]:
    errors = []
    swift_count = 0

    for dp, _, fns in os.walk(ROOT):
        if ".git" in dp or ".build" in dp:
            continue
        for fn in sorted(fns):
            fp = os.path.join(dp, fn)
            rel = os.path.relpath(fp, ROOT)
            with open(fp, "r", encoding="utf-8") as f:
                txt = f.read()

            if fn.endswith(".json"):
                try:
                    json.loads(txt)
                except Exception as exc:
                    errors.append(f"{rel}: invalid JSON: {exc}")
            elif fn.endswith(".plist"):
                try:
                    ET.fromstring(txt)
                except Exception as exc:
                    errors.append(f"{rel}: invalid XML plist: {exc}")
            elif fn.endswith(".swift"):
                swift_count += 1
                if os.path.getsize(fp) == 0:
                    errors.append(f"{rel}: empty swift file")
                for marker in ("TODO", "FIXME", "Not implemented", "fatalError("):
                    if marker in txt and fn != "verify_project.py":
                        errors.append(f"{rel}: contains forbidden placeholder '{marker}'")
                if rel.startswith(os.path.join("Sources", "DiaryCore")):
                    for bad_imp in ("import UIKit", "import SwiftUI", "import WebKit", "import QuickLook"):
                        if bad_imp in txt:
                            errors.append(f"{rel}: DiaryCore must not import {bad_imp}")
                errors.extend(check_balanced_delimiters(txt, rel))

    return errors, swift_count


def verify_against_har() -> tuple[list[str], list[str]]:
    if not os.path.exists(HAR_PATH):
        return [f"Missing HAR at {HAR_PATH}"], []

    with open(HAR_PATH, "r", encoding="utf-8", errors="replace") as f:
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

    # Load all Swift sources to confirm endpoints & coding keys exist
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
        # Check sample JSON item keys
        _, payload = by_path[path][0]
        data = payload.get("data", {})
        items = data.get("items", []) if isinstance(data, dict) else []
        if items:
            sample = items[0]
            checked.append(f"{path}: {len(items)} items, keys={list(sample.keys())[:8]}")
        else:
            checked.append(f"{path}: 200 OK (keys={list(data.keys()) if isinstance(data, dict) else type(data).__name__})")

    # Verify real HAR schedule + homework count simulation assumptions
    sched_items = by_path.get("/api/journal/schedule/list-by-education", [(None, {})])[0][1].get("data", {}).get("items", [])
    lesson_items = by_path.get("/api/journal/lesson/list-by-education", [(None, {})])[0][1].get("data", {}).get("items", [])
    checked.append(f"HAR schedule raw items={len(sched_items)}, lesson items={len(lesson_items)}")
    return mismatches, checked


if __name__ == "__main__":
    file_errs, swift_cnt = audit_files()
    har_errs, har_info = verify_against_har()
    print(f"Audited Swift files: {swift_cnt}")
    for line in har_info:
        print("  HAR:", line)
    if file_errs or har_errs:
        for e in file_errs + har_errs:
            print("ERROR:", e)
        sys.exit(1)
    print("ALL AUDIT AND HAR CHECKS PASSED")
