#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/dist/Ducky Reader.app"
SIGNING_DIR="$ROOT/.local-signing"
KEYCHAIN="$SIGNING_DIR/ducky-reader.keychain-db"
CERTIFICATE="$SIGNING_DIR/certificate.pem"
PRIVATE_KEY="$SIGNING_DIR/private-key.pem"
IDENTITY_FILE="$SIGNING_DIR/identity.p12"
PASSWORD_FILE="$SIGNING_DIR/password"
IDENTITY_NAME="Ducky Reader Local Signing"
if [[ $# -gt 1 || ( $# -eq 1 && "$1" != "--binary" ) ]]; then
  echo "Usage: bash scripts/sign-app.sh [--binary]" >&2
  exit 1
fi

# Keep the identity outside build/: rebuilding or clearing build files must not
# silently replace the certificate that macOS uses to recognize this app.
umask 077
mkdir -p "$SIGNING_DIR"
chmod 700 "$SIGNING_DIR"
if [[ ! -f "$PASSWORD_FILE" ]]; then
  if [[ -e "$CERTIFICATE" || -e "$PRIVATE_KEY" || -e "$IDENTITY_FILE" || -e "$KEYCHAIN" ]]; then
    echo "The saved signing password is missing. Restore .local-signing; do not replace the identity." >&2
    exit 1
  fi
  /usr/bin/openssl rand -hex 32 > "$PASSWORD_FILE"
fi
SIGNING_PASSWORD="$(cat "$PASSWORD_FILE")"
if [[ ! -f "$CERTIFICATE" ]]; then
  if [[ -e "$PRIVATE_KEY" || -e "$IDENTITY_FILE" || -e "$KEYCHAIN" ]]; then
    echo "The saved signing certificate is missing. Restore .local-signing; do not replace the identity." >&2
    exit 1
  fi
  cat > "$SIGNING_DIR/openssl.cnf" <<'CONFIG'
[req]
prompt = no
distinguished_name = subject
x509_extensions = extensions
[subject]
CN = Ducky Reader Local Signing
[extensions]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONFIG
  /usr/bin/openssl req -new -x509 -newkey rsa:3072 -sha256 -days 3650 \
    -config "$SIGNING_DIR/openssl.cnf" -passout "file:$PASSWORD_FILE" \
    -keyout "$PRIVATE_KEY" -out "$CERTIFICATE"
fi
if [[ ! -s "$IDENTITY_FILE" ]]; then
  DUCKY_SIGNING_PASSWORD="$SIGNING_PASSWORD" /usr/bin/openssl pkcs12 -export -name "$IDENTITY_NAME" \
    -inkey "$PRIVATE_KEY" -in "$CERTIFICATE" -out "$IDENTITY_FILE" \
    -passin env:DUCKY_SIGNING_PASSWORD -passout env:DUCKY_SIGNING_PASSWORD
fi

if [[ ! -f "$KEYCHAIN" ]]; then
  /usr/bin/security create-keychain -p "$SIGNING_PASSWORD" "$KEYCHAIN"
  /usr/bin/security set-keychain-settings -lut 300 "$KEYCHAIN"
fi
# codesign requires the keychain on this list even with --keychain specified.
KEYCHAIN_SEARCH_LIST=()
KEYCHAIN_LISTED=false
while IFS= read -r KEYCHAIN_ENTRY; do
  KEYCHAIN_ENTRY="${KEYCHAIN_ENTRY#*\"}"
  KEYCHAIN_ENTRY="${KEYCHAIN_ENTRY%\"*}"
  [[ -n "$KEYCHAIN_ENTRY" ]] || continue
  KEYCHAIN_SEARCH_LIST+=("$KEYCHAIN_ENTRY")
  if [[ "$KEYCHAIN_ENTRY" == "$KEYCHAIN" ]]; then KEYCHAIN_LISTED=true; fi
done < <(/usr/bin/security list-keychains -d user)
if [[ "$KEYCHAIN_LISTED" == false ]]; then
  /usr/bin/security list-keychains -d user -s "${KEYCHAIN_SEARCH_LIST[@]}" "$KEYCHAIN"
fi
/usr/bin/security unlock-keychain -p "$SIGNING_PASSWORD" "$KEYCHAIN"
trap '/usr/bin/security lock-keychain "$KEYCHAIN" >/dev/null 2>&1 || true' EXIT
if ! /usr/bin/security find-certificate -c "$IDENTITY_NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  /usr/bin/security import "$IDENTITY_FILE" -k "$KEYCHAIN" \
    -P "$SIGNING_PASSWORD" -T /usr/bin/codesign
  /usr/bin/security set-key-partition-list -S apple-tool:,apple: -s \
    -k "$SIGNING_PASSWORD" "$KEYCHAIN" >/dev/null
fi
if [[ ! -f "$SIGNING_DIR/code-signing-trust" ]]; then
  # Trust this local certificate for code signing only, never for TLS or mail.
  /usr/bin/security add-trusted-cert -r trustRoot -p codeSign \
    -k "$KEYCHAIN" "$CERTIFICATE"
  touch "$SIGNING_DIR/code-signing-trust"
fi

CERTIFICATE_HASH="$(/usr/bin/openssl x509 -in "$CERTIFICATE" -noout -fingerprint -sha1)"
CERTIFICATE_HASH="${CERTIFICATE_HASH#*=}"
CERTIFICATE_HASH="${CERTIFICATE_HASH//:/}"
if [[ "${1:-}" == "--binary" ]]; then
  /usr/bin/codesign --force --timestamp=none --keychain "$KEYCHAIN" \
    --identifier local.ducky.reader --sign "$CERTIFICATE_HASH" "$ROOT/build/DuckyReader"
  exit 0
fi
/usr/bin/codesign --force --timestamp=none --keychain "$KEYCHAIN" \
  --sign "$CERTIFICATE_HASH" "$APP/Contents/Frameworks/libctranslate2.4.dylib"
/usr/bin/codesign --force --timestamp=none --keychain "$KEYCHAIN" \
  --identifier local.ducky.reader --sign "$CERTIFICATE_HASH" "$APP"
echo "Signed: $APP"
