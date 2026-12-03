#!/bin/bash
set -euo pipefail

PROJECT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT"

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

curl -fsS http://localhost:9001/1.0/crl -o "$TMP"

mkdir -p freeradius/certs/crl
openssl crl -inform DER -in "$TMP" -out freeradius/certs/crl/ca.crl.pem
chmod 644 freeradius/certs/crl/ca.crl.pem
openssl rehash freeradius/certs/crl

docker compose restart freeradius >/dev/null
sleep 3

echo "CRL actualizada y FreeRADIUS reiniciado."
openssl crl -in freeradius/certs/crl/ca.crl.pem -noout -issuer -lastupdate -nextupdate
