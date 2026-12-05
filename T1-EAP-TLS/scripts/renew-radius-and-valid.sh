#!/bin/bash

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

echo "=========================================="
echo " Renovacion automatica de certificados"
echo "=========================================="

echo
echo "[1/6] Renovando certificado del servidor RADIUS..."

sudo docker compose exec -T step-ca step ca certificate radius.lab \
  /home/step/radius.crt \
  /home/step/radius.key \
  --san radius \
  --san radius.lab \
  --san localhost \
  --san 172.30.0.20 \
  --provisioner admin \
  --provisioner-password-file /home/step/secrets/password \
  --ca-url https://ca:9000 \
  --root /home/step/certs/root_ca.crt \
  --force

echo
echo "[2/6] Copiando certificado y clave del servidor a FreeRADIUS..."

sudo cp pki/radius.crt freeradius/certs/radius.crt
sudo cp pki/radius.key freeradius/certs/radius.key

echo
echo "[3/6] Regenerando radius-chain.crt..."

sudo sh -c 'cat pki/radius.crt pki/certs/intermediate_ca.crt > freeradius/certs/radius-chain.crt'

echo
echo "[4/6] Renovando certificado del cliente equipo-01..."

sudo docker compose exec -T step-ca step ca certificate equipo-01 \
  /clients/valid/client.crt \
  /clients/valid/client.key \
  --provisioner admin \
  --provisioner-password-file /home/step/secrets/password \
  --ca-url https://ca:9000 \
  --root /home/step/certs/root_ca.crt \
  --force

echo
echo "[5/6] Actualizando CRL..."

sudo ./scripts/refresh-crl.sh

echo
echo "[6/6] Reiniciando FreeRADIUS..."

sudo docker compose restart freeradius

echo
echo "=========================================="
echo " Certificados renovados correctamente"
echo "=========================================="

echo
echo "Certificado RADIUS:"
openssl x509 \
  -in freeradius/certs/radius-chain.crt \
  -noout \
  -subject \
  -issuer \
  -dates

echo
echo "Certificado equipo-01:"
openssl x509 \
  -in clients/valid/client.crt \
  -noout \
  -subject \
  -issuer \
  -dates

echo
echo "Estado de los contenedores:"
sudo docker compose ps
