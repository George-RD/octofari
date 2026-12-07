#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Octofari"
VERSION="${OCTOFARI_VERSION:-1.0.0}"
OUT_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${OUT_DIR}/${APP_NAME}.app"
DMG_PATH="${OUT_DIR}/${APP_NAME}-${VERSION}.dmg"
STAGING_DIR="$(mktemp -d)"

cleanup() {
    rm -rf "${STAGING_DIR}"
}
trap cleanup EXIT

# 1. Build and sign Octofari.app
"${ROOT_DIR}/scripts/build-app.sh" release

# 2. Stage DMG contents (Octofari.app + Applications symlink)
echo "==> Staging DMG contents..."
cp -R "${APP_BUNDLE}" "${STAGING_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGING_DIR}/Applications"

# 3. Create compressed read-only DMG
echo "==> Creating ${DMG_PATH}..."
rm -f "${DMG_PATH}"
hdiutil create \
    -volname "${APP_NAME}" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}"

# 4. Sign the DMG if a non-ad-hoc signing identity is available
SIGN_ID="${SIGNING_IDENTITY:-}"
if [[ -z "${SIGN_ID}" ]]; then
    IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    SIGN_ID="$(echo "${IDENTITIES}" | grep -m1 'Developer ID Application:' | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    if [[ -z "${SIGN_ID}" ]]; then
        SIGN_ID="$(echo "${IDENTITIES}" | grep -m1 'Apple Development:' | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    fi
fi

if [[ -n "${SIGN_ID}" && "${SIGN_ID}" != "-" ]]; then
    echo "==> Signing DMG with '${SIGN_ID}'..."
    codesign --force --timestamp --sign "${SIGN_ID}" "${DMG_PATH}"
fi

# 5. Optional notarization + stapling when NOTARY_PROFILE is configured
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    echo "==> Submitting ${DMG_PATH} for Apple notarization (profile: ${NOTARY_PROFILE})..."
    xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${NOTARY_PROFILE}" --wait
    xcrun stapler staple "${DMG_PATH}"
fi

echo "==> DMG ready: ${DMG_PATH}"
ls -lh "${DMG_PATH}"
