#!/bin/bash

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

echo "=========================================="
echo " Renovando certificado de equipo-admin"
echo "=========================================="


sudo docker compose exec -T step-ca step ca certificate equipo-admin \
  /clients/admin/client.crt \
  /clients/admin/client.key \
  --provisioner admin \
  --provisioner-password-file /home/step/secrets/password \
  --ca-url https://ca:9000 \
  --root /home/step/certs/root_ca.crt \
  --force

echo
echo "Certificado renovado:"
openssl x509 \
  -in clients/admin/client.crt \
  -noout \
  -subject \
  -issuer \
  -dates

echo
echo "Actualizando CRL..."
sudo ./scripts/refresh-crl.sh

echo
echo "=========================================="
echo " equipo-admin renovado correctamente"
echo "=========================================="
