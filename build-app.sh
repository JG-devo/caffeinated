#!/usr/bin/env bash
# Build Caffeinated.app, install it to /Applications, and launch that copy.
# Installing to a stable location is what makes "Launch at login" reliable,
# and it guarantees you're always running the latest build.
#
# Usage: ./build-app.sh
set -euo pipefail

APP_NAME="Caffeinated"
BUILD_DIR=".build/release"
APP_BUNDLE="${APP_NAME}.app"
INSTALL_DIR="/Applications"
INSTALLED="${INSTALL_DIR}/${APP_BUNDLE}"

echo "[1/6] Generating app icon (if missing)..."
if [ ! -f "AppIcon.icns" ]; then
    swift Tools/make-icon.swift
fi

echo "[2/6] Compiling release build..."
swift build -c release

echo "[3/6] Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp "${BUILD_DIR}/${APP_NAME}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp Info.plist "${APP_BUNDLE}/Contents/Info.plist"
cp AppIcon.icns "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"

echo "[4/6] Quitting any running instance..."
pkill -f "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" 2>/dev/null || true
# Wait for it to actually exit, otherwise `open` below would just re-activate the
# stale process instead of launching the freshly-installed binary.
for _ in $(seq 25); do
    pgrep -f "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" >/dev/null || break
    sleep 0.2
done
if pgrep -f "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" >/dev/null; then
    echo "  (still running after SIGTERM — sending SIGKILL)"
    pkill -9 -f "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" 2>/dev/null || true
    sleep 0.5
fi

echo "[5/6] Installing to ${INSTALL_DIR}..."
rm -rf "${INSTALLED}"
cp -R "${APP_BUNDLE}" "${INSTALLED}"
if ! codesign --force --sign - "${INSTALLED}" >/dev/null 2>&1; then
    echo "  warning: ad-hoc codesign failed — the app may be blocked by Gatekeeper"
fi
rm -rf "${APP_BUNDLE}" # keep the project dir clean; the installed copy is canonical

echo "[6/6] Launching ${INSTALLED}..."
open "${INSTALLED}"
echo "Done. Running the installed copy from ${INSTALLED}"
