#!/bin/zsh
# Creates a private code-signing certificate ("JustDive Local Signing") in your
# login keychain. build-app.sh signs with it, so macOS keeps JustDive's
# permissions and Keychain access across rebuilds. Run once. It never leaves
# your Mac; delete it any time in Keychain Access.
set -euo pipefail
NAME="${JUSTDIVE_SIGN_IDENTITY:-JustDive Local Signing}"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then
  echo "'$NAME' already exists."; exit 0
fi
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -days 3650 -config "$TMP/cert.cnf" 2>/dev/null
PASS="$(openssl rand -hex 16)"
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" -out "$TMP/id.p12" -passout "pass:$PASS"
security import "$TMP/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" -T /usr/bin/codesign >/dev/null
echo "Created '$NAME'. Keychain Access lists it as not trusted; that's expected and fine."
