#!/bin/bash
# Tests, builds a universal Boxtop.app and packages it for sharing.
#   VERSION=1.0.0 scripts/package-release.sh   ->   dist/Boxtop-1.0.0.zip and .sha256
#
# Without a certificate the app is ad-hoc signed, like the GitHub releases: other Macs ask once
# before opening it. With a Developer ID certificate and a notarytool keychain profile, it is
# signed with the hardened runtime, notarized by Apple and stapled, and opens anywhere:
#   VERSION=1.0.0 SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#     NOTARY_PROFILE=boxtop-notary scripts/package-release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=${VERSION:?set VERSION, e.g. VERSION=1.0.0 scripts/package-release.sh}
SIGN_IDENTITY=${SIGN_IDENTITY:-}
NOTARY_PROFILE=${NOTARY_PROFILE:-}
if [ -n "$NOTARY_PROFILE" ] && [ -z "$SIGN_IDENTITY" ]; then
    echo "error: notarizing needs SIGN_IDENTITY, a Developer ID Application certificate" >&2
    exit 1
fi

echo "==> Testing"
swift test

VERSION="$VERSION" scripts/build-app.sh

echo "==> Checking for build-machine paths"
if LC_ALL=C grep -r -a -F -l -e "$HOME/" -e "/Users/$(id -un)/" build/Boxtop.app; then
    echo "error: the files above contain this machine's home path" >&2
    exit 1
fi

# Sign, notarize and zip a clean copy outside the project. In a folder synced by iCloud Drive
# (such as ~/Documents) the file provider keeps adding Finder info to the bundle, which codesign
# rejects; elsewhere this changes nothing.
TMP=${TMPDIR:-/tmp}
STAGE=$(mktemp -d "${TMP%/}/boxtop-release.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Boxtop.app"
ditto build/Boxtop.app "$APP"
xattr -cr "$APP"

if [ -n "$SIGN_IDENTITY" ]; then
    echo "==> Signing with $SIGN_IDENTITY (hardened runtime)"
    codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
    echo "==> Signing (ad-hoc)"
    codesign --force --deep --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"

if [ -n "$NOTARY_PROFILE" ]; then
    echo "==> Notarizing (usually a few minutes)"
    ditto -c -k --keepParent "$APP" "$STAGE/Boxtop-notarize.zip"
    RESULT=$(xcrun notarytool submit "$STAGE/Boxtop-notarize.zip" --keychain-profile "$NOTARY_PROFILE" \
        --wait --output-format json)
    STATUS=$(plutil -extract status raw -o - - <<<"$RESULT")
    if [ "$STATUS" != "Accepted" ]; then
        ID=$(plutil -extract id raw -o - - <<<"$RESULT")
        echo "error: notarization finished as $STATUS. Apple's log:" >&2
        xcrun notarytool log "$ID" --keychain-profile "$NOTARY_PROFILE" >&2 || true
        exit 1
    fi
    echo "==> Stapling"
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
    spctl --assess --type execute --verbose "$APP"
fi

echo "==> Packaging"
mkdir -p dist
ZIP="dist/Boxtop-$VERSION.zip"
rm -f "$ZIP" "$ZIP.sha256"
# No extended attributes or __MACOSX entries in the archive, and timestamps in UTC: zip entries
# also store local time, which next to the UTC copy would give away the packer's time zone.
TZ=UTC ditto -c -k --norsrc --keepParent "$APP" "$ZIP"
(cd dist && shasum -a 256 "Boxtop-$VERSION.zip" > "Boxtop-$VERSION.zip.sha256")
cat "$ZIP.sha256"
echo "$ZIP"
