#!/usr/bin/env bash
# Ajusta la CA recién creada: CRL, plantilla y duración mínima de 1 minuto.
# Se ejecuta una vez después del primer 'docker compose up -d'. Repetirlo no rompe nada.
set -euo pipefail
cd "$(dirname "$0")/.."

CA_JSON="pki/config/ca.json"
if [ ! -f "$CA_JSON" ]; then
  echo "ERROR: no existe $CA_JSON. ¿Hiciste 'docker compose up -d'?"
  exit 1
fi

# Guardar la contraseña del provisioner 'admin' si aún no está guardada.
# step-ca solo la muestra UNA vez, en los logs del primer arranque.
PASS_FILE="pki/secrets/provisioner_password"
if [ ! -s "$PASS_FILE" ]; then
  PASS=$(docker compose logs --no-log-prefix step-ca 2>/dev/null \
    | grep -o 'administrative password is: [A-Za-z0-9]*' \
    | tail -1 | awk '{print $NF}' || true)
  if [ -z "$PASS" ]; then
    echo "ERROR: la contraseña ya no está en los logs (¿se recreó el contenedor?)."
    echo "Empieza de cero: ver 'Empezar de cero' en el README."
    exit 1
  fi
  printf '%s' "$PASS" > "$PASS_FILE"
  chmod 600 "$PASS_FILE"
  echo "Contraseña del provisioner guardada en $PASS_FILE"
fi

python3 - "$CA_JSON" <<'EOF'
import json, sys
ruta = sys.argv[1]
with open(ruta) as f:
    ca = json.load(f)

# Servidor HTTP (sin TLS) solo para publicar la CRL
ca["insecureAddress"] = ":9001"
ca["crl"] = {
    "enabled": True,
    "generateOnRevoke": True,
    "idpURL": "http://ca:9001/1.0/crl",
}

for p in ca["authority"]["provisioners"]:
    if p["name"] == "admin":
        p.setdefault("options", {}).setdefault("x509", {})["templateFile"] = "/home/step/templates/lab.tpl"
        p.setdefault("claims", {}).update({
            "minTLSCertDuration": "1m",
            "defaultTLSCertDuration": "24h",
            "maxTLSCertDuration": "24h",
        })

with open(ruta, "w") as f:
    json.dump(ca, f, indent=2)
print("ca.json actualizado")
EOF

docker compose restart step-ca
sleep 3
echo "CRL publicada (debe ser 200):"
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:9001/1.0/crl
