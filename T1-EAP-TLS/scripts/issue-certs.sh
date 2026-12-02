#!/usr/bin/env bash
# Emite los certificados del laboratorio con step-ca y los coloca donde
# los usan FreeRADIUS y el cliente de prueba (eapol_test).
# Uso: ./scripts/issue-certs.sh   (con los contenedores levantados)
set -euo pipefail

# Ir siempre a T1-EAP-TLS/, se ejecute desde donde se ejecute
cd "$(dirname "$0")/.."

CA_URL="https://localhost:9000"
STEP="/home/step"

# 1. Comprobaciones previas
if ! curl -sf --cacert pki/certs/root_ca.crt "$CA_URL/health" > /dev/null; then
  echo "ERROR: step-ca no responde. ¿Hiciste 'docker compose up -d'?"
  exit 1
fi
if [ ! -f pki/secrets/provisioner_password ]; then
  echo "ERROR: falta pki/secrets/provisioner_password (ver README)."
  exit 1
fi

# 2. Emitir un certificado dentro del contenedor de step-ca
emitir() {
  local nombre="$1" fichero="$2"
  echo "-> Emitiendo certificado para $nombre"
  docker exec step-ca step ca certificate "$nombre" \
    "$STEP/issued/$fichero.crt" "$STEP/issued/$fichero.key" \
    --ca-url "$CA_URL" \
    --root "$STEP/certs/root_ca.crt" \
    --provisioner admin \
    --provisioner-password-file "$STEP/secrets/provisioner_password" \
    --force
}

mkdir -p pki/issued
emitir "radius.empresa.lab"   radius
emitir "santiago@empresa.lab" santiago

# 3. Servidor: certificado, clave y cadena de CAs de confianza
cp pki/issued/radius.crt pki/issued/radius.key freeradius/certs/
cat pki/certs/intermediate_ca.crt pki/certs/root_ca.crt > freeradius/certs/ca-chain.crt

# 4. Cliente: raíz de confianza + su certificado y clave
mkdir -p clients/valid
cp pki/certs/root_ca.crt clients/
cp pki/issued/santiago.crt pki/issued/santiago.key clients/valid/

# 5. Reiniciar FreeRADIUS para que cargue el certificado nuevo
docker compose restart freeradius

echo "Listo. Prueba con:"
echo "  docker exec freeradius eapol_test -c /clients/eap-tls-valid.conf -a 127.0.0.1 -s testing123 | tail -1"
