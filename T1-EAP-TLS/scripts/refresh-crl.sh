#!/usr/bin/env bash
# Descarga la CRL de step-ca y la instala en FreeRADIUS.
# Todo se hace dentro del contenedor: funciona igual en Mac y en Linux, sin sudo.
set -euo pipefail
cd "$(dirname "$0")/.."

docker exec freeradius sh -c '
  set -e
  DIR=/etc/freeradius/3.0/certs/crl
  mkdir -p "$DIR"
  rm -f "$DIR"/*
  curl -fsS http://ca:9001/1.0/crl -o /tmp/crl.der
  openssl crl -inform DER -in /tmp/crl.der -out "$DIR/ca.crl.pem"
  openssl rehash "$DIR"
  echo "Firma de la CRL:"
  openssl crl -in "$DIR/ca.crl.pem" -CAfile /etc/freeradius/3.0/certs/ca-bundle.crt -noout
  echo "Certificados revocados en la CRL:"
  openssl crl -in "$DIR/ca.crl.pem" -noout -text | grep -c "Serial Number" || true
'
docker compose restart freeradius
echo "CRL instalada y FreeRADIUS reiniciado."
