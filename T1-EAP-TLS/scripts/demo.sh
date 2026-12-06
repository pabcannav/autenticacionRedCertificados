#!/bin/bash

set -u

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

RADIUS_SECRET="T1_RADIUS_SECRET"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

PASS=0
FAIL=0

title() {
    echo
    echo "============================================================"
    echo "$1"
    echo "============================================================"
}

ok() {
    echo "[OK] $1"
    PASS=$((PASS + 1))
}

fail() {
    echo "[ERROR] $1"
    FAIL=$((FAIL + 1))
}

wait_container() {
    local name="$1"
    local tries=30

    while [ "$tries" -gt 0 ]; do
        status="$(docker inspect -f '{{.State.Status}}' "$name" 2>/dev/null || true)"

        if [ "$status" = "running" ]; then
            return 0
        fi

        sleep 2
        tries=$((tries - 1))
    done

    return 1
}

run_eap_test() {
    local name="$1"
    local config="$2"
    local expected="$3"
    local vlan_hex="${4:-}"
    local outfile="$TMP_DIR/${name}.log"

    echo
    echo "Prueba: $name"
    echo "Configuracion: $config"

    set +e

    eapol_test \
        -c "$config" \
        -a 127.0.0.1 \
        -p 1812 \
        -s "$RADIUS_SECRET" >"$outfile" 2>&1

    set -e

    tail -n 35 "$outfile"

    if [ "$expected" = "ACCEPT" ]; then

        if grep -q "SUCCESS" "$outfile" &&
           grep -q "code=2 (Access-Accept)" "$outfile"; then

            if [ -n "$vlan_hex" ]; then

                if grep -A2 \
                    "Attribute 81 (Tunnel-Private-Group-Id)" \
                    "$outfile" | grep -q "Value: $vlan_hex"; then

                    ok "$name: Access-Accept y VLAN esperada"

                else
                    fail "$name: autentica, pero no aparece la VLAN esperada"
                fi

            else
                ok "$name: Access-Accept"
            fi

        else
            fail "$name: se esperaba Access-Accept"
        fi

    else

        if grep -q "SUCCESS" "$outfile"; then
            fail "$name: se esperaba rechazo/fallo y se obtuvo SUCCESS"
        else
            ok "$name: rechazo/fallo esperado"
        fi

    fi

    return 0
}

run_mab_test() {
    local name="$1"
    local mac="$2"
    local expected="$3"
    local expected_vlan="${4:-}"
    local outfile="$TMP_DIR/${name}.log"

    echo
    echo "Prueba: $name"
    echo "MAC: $mac"

    set +e

    echo "User-Name = \"$mac\", User-Password = \"$mac\", Calling-Station-Id = \"$mac\"" | \
        radclient -x 127.0.0.1:1812 auth "$RADIUS_SECRET" \
        >"$outfile" 2>&1

    set -e

    cat "$outfile"

    if [ "$expected" = "ACCEPT" ]; then

        if grep -q "Received Access-Accept" "$outfile" &&
           grep -q "Tunnel-Private-Group-Id:0 = \"$expected_vlan\"" "$outfile"; then

            ok "$name: Access-Accept y VLAN $expected_vlan"

        else
            fail "$name: se esperaba Access-Accept con VLAN $expected_vlan"
        fi

    else

        if grep -q "Received Access-Reject" "$outfile"; then
            ok "$name: Access-Reject esperado"
        else
            fail "$name: se esperaba Access-Reject"
        fi

    fi
}

set -e

title "1. COMPROBACION DE DEPENDENCIAS"

missing=0

for cmd in docker openssl curl ldapsearch eapol_test radclient; do

    if command -v "$cmd" >/dev/null 2>&1; then
        echo "[OK] $cmd"
    else
        echo "[FALTA] $cmd"
        missing=1
    fi

done

if [ "$missing" -ne 0 ]; then
    echo
    echo "Faltan dependencias. Instalar antes de continuar."
    exit 1
fi

if ! docker compose version >/dev/null 2>&1; then
    echo "[FALTA] docker compose"
    exit 1
fi

echo "[OK] docker compose"

title "2. ADAPTACION DE RUTAS AL EQUIPO ACTUAL"

echo "Directorio detectado:"
echo "$PROJECT_DIR"

for client in valid revoked expired admin; do

    conf="clients/$client/eap-tls.conf"

    if [ -f "$conf" ]; then

        sed -i -E \
            -e "s#^[[:space:]]*ca_cert=.*#    ca_cert=\"$PROJECT_DIR/pki/certs/root_ca.crt\"#" \
            -e "s#^[[:space:]]*client_cert=.*#    client_cert=\"$PROJECT_DIR/clients/$client/client.crt\"#" \
            -e "s#^[[:space:]]*private_key=.*#    private_key=\"$PROJECT_DIR/clients/$client/client.key\"#" \
            "$conf"

        echo "[OK] $conf"

    fi

done

if [ -f "clients/nocert/eap-tls.conf" ]; then

    sed -i -E \
        -e "s#^[[:space:]]*ca_cert=.*#    ca_cert=\"$PROJECT_DIR/pki/certs/root_ca.crt\"#" \
        clients/nocert/eap-tls.conf

    echo "[OK] clients/nocert/eap-tls.conf"

fi

if [ -f "clients/ttls/eap-ttls.conf" ]; then

    sed -i -E \
        -e "s#^[[:space:]]*ca_cert=.*#    ca_cert=\"$PROJECT_DIR/pki/certs/root_ca.crt\"#" \
        clients/ttls/eap-ttls.conf

    echo "[OK] clients/ttls/eap-ttls.conf"

else

    fail "No existe clients/ttls/eap-ttls.conf"

fi

title "3. LEVANTANDO LA INFRAESTRUCTURA"

docker compose up -d --build

for container in step-ca ldap freeradius; do

    if wait_container "$container"; then

        echo "[OK] $container esta ejecutandose"

    else

        echo "[ERROR] $container no ha arrancado correctamente"

        docker compose ps

        docker logs --tail 80 "$container" 2>/dev/null || true

        exit 1

    fi

done

docker compose ps

title "4. VALIDACION DE FREERADIUS"

if docker exec freeradius freeradius -XC \
    >"$TMP_DIR/radius-check.log" 2>&1; then

    tail -n 8 "$TMP_DIR/radius-check.log"

    ok "Configuracion de FreeRADIUS valida"

else

    cat "$TMP_DIR/radius-check.log"

    fail "Configuracion de FreeRADIUS no valida"

    exit 1

fi

title "5. COMPROBACION DE EAP-TTLS/PAP"

if grep -q "ttls {" freeradius/config/eap; then
    ok "EAP-TTLS habilitado en FreeRADIUS"
else
    fail "EAP-TTLS no esta configurado en freeradius/config/eap"
fi

if grep -A10 "ttls {" freeradius/config/eap | grep -q "default_eap_type = pap"; then
    ok "PAP configurado como metodo interno de EAP-TTLS"
else
    fail "PAP no aparece configurado como metodo interno de EAP-TTLS"
fi

if grep -q "prueba-ttls" freeradius/config/authorize; then
    ok "Usuario prueba-ttls encontrado en authorize"
else
    fail "No se ha encontrado el usuario prueba-ttls en freeradius/config/authorize"
fi

title "6. COMPROBACION DE LDAP"

ldap_out="$TMP_DIR/ldap.log"

docker exec ldap ldapsearch \
    -x \
    -H ldap://localhost \
    -D "cn=admin,dc=empresa,dc=local" \
    -w admin \
    -b "dc=empresa,dc=local" \
    dn uid cn member \
    >"$ldap_out" 2>&1

cat "$ldap_out"

ldap_ok=1

for value in \
    "uid=equipo-01" \
    "uid=equipo-admin" \
    "cn=empleados" \
    "cn=admins"
do

    if ! grep -q "$value" "$ldap_out"; then
        ldap_ok=0
    fi

done

if [ "$ldap_ok" -eq 1 ]; then

    ok "Usuarios y grupos LDAP encontrados"

else

    fail "No se han encontrado todos los usuarios/grupos esperados en LDAP"

fi

title "7. RENOVACION DE CERTIFICADOS ACTIVOS"

chmod +x scripts/*.sh 2>/dev/null || true

./scripts/renew-radius-and-valid.sh
./scripts/renew-admin-cert.sh

if ! wait_container freeradius; then

    fail "FreeRADIUS no esta disponible despues de renovar certificados"

    exit 1

fi

ok "Certificados de radius.lab, equipo-01 y equipo-admin renovados"

title "8. EAP-TLS - EQUIPO-01 / EMPLEADOS / VLAN 10"

run_eap_test \
    "equipo-01" \
    "clients/valid/eap-tls.conf" \
    "ACCEPT" \
    "3130"

title "9. EAP-TLS - EQUIPO-ADMIN / ADMINS / VLAN 20"

run_eap_test \
    "equipo-admin" \
    "clients/admin/eap-tls.conf" \
    "ACCEPT" \
    "3230"

title "10. EXCELENCIA - EAP-TTLS/PAP"

run_eap_test \
    "eap-ttls-pap" \
    "clients/ttls/eap-ttls.conf" \
    "ACCEPT"

title "11. PRUEBAS NEGATIVAS DE EAP-TLS"

run_eap_test \
    "certificado-revocado" \
    "clients/revoked/eap-tls.conf" \
    "REJECT"

run_eap_test \
    "certificado-caducado" \
    "clients/expired/eap-tls.conf" \
    "REJECT"

run_eap_test \
    "sin-certificado" \
    "clients/nocert/eap-tls.conf" \
    "REJECT"

title "12. MAB - IMPRESORA AUTORIZADA / VLAN 30"

run_mab_test \
    "impresora-autorizada" \
    "AA-BB-CC-DD-EE-FF" \
    "ACCEPT" \
    "30"

title "13. MAB - MAC NO AUTORIZADA"

run_mab_test \
    "mac-desconocida" \
    "11-22-33-44-55-66" \
    "REJECT"

title "14. EXCELENCIA - CAPTURAS WIRESHARK"

if [ -f "capturas/excelencia/eap-ttls-pap.pcapng" ]; then
    ok "Captura EAP-TTLS/PAP encontrada"
else
    fail "Falta capturas/excelencia/eap-ttls-pap.pcapng"
fi

if [ -f "capturas/excelencia/eap-tls.pcapng" ]; then
    ok "Captura EAP-TLS encontrada"
else
    fail "Falta capturas/excelencia/eap-tls.pcapng"
fi

title "RESULTADO FINAL"

echo
echo "Comprobaciones correctas : $PASS"
echo "Comprobaciones con error  : $FAIL"
echo

if [ "$FAIL" -eq 0 ]; then

    echo "============================================================"
    echo " TODAS LAS PRUEBAS HAN FINALIZADO CORRECTAMENTE"
    echo "============================================================"
    echo

    echo " equipo-01       -> EAP-TLS      -> empleados -> VLAN 10 -> ACCEPT"
    echo " equipo-admin    -> EAP-TLS      -> admins    -> VLAN 20 -> ACCEPT"
    echo " prueba-ttls     -> EAP-TTLS/PAP                     -> ACCEPT"
    echo " revocado        -> EAP-TLS                          -> REJECT"
    echo " caducado        -> EAP-TLS                          -> REJECT"
    echo " sin cert.       -> EAP-TLS                          -> REJECT"
    echo " impresora       -> MAB          -> VLAN 30          -> ACCEPT"
    echo " MAC desconocida                                      -> REJECT"
    echo " capturas Wireshark EAP-TTLS/PAP y EAP-TLS          -> OK"

    exit 0

else

    echo "Hay pruebas que no han producido el resultado esperado."
    echo "Revise la salida mostrada anteriormente."

    exit 1

fi
