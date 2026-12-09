#!/usr/bin/env bash
# Desmonta el laboratorio levantado por demo.sh.
# Uso:
#   ./scripts/teardown.sh          -> para y elimina contenedores/red/volúmenes
#   ./scripts/teardown.sh --purge  -> además borra la CA/certificados/claves generados
set -euo pipefail
cd "$(dirname "$0")/.."

PURGE=0
for arg in "$@"; do
  case "$arg" in
    --purge) PURGE=1 ;;
    -h|--help)
      echo "Uso: $0 [--purge]"
      echo "  (sin opciones)  para y elimina contenedores, red y volúmenes Docker"
      echo "  --purge         además borra el material generado (pki/, freeradius/certs/, certs de clientes)"
      exit 0
      ;;
    *)
      echo "Opción no reconocida: $arg" >&2
      echo "Uso: $0 [--purge]" >&2
      exit 1
      ;;
  esac
done

echo "==> Parando y eliminando contenedores, red y volúmenes..."
docker compose down -v --remove-orphans

if [ "$PURGE" -eq 1 ]; then
  echo "==> Borrando material generado (solo artefactos reproducibles)..."
  # CA y estado de step-ca (mantiene .gitkeep)
  find pki -mindepth 1 -maxdepth 1 ! -name '.gitkeep' -exec rm -rf {} +
  # Certificados/clave/CRL copiados a FreeRADIUS (mantiene .gitkeep)
  find freeradius/certs -mindepth 1 -maxdepth 1 ! -name '.gitkeep' -exec rm -rf {} +
  # Certificados y claves emitidos para los clientes (mantiene los .conf)
  find clients -type f \( -name '*.crt' -o -name '*.key' -o -name '*.csr' -o -name '*.srl' \) -delete
  # Logs de pruebas locales
  rm -f captures/*.log
  echo "==> Limpieza completa. Para volver a montarlo: ./scripts/demo.sh"
else
  echo "==> Laboratorio desmontado. El material generado (pki/certs) se conserva."
  echo "    Usa --purge para borrarlo y dejar el entorno como recién clonado."
fi
