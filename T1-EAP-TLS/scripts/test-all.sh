#!/bin/bash
set -uo pipefail

PROJECT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT"

RADIUS_IP="127.0.0.1"
RADIUS_PORT="1812"
RADIUS_SECRET="T1_RADIUS_SECRET"
mkdir -p captures

run_test() {
    local name="$1"
    local conf="$2"
    local expected="$3"
    local log="captures/${name}.log"

    echo "=== ${name} (esperado: ${expected}) ==="
    if timeout 40 eapol_test -c "$conf" -a "$RADIUS_IP" -p "$RADIUS_PORT" -s "$RADIUS_SECRET" >"$log" 2>&1; then
        echo "RESULTADO: SUCCESS"
    else
        echo "RESULTADO: FAILURE"
    fi
    tail -n 1 "$log"
    echo
}

run_test "valid" "clients/valid/eap-tls.conf" "SUCCESS"
run_test "revoked" "clients/revoked/eap-tls.conf" "FAILURE"
run_test "expired" "clients/expired/eap-tls.conf" "FAILURE"
run_test "nocert" "clients/nocert/eap-tls.conf" "FAILURE"
