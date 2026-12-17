#!/bin/bash
# Only for GitHub's machines (.github/workflows/release.yml): puts the signing certificate in
# a keychain of its own, where sign-and-pack.sh finds it. Deleting that keychain removes it.
#
# CERTIFICATE: the .p12 in base64. CERTIFICATE_PASSWORD: its password.
set -euo pipefail

if [ -z "${GITHUB_ACTIONS:-}" ]; then
    echo "✗ Not on your own Mac: this changes where macOS looks for keychains" >&2
    exit 1
fi
if [ -z "${CERTIFICATE:-}" ] || [ -z "${CERTIFICATE_PASSWORD:-}" ]; then
    echo "::error::The environment 'release' has no signing certificate (see RELEASE.md)"
    exit 1
fi
KEYCHAIN="$RUNNER_TEMP/signing.keychain-db"
P12="$RUNNER_TEMP/certificate.p12"
trap 'rm -f "$P12"' EXIT
PASSWORD="$(uuidgen)"
security create-keychain -p "$PASSWORD" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN"
security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
printf '%s' "$CERTIFICATE" | base64 --decode > "$P12"
security import "$P12" -k "$KEYCHAIN" -P "$CERTIFICATE_PASSWORD" -T /usr/bin/codesign
# Without this, codesign waits for someone to click "Allow".
security set-key-partition-list -S apple-tool:,apple: -s -k "$PASSWORD" "$KEYCHAIN" > /dev/null
security list-keychains -d user -s "$KEYCHAIN"
