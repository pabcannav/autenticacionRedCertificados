> **Rama `final-seguro`:** el montaje cambió (CA generada en cada máquina, sin
> secretos en git, todo dentro de los contenedores). Para ejecutarlo:
> `./scripts/demo.sh`. Los cambios y sus motivos están en
> [`SEGURIDAD-Y-PORTABILIDAD.md`](T1-EAP-TLS/SEGURIDAD-Y-PORTABILIDAD.md.). Las secciones de
> este documento que hablan de `renew-*.sh`, `sudo` o rutas `/home/...` describen
> el montaje anterior.# T1 · Autenticación de red con certificados (EAP-TLS)

Máster en Ciberseguridad  
Módulo de Seguridad de Redes

---

# 1. Contexto

Este trabajo forma parte del escenario de la empresa ficticia **Ibertex Logística**.

El punto de partida es un incidente en el que un atacante consiguió acceder a la red conectándose físicamente a una toma de red libre.

La solución propuesta consiste en sustituir el acceso basado únicamente en usuario y contraseña por un sistema de autenticación basado en certificados digitales.

El objetivo es que FreeRADIUS únicamente permita el acceso a dispositivos que presenten un certificado válido emitido por la PKI de la propia organización.

---

# 2. Objetivo del proyecto

El proyecto implementa una infraestructura de autenticación de red utilizando:

- FreeRADIUS;
- EAP-TLS;
- step-ca;
- OpenLDAP;
- Docker Compose;
- eapol_test;
- radclient;
- OpenSSL.

La solución permite comprobar:

```text
Certificado válido
        |
        v
     ACCEPT

Certificado revocado
        |
        v
     REJECT

Certificado caducado
        |
        v
     REJECT

Sin certificado
        |
        v
     REJECT
```

Además, se ha implementado la ampliación solicitada:

```text
equipo-01
    -> certificado válido
    -> LDAP: empleados
    -> VLAN 10

equipo-admin
    -> certificado válido
    -> LDAP: admins
    -> VLAN 20

impresora
    -> sin certificado
    -> MAB
    -> VLAN 30
```

---

# 3. Alcance realizado

## 3.1 Mínimo obligatorio

Se ha implementado:

- PKI propia mediante step-ca.
- FreeRADIUS configurado con EAP-TLS.
- Certificado propio para el servidor RADIUS.
- Certificados para los clientes.
- Pruebas mediante `eapol_test`.
- Cliente con certificado válido.
- Cliente con certificado revocado.
- Cliente con certificado caducado.
- Cliente sin certificado.
- Comprobación de revocación mediante CRL.

Resultados esperados:

| Prueba | Resultado |
|---|---|
| Certificado válido | Access-Accept |
| Certificado revocado | Access-Reject |
| Certificado caducado | Access-Reject |
| Sin certificado | Access-Reject |

---

## 3.2 Ampliación

También se ha implementado:

- OpenLDAP.
- Usuarios almacenados en LDAP.
- Grupos almacenados en LDAP.
- Consulta de LDAP desde FreeRADIUS.
- Asignación de VLAN según el grupo.
- Usuario `equipo-01` perteneciente a `empleados`.
- Usuario `equipo-admin` perteneciente a `admins`.
- VLAN 10 para empleados.
- VLAN 20 para administradores.
- Simulación MAB mediante `radclient`.
- Impresora autorizada mediante MAC.
- VLAN 30 para la impresora.
- Rechazo de una MAC desconocida.

---

# 4. Arquitectura

El laboratorio se ejecuta en una única máquina mediante Docker Compose.

```text
                     +----------------+
                     |    step-ca     |
                     |      PKI       |
                     | 172.30.0.10    |
                     +-------+--------+
                             |
                             |
+-------------+       +------+-------+       +-------------+
| eapol_test  | ----> | FreeRADIUS   | ----> |    LDAP     |
| /radclient  |       | 172.30.0.20  |       |172.30.0.30  |
+-------------+       +--------------+       +-------------+
```

## step-ca

Actúa como Autoridad Certificadora.

Se utiliza para:

- crear la CA raíz;
- crear la CA intermedia;
- emitir certificados;
- renovar certificados;
- revocar certificados;
- publicar la CRL.

## FreeRADIUS

Se encarga de:

1. recibir la petición de autenticación;
2. ejecutar EAP-TLS;
3. comprobar el certificado;
4. validar la cadena de confianza;
5. comprobar su fecha de validez;
6. consultar la CRL;
7. consultar LDAP;
8. comprobar el grupo;
9. devolver `Access-Accept` o `Access-Reject`;
10. devolver la VLAN correspondiente.

## OpenLDAP

Se utiliza para almacenar usuarios y grupos.

```text
dc=empresa,dc=local
|
+-- ou=usuarios
|   |
|   +-- equipo-01
|   +-- equipo-admin
|
+-- ou=grupos
    |
    +-- empleados
    +-- admins
```

---

# 5. Estructura del repositorio

```text
T1-EAP-TLS/
│
├── docker-compose.yml
├── README.md
├── DOCUMENTACION.html
│
├── clients/
│   ├── valid/
│   ├── revoked/
│   ├── expired/
│   ├── nocert/
│   └── admin/
│
├── freeradius/
│   ├── Dockerfile
│   │
│   ├── config/
│   │   ├── clients.conf
│   │   ├── default
│   │   ├── eap
│   │   ├── ldap
│   │   └── authorize
│   │
│   └── certs/
│
├── ldap/
│   └── init.ldif
│
├── pki/
│
└── scripts/
    ├── demo.sh
    ├── refresh-crl.sh
    ├── renew-radius-and-valid.sh
    ├── renew-admin-cert.sh
    └── test-all.sh
```

---

# 6. Despliegue del laboratorio

El laboratorio está preparado para que pueda reproducirse desde un sistema Kali Linux.

## PASO 1. Descargar el repositorio

```bash
git clone -b alberto https://github.com/pabcannav/autenticacionRedCertificados.git
```

Entrar en el directorio:

```bash
cd autenticacionRedCertificados/T1-EAP-TLS
```

---

## PASO 2. Instalar dependencias

```bash
sudo apt update
```

```bash
sudo apt install -y \
git \
docker.io \
docker-compose-plugin \
freeradius-utils \
eapoltest \
openssl \
curl \
ldap-utils
```

Arrancar Docker:

```bash
sudo systemctl enable --now docker
```

---

## PASO 3. Ejecutar la demostración

Dar permisos al script:

```bash
chmod +x scripts/demo.sh
```

Ejecutar:

```bash
sudo ./scripts/demo.sh
```

Este script se encarga de preparar y verificar automáticamente el laboratorio.

---

# 7. Qué realiza demo.sh

El script realiza las siguientes acciones:

```text
1. Comprueba las dependencias necesarias.

2. Detecta automáticamente la ruta del repositorio.

3. Adapta los ficheros eap-tls.conf a la ruta del equipo actual.

4. Construye y levanta los contenedores Docker.

5. Comprueba:
   - step-ca
   - FreeRADIUS
   - OpenLDAP

6. Valida la configuración de FreeRADIUS.

7. Comprueba usuarios y grupos LDAP.

8. Renueva los certificados activos necesarios.

9. Ejecuta:
   equipo-01 -> VLAN 10 -> ACCEPT

10. Ejecuta:
    equipo-admin -> VLAN 20 -> ACCEPT

11. Comprueba:
    certificado revocado -> REJECT

12. Comprueba:
    certificado caducado -> REJECT

13. Comprueba:
    cliente sin certificado -> REJECT

14. Ejecuta:
    impresora MAB -> VLAN 30 -> ACCEPT

15. Ejecuta:
    MAC desconocida -> REJECT
```

---

# 8. Resultado esperado

Si todas las pruebas son correctas, el script termina con un resumen similar a:

```text
============================================================
 TODAS LAS PRUEBAS HAN FINALIZADO CORRECTAMENTE
============================================================

 equipo-01    -> EAP-TLS -> empleados -> VLAN 10 -> ACCEPT
 equipo-admin -> EAP-TLS -> admins    -> VLAN 20 -> ACCEPT
 revocado     -> EAP-TLS                         -> REJECT
 caducado     -> EAP-TLS                         -> REJECT
 sin cert.    -> EAP-TLS                         -> REJECT
 impresora    -> MAB      -> VLAN 30             -> ACCEPT
 MAC desconocida                                  -> REJECT
```

---

# 9. Pruebas EAP-TLS

## Cliente válido

```bash
eapol_test \
-c clients/valid/eap-tls.conf \
-a 127.0.0.1 \
-p 1812 \
-s T1_RADIUS_SECRET
```

Resultado:

```text
Access-Accept
SUCCESS
VLAN 10
```

---

## Cliente administrador

```bash
eapol_test \
-c clients/admin/eap-tls.conf \
-a 127.0.0.1 \
-p 1812 \
-s T1_RADIUS_SECRET
```

Resultado:

```text
Access-Accept
SUCCESS
VLAN 20
```

---

## Resto de pruebas EAP-TLS

También pueden ejecutarse conjuntamente mediante:

```bash
./scripts/test-all.sh
```

Se comprueban:

```text
valid
revoked
expired
nocert
```

---

# 10. Asignación dinámica de VLAN

Después de validar el certificado, FreeRADIUS consulta LDAP.

La política definida es:

| Usuario | Grupo | VLAN |
|---|---|---:|
| equipo-01 | empleados | 10 |
| equipo-admin | admins | 20 |

FreeRADIUS devuelve:

```text
Tunnel-Type
Tunnel-Medium-Type
Tunnel-Private-Group-Id
```

En una red real estos atributos serían interpretados por el switch.

En este laboratorio se comprueban directamente en la respuesta RADIUS.

---

# 11. MAB

Se simula una impresora que no dispone de soporte EAP-TLS.

MAC autorizada:

```text
AA-BB-CC-DD-EE-FF
```

Prueba:

```bash
echo 'User-Name = "AA-BB-CC-DD-EE-FF", User-Password = "AA-BB-CC-DD-EE-FF", Calling-Station-Id = "AA-BB-CC-DD-EE-FF"' | \
radclient -x 127.0.0.1:1812 auth T1_RADIUS_SECRET
```

Resultado:

```text
Access-Accept
VLAN 30
```

También se prueba una MAC no autorizada:

```text
11-22-33-44-55-66
```

Resultado:

```text
Access-Reject
```

---

# 12. Scripts auxiliares

## refresh-crl.sh

Actualiza la CRL utilizada por FreeRADIUS.

---

## renew-radius-and-valid.sh

Renueva:

```text
radius.lab
equipo-01
```

---

## renew-admin-cert.sh

Renueva:

```text
equipo-admin
```

---

## test-all.sh

Ejecuta automáticamente los casos:

```text
valid
revoked
expired
nocert
```

---

## demo.sh

Ejecuta la demostración completa del laboratorio.

Está pensado principalmente para facilitar la reproducción y corrección del trabajo.

---

# 13. Comprobaciones manuales

## Estado de los contenedores

```bash
sudo docker compose ps
```

Deben estar activos:

```text
step-ca
freeradius
ldap
```

---

## Validar FreeRADIUS

```bash
sudo docker exec freeradius freeradius -XC
```

Resultado esperado:

```text
Configuration appears to be OK
```

---

## Consultar LDAP

```bash
sudo docker exec ldap ldapsearch \
-x \
-H ldap://localhost \
-D "cn=admin,dc=empresa,dc=local" \
-w admin \
-b "dc=empresa,dc=local"
```

Deben aparecer:

```text
equipo-01
equipo-admin
empleados
admins
```

---

# 14. Evidencias principales

Las pruebas realizadas demuestran:

| Escenario | Resultado |
|---|---|
| Certificado válido | ACCEPT |
| Certificado revocado | REJECT |
| Certificado caducado | REJECT |
| Sin certificado | REJECT |
| empleado válido | VLAN 10 |
| administrador válido | VLAN 20 |
| impresora MAB autorizada | VLAN 30 |
| MAC MAB desconocida | REJECT |

Estas pruebas permiten verificar directamente el comportamiento del laboratorio y no únicamente describirlo.

---

# 15. Limitaciones del laboratorio

El entorno reproduce el comportamiento de autenticación y autorización, pero no utiliza un switch físico.

Por este motivo:

- `eapol_test` simula el cliente 802.1X;
- FreeRADIUS devuelve los atributos de VLAN;
- la VLAN no se aplica físicamente sobre un puerto;
- `radclient` se utiliza para simular una petición MAB.

En una infraestructura real, el switch actuaría como autenticador 802.1X y aplicaría la VLAN indicada por FreeRADIUS.

---

# 16. Documentación adicional

La documentación técnica completa del desarrollo se encuentra en:

```text
DOCUMENTACION.html
```

En ella se explica con mayor detalle:

- evolución del proyecto;
- configuración de la PKI;
- funcionamiento de EAP-TLS;
- certificados;
- revocación y CRL;
- integración LDAP;
- VLAN dinámica;
- MAB;
- modificaciones realizadas durante el desarrollo;
- problemas encontrados y soluciones aplicadas.

---

# 17. Resumen final

```text
                        AUTENTICACIÓN
                             |
               +-------------+-------------+
               |                           |
            EAP-TLS                       MAB
               |                           |
        certificado válido             MAC conocida
               |                           |
              LDAP                      VLAN 30
               |
       +-------+-------+
       |               |
   empleados         admins
       |               |
    VLAN 10         VLAN 20
```

El laboratorio demuestra una solución completa de autenticación y autorización de acceso a red utilizando certificados digitales, FreeRADIUS, LDAP, asignación dinámica de VLAN y MAB.
