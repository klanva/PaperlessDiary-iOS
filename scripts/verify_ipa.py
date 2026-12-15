"""Inspect an unsigned iPhone archive without extracting or installing it."""
import argparse
import hashlib
import plistlib
import re
import struct
import zipfile
from pathlib import Path

APP = "Payload/PaperlessDiary.app"
WIDGETS = f"{APP}/PlugIns/PaperlessDiaryWidgets.appex"
BUNDLE_ID = "com.andrewbpc.paperlessdiary"
PROJECT = Path(__file__).resolve().parents[1] / "project.yml"


def require(condition, note):
    if not condition:
        raise ValueError(note)


def verify(path, project):
    config = project.read_text(encoding="utf-8")
    versions = re.findall(r'MARKETING_VERSION:\s*"([\d.]+)"', config)
    builds = re.findall(r'CURRENT_PROJECT_VERSION:\s*"(\d+)"', config)
    require(len(versions) == 2 and len(set(versions)) == 1, "Project versions differ")
    require(len(builds) == 2 and len(set(builds)) == 1, "Project build numbers differ")
    version, build = versions[0], builds[0]
    with zipfile.ZipFile(path) as archive:
        require(archive.testzip() is None, "Archive contains corrupt entries")
        paths = archive.namelist()
        require(len(paths) == len(set(paths)), "Duplicate paths in archive")
        require(not any(p.endswith(".xctest/") or "/_CodeSignature/" in p or
                        p.endswith("embedded.mobileprovision") for p in paths),
                "Expected an unsigned release archive without test bundles")
        for root, identifier in [(APP, BUNDLE_ID), (WIDGETS, BUNDLE_ID + ".widgets")]:
            info = plistlib.loads(archive.read(root + "/Info.plist"))
            for key, expected in {
                "CFBundleIdentifier": identifier,
                "CFBundleShortVersionString": version,
                "CFBundleVersion": build,
                "DTPlatformName": "iphoneos",
                "MinimumOSVersion": "18.0",
            }.items():
                require(info.get(key) == expected, f"{root} {key} expected {expected}, got {info.get(key)}")
            with archive.open(root + "/" + info["CFBundleExecutable"]) as binary:
                magic, cpu = struct.unpack("<II", binary.read(8))
            require(magic == 0xFEEDFACF and cpu == 0x0100000C, f"{root} is not an arm64 iPhone executable")
            if root == APP:
                require("fetch" in info.get("UIBackgroundModes", []), "Missing background refresh mode")
                require(identifier + ".refresh" in info.get("BGTaskSchedulerPermittedIdentifiers", []),
                        "Missing background refresh identifier")
                require(any("paperlessdiary" in item.get("CFBundleURLSchemes", [])
                            for item in info.get("CFBundleURLTypes", [])), "Missing diary URL scheme")
            else:
                point = info.get("NSExtension", {}).get("NSExtensionPointIdentifier")
                require(point == "com.apple.widgetkit-extension", "Missing WidgetKit extension point")
            print(f"{identifier} {version} ({build}), arm64, iOS {info['MinimumOSVersion']}+")
    print(hashlib.sha256(path.read_bytes()).hexdigest(), path.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--project", type=Path, default=PROJECT)
    args = parser.parse_args()
    verify(args.ipa, args.project)
