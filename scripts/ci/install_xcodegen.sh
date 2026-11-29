#!/usr/bin/env bash
# Installs a pinned XcodeGen release into ./build/tools (no sudo, no Homebrew).
# The checksum was recorded on 2026-11-25 from the GitHub release asset
# (trust-on-first-use). Change version and checksum together.
set -euo pipefail

XCODEGEN_VERSION="${XCODEGEN_VERSION:-2.47.0}"
XCODEGEN_SHA256="${XCODEGEN_SHA256:-6ef12a3ef5327c2c713397f46d9160550f8b1cdc5c925cd884d65c77c9f696cd}"
TOOLS_DIR="${KAT_TOOLS_DIR:-build/tools}"
URL="https://github.com/yonaskolb/XcodeGen/releases/download/${XCODEGEN_VERSION}/xcodegen.zip"

mkdir -p "$TOOLS_DIR"
zip_path="$TOOLS_DIR/xcodegen-${XCODEGEN_VERSION}.zip"

if [[ ! -f "$zip_path" ]]; then
  echo "Downloading XcodeGen ${XCODEGEN_VERSION}"
  curl -fsSL --retry 3 -o "$zip_path.part" "$URL"
  mv "$zip_path.part" "$zip_path"
fi

if command -v shasum >/dev/null 2>&1; then
  actual="$(shasum -a 256 "$zip_path" | awk '{print $1}')"
else
  actual="$(sha256sum "$zip_path" | awk '{print $1}')"
fi
if [[ "$actual" != "$XCODEGEN_SHA256" ]]; then
  echo "XcodeGen checksum mismatch: expected $XCODEGEN_SHA256, got $actual" >&2
  rm -f "$zip_path"
  exit 1
fi

rm -rf "$TOOLS_DIR/xcodegen"
unzip -q -o "$zip_path" -d "$TOOLS_DIR"
chmod +x "$TOOLS_DIR/xcodegen/bin/xcodegen"
echo "XcodeGen ${XCODEGEN_VERSION} installed at $TOOLS_DIR/xcodegen/bin/xcodegen"
