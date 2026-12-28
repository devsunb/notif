#!/usr/bin/env bash
# build-bundle.sh
# Builds Tno.app from the SPM-compiled binary.
# Usage: ./scripts/build-bundle.sh [--configuration release|debug]
#
# Output: Tno.app in the project root (or $OUTPUT_DIR if set)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
CONFIGURATION="${CONFIGURATION:-release}"
OUTPUT_DIR="${OUTPUT_DIR:-$PROJECT_ROOT}"

# ─── Build ──────────────────────────────────────────────────────────────────

echo "▶ Building Swift package ($CONFIGURATION)..."
cd "$PROJECT_ROOT"
swift build -c "$CONFIGURATION"

BINARY_PATH="$PROJECT_ROOT/.build/$CONFIGURATION/tno"
if [ ! -f "$BINARY_PATH" ]; then
    echo "✗ Binary not found at $BINARY_PATH"
    exit 1
fi

# ─── Bundle structure ────────────────────────────────────────────────────────

APP_BUNDLE="$OUTPUT_DIR/Tno.app"
MACOS_DIR="$APP_BUNDLE/Contents/MacOS"
RESOURCES_DIR="$APP_BUNDLE/Contents/Resources"

echo "▶ Creating .app bundle at $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR"
mkdir -p "$RESOURCES_DIR"

# Copy binary
cp "$BINARY_PATH" "$MACOS_DIR/tno"
chmod +x "$MACOS_DIR/tno"

# Copy Info.plist
cp "$PROJECT_ROOT/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

# Copy icon (if present)
ICNS="$PROJECT_ROOT/Terminal.icns"
if [ -f "$ICNS" ]; then
    cp "$ICNS" "$RESOURCES_DIR/Terminal.icns"
fi

# ─── Code signing ────────────────────────────────────────────────────────────
# Ad-hoc sign so Gatekeeper accepts the app without a Developer ID.
# For distribution, replace '-' with your Developer ID Application certificate.

SIGN_IDENTITY="${SIGN_IDENTITY:--}"

echo "▶ Signing with identity: $SIGN_IDENTITY"
SIGN_FLAGS=()
if [ "$SIGN_IDENTITY" != "-" ]; then
    SIGN_FLAGS=(--options runtime)
fi
codesign --force \
         ${SIGN_FLAGS[@]+"${SIGN_FLAGS[@]}"} \
         --sign "$SIGN_IDENTITY" \
         "$APP_BUNDLE"

echo "✓ Built: $APP_BUNDLE"
echo ""
echo "Test with:"
echo "  $APP_BUNDLE/Contents/MacOS/tno --message 'Hello' --title 'Test'"
