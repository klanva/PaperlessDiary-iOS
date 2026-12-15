#!/bin/bash
set -euo pipefail

# The official artifact bundle contains both Intel and Apple silicon executables
# alongside the setting presets. Keep the same generator on all CI runners.
version=2.49.0
sha256=06e03a845e559e433f7f74e44c95f40e098ce0a0b9eb55a46fccabd83ed0db18
tools=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/diary-xcodegen.XXXXXX")
archive="$tools/xcodegen.artifactbundle.zip"
curl --fail --location --silent --show-error --retry 3 \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.artifactbundle.zip" \
  -o "$archive"
printf '%s  %s\n' "$sha256" "$archive" | shasum -a 256 -c -
unzip -q "$archive" -d "$tools"
binary="$tools/xcodegen.artifactbundle/xcodegen-$version-macosx/bin/xcodegen"
"$binary" generate
