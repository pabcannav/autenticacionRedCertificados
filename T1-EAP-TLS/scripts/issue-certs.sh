#!/usr/bin/env bash
# Emite TODOS los certificados del laboratorio con step-ca y los coloca donde
# los usan FreeRADIUS y los clientes de prueba. Se puede repetir siempre que se
# quiera (los certificados duran 24 h).
# Uso: ./scripts/issue-certs.sh   (con los contenedores levantados y setup-ca.sh hecho)
set -euo pipefail
cd "$(dirname "$0")/.."

CA_URL="https://localhost:9000"
STEP="/home/step"
OUT="$STEP/issued"

# 1. Comprobaciones previas
if ! curl -sf --cacert pki/certs/root_ca.crt "$CA_URL/health" > /dev/null; then
  echo "ERROR: step-ca no responde. ¿Hiciste 'docker compose up -d'?"
  exit 1
fi
if [ ! -f pki/secrets/provisioner_password ]; then
  echo "ERROR: falta pki/secrets/provisioner_password. Ejecuta ./scripts/setup-ca.sh"
  exit 1
fi

# 2. Emitir un certificado dentro del contenedor de step-ca
#    Uso: emitir <nombre> <fichero> [opciones extra de step]
emitir() {
  local nombre="$1" fichero="$2"
  shift 2
  echo "-> Emitiendo $nombre"
  docker exec step-ca step ca certificate "$nombre" \
    "$OUT/$fichero.crt" "$OUT/$fichero.key" \
    --ca-url "$CA_URL" \
    --root "$STEP/certs/root_ca.crt" \
    --provisioner admin \
    --provisioner-password-file "$STEP/secrets/provisioner_password" \
    --force "$@"
}

mkdir -p pki/issued
emitir radius.lab      radius  --san radius.lab --san radius --san 172.30.0.20
emitir equipo-01       valid
emitir equipo-admin    admin
emitir usuario-no-ldap noldap
emitir equipo-revocado revoked
emitir equipo-caducado expired --not-after 1m

# 3. Revocar el certificado de equipo-revocado
echo "-> Revocando equipo-revocado"
docker exec step-ca step ca revoke \
  --cert "$OUT/revoked.crt" --key "$OUT/revoked.key" \
  --reason "prueba de revocacion" \
  --ca-url "$CA_URL" --root "$STEP/certs/root_ca.crt"

# 4. Servidor: clave, certificado con la intermedia, y CAs de confianza
mkdir -p freeradius/certs/crl
cp pki/issued/radius.key freeradius/certs/radius.key
cp pki/issued/radius.crt freeradius/certs/radius-chain.crt
cat pki/certs/intermediate_ca.crt pki/certs/root_ca.crt > freeradius/certs/ca-bundle.crt
# N-1: FreeRADIUS corre como usuario freerad dentro del contenedor; los
# ficheros copiados deben ser legibles por ese usuario.
chmod 644 freeradius/certs/radius-chain.crt freeradius/certs/ca-bundle.crt freeradius/certs/radius.key

# 5. Clientes: raíz de confianza + certificado y clave de cada uno
cp pki/certs/root_ca.crt clients/root_ca.crt
for c in valid admin revoked expired noldap; do
  mkdir -p "clients/$c"
  cp "pki/issued/$c.crt" "clients/$c/client.crt"
  cp "pki/issued/$c.key" "clients/$c/client.key"
done

# 6. Arrancar FreeRADIUS con los certificados nuevos e instalar la CRL
docker compose restart freeradius
sleep 3
./scripts/refresh-crl.sh

echo
echo "Listo. Ojo: el certificado de equipo-caducado caduca en 1 minuto."
