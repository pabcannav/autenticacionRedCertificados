> **Rama `final-seguro`:** el montaje cambió (CA generada en cada máquina, sin
> secretos en git, todo dentro de los contenedores). Para ejecutarlo:
> `./scripts/demo.sh`. Los cambios y sus motivos están en
> [`SEGURIDAD-Y-PORTABILIDAD.md`](SEGURIDAD-Y-PORTABILIDAD.md). Las secciones de
> este documento que hablan de `renew-*.sh`, `sudo` o rutas `/home/...` describen
> el montaje anterior.

# T1 · Autenticación de red con certificados (EAP-TLS)

Documentación del montaje del **mínimo viable** del laboratorio:

- PKI propia con `step-ca` (raíz + intermedia + provisioner).
- FreeRADIUS con **EAP-TLS** (sustituye el EAP-TTLS/PAP de la P6).
- Pruebas con `eapol_test`:
  - certificado válido → **Access-Accept**,
  - certificado revocado → **Access-Reject**,
  - certificado caducado → **Access-Reject**,
  - sin certificado → **Access-Reject**.

Fecha de realización: 3 de diciembre de 2026.

---

## 1. Estado inicial y diagnóstico

Antes de empezar, el repositorio se encontraba en la rama `desarrollo`, con el último commit indicando *"estancado en la revocación mediante CRL"*. El estado real era:

| Elemento | Estado encontrado |
|---|---|
| PKI | Inicializada (root + intermediate), pero `pki/config/ca.json` era JSON inválido. |
| `step-ca` | En bucle de reinicio: `invalid character '"' after object key:value pair`. |
| CRL | `crl.enabled` presente, pero sin `generateOnRevoke`; la CRL no se regeneraba al revocar. |
| FreeRADIUS | Arrancaba con configuración por defecto (`default_eap_type = md5`). |
| Config FreeRADIUS | `freeradius/config/` vacío (sin `clients.conf` ni `eap`). |
| Certificados | `freeradius/certs/` solo contenía `root_ca.crt`, sin certificado de servidor ni CRL. |
| Clientes | `clients/` vacío. |
| DNS interno | `defaults.json` usaba `https://ca:9000`, pero el servicio Compose se llama `step-ca` y no existía alias `ca`. |
| Duración certs | El provisioner limitaba la duración mínima (~5 min), por lo que `--not-after=1m` de la guía podía fallar. |

### Causas principales del bloqueo

1. **JSON mal formado** en `ca.json`: faltaba una coma antes de un segundo `insecureAddress` y además estaba duplicado.
2. **Falta de `generateOnRevoke: true`**: sin esta opción la CRL solo se regenera cada ~16 h/24 h, por lo que el certificado revocado seguía siendo aceptado.
3. **CRL servida en DER**: OpenSSL/FreeRADIUS esperan una CRL hasheada en `ca_path`, por lo que hay que convertirla a PEM y ejecutar `openssl rehash`.
4. **Cadena de confianza incompleta**: es necesario entregar el intermedio junto al certificado de servidor y como CA de confianza para validar los certificados cliente.
5. **Fallback de validación cerrado**: con `check_crl = yes`, si no hay CRL válida instalada, incluso un certificado válido es rechazado.

Dado que no había certificados emitidos (`db` vacío), se decidió **re-inicializar la PKI limpia** para tener un estado reproducible y una contraseña de provisioner conocida.

---

## 2. Arquitectura final

```
Ubuntu 24.04 (host)
├── step-ca (contenedor)      172.30.0.10   alias interno: ca
│   ├── HTTPS  :9000  (API de la CA)
│   └── HTTP   :9001  (CRL: /1.0/crl)
├── freeradius (contenedor)   172.30.0.20
│   └── UDP 1812/1813
└── eapol_test (host) → 127.0.0.1:1812 → NAT Docker → FreeRADIUS
```

- Red Docker: `172.30.0.0/24`.
- `step-ca` usa como certificado TLS el certificado de la CA intermedia, con SAN `ca`; por eso se añadió el alias de red `ca`.
- Los clientes `eapol_test` se ejecutan en el host y llegan a FreeRADIUS a través del puerto publicado; FreeRADIUS ve la petición con origen `172.30.0.1` (gateway de la red Docker).

---

## 3. Cambios realizados

### 3.1. Re-inicialización de la PKI

Se eliminó la PKI antigua y se generó una nueva con contraseña conocida (almacenada en `pki/secrets/password`, solo para laboratorio):

```bash
docker compose down
rm -rf pki
docker run --rm --entrypoint step \
  -e STEPPATH=/home/step \
  -v "$PWD/pki:/home/step" \
  -v /tmp/opencode/ca-pass.txt:/tmp/ca-pass.txt \
  smallstep/step-ca:latest \
  ca init \
  --name "EMPRESA-CA" \
  --dns ca \
  --address ":9000" \
  --provisioner admin \
  --password-file /tmp/ca-pass.txt \
  --provisioner-password-file /tmp/ca-pass.txt \
  --deployment-type standalone \
  --with-ca-url https://ca:9000
```

Resultado:

- Root CA: `O=EMPRESA-CA, CN=EMPRESA-CA Root CA`
- Intermediate CA: `O=EMPRESA-CA, CN=EMPRESA-CA Intermediate CA`
- Fingerprint SHA-256 de la raíz:
  `F4:C0:3D:42:41:50:FA:48:57:52:C6:57:EC:26:61:DB:0C:BB:67:A2:27:1C:55:71:19:8C:15:5B:85:37:C7:7C`

### 3.2. Configuración de la CA (`pki/config/ca.json`)

Se añadieron los siguientes bloques al JSON generado por `step ca init`:

```json
{
  "address": ":9000",
  "insecureAddress": ":9001",
  "crl": {
    "enabled": true,
    "generateOnRevoke": true,
    "cacheDuration": "1h",
    "idpURL": "http://ca:9001/1.0/crl"
  }
}
```

Y en el provisioner `admin`:

```json
"claims": {
  "minTLSCertDuration": "1m",
  "maxTLSCertDuration": "8760h",
  "defaultTLSCertDuration": "24h"
},
"options": {
  "x509": {
    "templateFile": "/home/step/templates/lab.tpl"
  }
}
```

- `generateOnRevoke: true` es **clave** para que el serial revocado aparezca inmediatamente en la CRL.
- `minTLSCertDuration: 1m` permite emitir el certificado de caducidad corta (`--not-after 2m`).

### 3.3. Plantilla de certificados (`pki/templates/lab.tpl`)

```json
{
  "subject": {{ toJson .Subject }},
  "sans": {{ toJson .SANs }},
  "keyUsage": ["digitalSignature"],
  "extKeyUsage": ["serverAuth", "clientAuth"],
  "crlDistributionPoints": [
    "http://ca:9001/1.0/crl"
  ]
}
```

Nota: para el mínimo se usa una plantilla combinada con `serverAuth` y `clientAuth`. En producción se separarían los EKU (servidor vs cliente) y se usarían provisioners/plantillas distintas.

### 3.4. `docker-compose.yml`

Cambios respecto a la versión inicial:

- Alias de red `ca` para `step-ca` (para `https://ca:9000` y `http://ca:9001/1.0/crl`).
- Volumen `./clients:/clients` para emitir certificados directamente al host.
- Montaje de `freeradius/config/clients.conf` y `freeradius/config/eap`.

```yaml
step-ca:
  volumes:
    - ./pki:/home/step
    - ./clients:/clients
  networks:
    lab:
      ipv4_address: 172.30.0.10
      aliases:
        - ca

freeradius:
  volumes:
    - ./freeradius/certs:/etc/freeradius/3.0/certs
    - ./freeradius/config/clients.conf:/etc/freeradius/3.0/clients.conf:ro
    - ./freeradius/config/eap:/etc/freeradius/3.0/mods-enabled/eap:ro
  networks:
    lab:
      ipv4_address: 172.30.0.20
```

### 3.5. Emisión de certificados

Servidor RADIUS:

```bash
docker compose exec -T step-ca step ca certificate radius.lab \
  /home/step/radius.crt /home/step/radius.key \
  --san radius --san radius.lab --san 172.30.0.20 --san localhost \
  --provisioner admin --provisioner-password-file /home/step/secrets/password \
  --ca-url https://ca:9000 --root /home/step/certs/root_ca.crt
```

Clientes:

```bash
# válido
docker compose exec -T step-ca step ca certificate equipo-01 \
  /clients/valid/client.crt /clients/valid/client.key \
  --provisioner admin --provisioner-password-file /home/step/secrets/password \
  --ca-url https://ca:9000 --root /home/step/certs/root_ca.crt

# revocado
docker compose exec -T step-ca step ca certificate equipo-revocado \
  /clients/revoked/client.crt /clients/revoked/client.key \
  --provisioner admin --provisioner-password-file /home/step/secrets/password \
  --ca-url https://ca:9000 --root /home/step/certs/root_ca.crt

# caducado (2 minutos)
docker compose exec -T step-ca step ca certificate equipo-caducado \
  /clients/expired/client.crt /clients/expired/client.key \
  --not-after 2m \
  --provisioner admin --provisioner-password-file /home/step/secrets/password \
  --ca-url https://ca:9000 --root /home/step/certs/root_ca.crt
```

Todos los certificados incluyen:

- `Extended Key Usage: TLS Web Server Authentication, TLS Web Client Authentication`
- `CRL Distribution Points: http://ca:9001/1.0/crl`

### 3.6. Revocación del certificado

```bash
docker compose exec -T step-ca step ca revoke \
  --cert /clients/revoked/client.crt \
  --key /clients/revoked/client.key \
  --ca-url https://ca:9000 \
  --root /home/step/certs/root_ca.crt
```

La CRL se regeneró automáticamente gracias a `generateOnRevoke`. Se comprobó que el serial revocado aparece en ella.

### 3.7. Certificados y CRL para FreeRADIUS

```bash
mkdir -p freeradius/certs/crl
cp pki/radius.crt freeradius/certs/radius.crt
cp pki/radius.key freeradius/certs/radius.key
cp pki/certs/root_ca.crt freeradius/certs/root_ca.crt
cp pki/certs/intermediate_ca.crt freeradius/certs/intermediate_ca.crt

# Cadena del servidor (hoja + intermedia)
cat pki/radius.crt pki/certs/intermediate_ca.crt > freeradius/certs/radius-chain.crt

# CA de confianza para validar clientes (intermedia + raíz)
cat pki/certs/intermediate_ca.crt pki/certs/root_ca.crt > freeradius/certs/ca-bundle.crt

# CRL: descargar (DER), convertir a PEM y hashear para OpenSSL
curl -fsS http://localhost:9001/1.0/crl -o /tmp/ca.crl.der
openssl crl -inform DER -in /tmp/ca.crl.der -out freeradius/certs/crl/ca.crl.pem
openssl rehash freeradius/certs/crl
```

`openssl rehash` genera el enlace `4cd5790c.r0 -> ca.crl.pem`, que es lo que OpenSSL busca en `ca_path`.

### 3.8. Configuración de FreeRADIUS

`freeradius/config/clients.conf`:

```conf
client docker-gateway {
    ipaddr = 172.30.0.1
    secret = T1_RADIUS_SECRET
    shortname = docker-gateway
}

client host-loopback {
    ipaddr = 127.0.0.1
    secret = T1_RADIUS_SECRET
    shortname = host-loopback
}
```

`freeradius/config/eap`:

```conf
eap {
    default_eap_type = tls
    timer_expire = 60
    ignore_unknown_eap_types = no
    max_sessions = ${max_requests}

    tls-config tls-common {
        private_key_file = /etc/freeradius/3.0/certs/radius.key
        certificate_file = /etc/freeradius/3.0/certs/radius-chain.crt
        ca_file = /etc/freeradius/3.0/certs/ca-bundle.crt
        ca_path = /etc/freeradius/3.0/certs/crl
        check_crl = yes
        check_all_crl = no
        ca_path_reload_interval = 60
        tls_min_version = "1.2"
    }

    tls {
        tls = tls-common
    }
}
```

Decisión sobre `check_all_crl`: se deja en `no` para comprobar la CRL de la hoja (emitida por la intermedia). La intermedia no tiene CRL emitida por la raíz en este laboratorio; activar `check_all_crl` haría fallar también certificados válidos por no existir esa CRL.

### 3.9. Configuración de `eapol_test`

`clients/valid/eap-tls.conf`:

```conf
network={
    key_mgmt=IEEE8021X
    eap=TLS
    identity="equipo-01"
    ca_cert="/home/saulo/autenticacionRedCertificados/T1-EAP-TLS/pki/certs/root_ca.crt"
    client_cert="/home/saulo/autenticacionRedCertificados/T1-EAP-TLS/clients/valid/client.crt"
    private_key="/home/saulo/autenticacionRedCertificados/T1-EAP-TLS/clients/valid/client.key"
}
```

Análogos para `clients/revoked/eap-tls.conf`, `clients/expired/eap-tls.conf` y `clients/nocert/eap-tls.conf` (este último sin `client_cert` ni `private_key`).

---

## 4. Resultados de las pruebas

Comando usado:

```bash
eapol_test -c <config> -a 127.0.0.1 -p 1812 -s T1_RADIUS_SECRET
```

| Prueba | Certificado | Serial | Resultado | Evidencia FreeRADIUS |
|---|---|---|---|---|
| Válido | `equipo-01` | `C7F72FD305914D6906B322A00DA72C1D` | **SUCCESS / Access-Accept** | `Sent Access-Accept` |
| Revocado | `equipo-revocado` | `28130AB709A9B8BC5AC45FA872B87CC6` | **FAILURE / Access-Reject** | `OpenSSL says error 23 : certificate revoked` |
| Caducado | `equipo-caducado` | `A1ED41917F82B28613093C10BBA7E008` | **FAILURE / Access-Reject** | `OpenSSL says error 10 : certificate has expired` |
| Sin certificado | — | — | **FAILURE / Access-Reject** | `EAP Failure` |

Fechas relevantes:

- Válido: `Dec 3 13:12:35 2026 GMT` → `Dec 4 13:13:35 2026 GMT`
- Revocado: `Dec 3 13:12:35 2026 GMT` → `Dec 4 13:13:35 2026 GMT`
- Caducado: `Dec 3 13:12:36 2026 GMT` → `Dec 3 13:15:36 2026 GMT`

CRL tras la revocación:

```
issuer=O=EMPRESA-CA, CN=EMPRESA-CA Intermediate CA
lastUpdate=Dec  3 13:14:15 2026 GMT
nextUpdate=Dec  3 14:14:15 2026 GMT
Serial Number: 28130AB709A9B8BC5AC45FA872B87CC6
```

Salidas completas guardadas en:

- `captures/valid.log`
- `captures/revoked.log`
- `captures/expired.log`
- `captures/nocert.log`

---

## 5. Scripts de apoyo

### `scripts/refresh-crl.sh`

Descarga la CRL desde `http://localhost:9001/1.0/crl`, la convierte a PEM, ejecuta `openssl rehash` y reinicia FreeRADIUS. Uso:

```bash
./scripts/refresh-crl.sh
```

### `scripts/test-all.sh`

Ejecuta las cuatro pruebas y guarda las salidas en `captures/`:

```bash
./scripts/test-all.sh
```

---

## 6. Reproducción desde cero

```bash
cd T1-EAP-TLS

# 1. Arrancar servicios
docker compose up -d --build

# 2. Comprobar CA y FreeRADIUS
docker compose ps
docker compose exec -T step-ca step ca health \
  --ca-url https://ca:9000 --root /home/step/certs/root_ca.crt
docker logs --tail 20 freeradius

# 3. Refrescar CRL (necesario antes de probar)
./scripts/refresh-crl.sh

# 4. Ejecutar pruebas
./scripts/test-all.sh
```

Para repetir la prueba de caducidad hace falta emitir un certificado nuevo con `--not-after 2m` y esperar a que pase ese tiempo:

```bash
docker compose exec -T step-ca step ca certificate equipo-caducado \
  /clients/expired/client.crt /clients/expired/client.key \
  --not-after 2m \
  --provisioner admin --provisioner-password-file /home/step/secrets/password \
  --ca-url https://ca:9000 --root /home/step/certs/root_ca.crt
sleep 130
./scripts/test-all.sh
```

Para repetir la prueba de revocado, emitir un certificado nuevo, revocarlo y refrescar la CRL:

```bash
docker compose exec -T step-ca step ca certificate equipo-revocado \
  /clients/revoked/client.crt /clients/revoked/client.key \
  --provisioner admin --provisioner-password-file /home/step/secrets/password \
  --ca-url https://ca:9000 --root /home/step/certs/root_ca.crt

docker compose exec -T step-ca step ca revoke \
  --cert /clients/revoked/client.crt --key /clients/revoked/client.key \
  --ca-url https://ca:9000 --root /home/step/certs/root_ca.crt

./scripts/refresh-crl.sh
```

---

## 7. Problemas encontrados y soluciones

| Problema | Solución aplicada |
|---|---|
| `ca.json` inválido (falta coma, `insecureAddress` duplicado) | Re-inicialización limpia y edición de `ca.json` con un único `insecureAddress: ":9001"`. |
| `step-ca` reiniciándose en bucle | Corregido el JSON; el contenedor pasa a `healthy`. |
| CRL no reflejaba la revocación | Añadido `"generateOnRevoke": true`. |
| CRL servida en DER y no usada por OpenSSL | Conversión con `openssl crl -inform DER`, guardado como `.pem` y `openssl rehash`. |
| `ca:9000` no resolvía | Alias de red `ca` en el servicio `step-ca`. |
| Certificado válido rechazado | Instalar una CRL válida antes de probar; se puso `ca_path_reload_interval`. |
| Certificado de caducidad corta rechazado por duración mínima | `claims.minTLSCertDuration: "1m"`. |
| Cliente RADIUS desconocido | `clients.conf` con `172.30.0.1` (origen visto por Docker) y `127.0.0.1`. |
| Cadena TLS incompleta | `radius-chain.crt` (hoja + intermedia) y `ca-bundle.crt` (intermedia + raíz). |
| `check_all_crl` provocaba fallos | Se dejó en `no` y se comprueba la CRL de la hoja. |

---

## 8. Notas de seguridad (laboratorio)

- Los secretos (`T1_RADIUS_SECRET`, contraseña de la CA) son de laboratorio y no deben reutilizarse en producción.
- Las claves privadas se dejaron legibles por el contenedor (`chmod 644`) para simplificar el laboratorio; en producción deben tener permisos restringidos y gestión de secretos.
- La plantilla combina `serverAuth` y `clientAuth`; en producción conviene separar EKUs y provisioners.
- Sin switch físico, `eapol_test` simula el suplicante y el autenticador a nivel RADIUS; no se cierra un puerto Ethernet ni se aplica una VLAN real.
- La validez por defecto de los certificados emitidos es de 24 h (`defaultTLSCertDuration`), suficiente para el laboratorio.

---

## 9. Trabajo pendiente (ampliaciones de la guía)

Ya está cubierto el **mínimo**: PKI propia + FreeRADIUS EAP-TLS + pruebas válido/revocado/caducado.

Pendiente para completar la guía:

1. LDAP (usuarios y grupos) para autorización.
2. Asignación de VLAN según grupo (`Tunnel-Type`, `Tunnel-Medium-Type`, `Tunnel-Private-Group-ID`).
3. Simulación MAB de impresora con `radclient`.
4. Capturas Wireshark y comparación EAP-TTLS/PAP vs EAP-TLS.
5. Memoria final con diagramas y evidencias para el profesor.
