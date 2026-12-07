#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-release}"
APP_NAME="Octofari"
BUNDLE_ID="com.octofari.app"
VERSION="${OCTOFARI_VERSION:-1.0.0}"
OUT_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${OUT_DIR}/${APP_NAME}.app"

# Auto-detect best available code signing identity unless explicitly provided.
# Priority: SIGNING_IDENTITY env -> Developer ID Application -> Apple Development -> ad-hoc ("-").
resolve_signing_identity() {
    if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
        echo "${SIGNING_IDENTITY}"
        return
    fi

    local identities
    identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"

    local dev_id
    dev_id="$(echo "${identities}" | grep -m1 'Developer ID Application:' | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    if [[ -n "${dev_id}" ]]; then
        echo "${dev_id}"
        return
    fi

    local apple_dev
    apple_dev="$(echo "${identities}" | grep -m1 'Apple Development:' | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    if [[ -n "${apple_dev}" ]]; then
        echo "${apple_dev}"
        return
    fi

    echo "-"
}

IDENTITY="$(resolve_signing_identity)"

echo "==> Building ${APP_NAME} (${CONFIG})..."
cd "${ROOT_DIR}"
swift build -c "${CONFIG}"

BIN_DIR="$(swift build -c "${CONFIG}" --show-bin-path)"
BINARY="${BIN_DIR}/${APP_NAME}"

if [[ ! -f "${BINARY}" ]]; then
    echo "Error: built binary not found at ${BINARY}" >&2
    exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BINARY}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

echo "==> Generating AppIcon.icns..."
"${BINARY}" --export-icns "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"

cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <false/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Octofari needs permission to focus and open Safari profile windows.</string>
</dict>
</plist>
EOF

ENTITLEMENTS="${ROOT_DIR}/Resources/Octofari.entitlements"

if [[ "${IDENTITY}" == "-" ]]; then
    echo "==> Ad-hoc code signing (non-sandboxed)..."
    codesign --force --deep --entitlements "${ENTITLEMENTS}" --sign - "${APP_BUNDLE}"
else
    echo "==> Code signing with '${IDENTITY}' (hardened runtime, non-sandboxed)..."
    codesign --force --deep --options runtime --timestamp --entitlements "${ENTITLEMENTS}" --sign "${IDENTITY}" "${APP_BUNDLE}"
fi

codesign --verify --deep --strict "${APP_BUNDLE}"
echo "==> Done: ${APP_BUNDLE}"
