#!/bin/bash
# Makes a self-signed code-signing certificate for local builds, once, in a keychain of its own.
# Signing every build with the same certificate keeps Plain the "same app" to macOS, so Keychain
# items (the Tide token) and privacy permissions survive rebuilds instead of asking again.
set -euo pipefail

NAME="Plain Local Signing"
KEYCHAIN="$HOME/Library/Keychains/plain-signing.keychain-db"
# Protects only this local signing key, so builds can unlock it without asking.
PASS="plain-local-signing"

if [ -f "$KEYCHAIN" ] && security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    security unlock-keychain -p "$PASS" "$KEYCHAIN"
    exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$NAME" \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" \
    -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" \
    -addext "basicConstraints=critical,CA:false" 2>/dev/null
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout pass:"$PASS" 2>/dev/null \
    || openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout pass:"$PASS"

[ -f "$KEYCHAIN" ] || security create-keychain -p "$PASS" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN"          # no auto-lock
security unlock-keychain -p "$PASS" "$KEYCHAIN"
security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$PASS" "$KEYCHAIN" >/dev/null
# Keep it in the search list so codesign finds it.
LIST=$(security list-keychains -d user | tr -d '"' | xargs)
case " $LIST " in *" $KEYCHAIN "*) ;; *) security list-keychains -d user -s $LIST "$KEYCHAIN" ;; esac
echo "Made the \"$NAME\" certificate."
