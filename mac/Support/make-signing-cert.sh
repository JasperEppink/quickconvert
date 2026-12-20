#!/bin/bash
# Creates "QuickConvert Local Signing": a self-signed certificate, only for signing
# code, in your login keychain. build.sh signs with it, so macOS recognises each new
# build as the same app and keeps permissions (access to folders) after updates.
#
# Run once per Mac. The first build afterwards asks for your password: choose
# "Always Allow". This script sends it nowhere; the maintainer's one is also on GitHub, to sign
# releases (see RELEASE.md).
#
#   Support/make-signing-cert.sh                     into your keychain
#   Support/make-signing-cert.sh <file> <password>   into a .p12 file instead (GitHub's rehearsal
#                                                    of a release makes a throwaway one)
set -euo pipefail

NAME="QuickConvert Local Signing"
P12="${1:-}"
if [ -z "$P12" ] && security find-certificate -c "$NAME" >/dev/null 2>&1; then
    echo "✓ \"$NAME\" already exists"
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
PASS="${2:-$(/usr/bin/openssl rand -hex 16)}"
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
    -out "${P12:-$TMP/cert.p12}" -passout "pass:$PASS" 2>/dev/null
if [ -n "$P12" ]; then exit 0; fi
security import "$TMP/cert.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" -T /usr/bin/codesign
echo "✓ \"$NAME\" is in your keychain"
