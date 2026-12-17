# Seguridad y portabilidad del laboratorio (rama `final-seguro`)

Esta rama parte de `alberto` (que a su vez parte de `desarrollo`) y **no cambia
la funcionalidad**: mínimo, ampliación (LDAP, VLAN, MAB) y excelencia (EAP-TTLS/PAP)
siguen siendo los mismos. Lo que cambia es **cómo se monta**, para que:

1. **No haya secretos en git** (claves privadas, contraseñas).
2. **Funcione en cualquier máquina** (Linux o Mac).
3. **Funcione cualquier día**, no solo el día en que se emitieron los certificados.

Cada paso explica **qué** se hizo y **por qué**.

---

## Problemas encontrados en 'rama'

| # | Problema | Riesgo | Se arregla en |
|---|---|---|---|
| 1 | Claves privadas de la CA raíz e intermedia en git, **junto con la contraseña que las descifra** (`pki/secrets/password`) | El repo es público: cualquiera puede emitir certificados que nuestro FreeRADIUS aceptaría | Pasos 3-4 |
| 2 | Claves privadas del servidor RADIUS y de los clientes en git | Cualquiera puede suplantar al servidor o a un usuario | Paso 3 |
| 3 | Contraseña de admin de LDAP (`admin`) y de TTLS (`password123`) en texto plano | Acceso total al directorio LDAP | Paso 7 |
| 4 | Certificados con validez de 24 h guardados en git (caducaron el 7 de diciembre) | La demo falla a cualquiera que clone el repo | Paso 5 |
| 5 | Rutas fijas `/home/alberto/...` y `/home/saulo/...` en las configuraciones de cliente | Solo funciona en el ordenador de quien lo montó | Paso 6 |
| 6 | `eapol_test` y `radclient` se ejecutan en el host y los scripts usan `sudo` | Requiere Linux con esas herramientas instaladas; no funciona en Mac | Paso 6 |
| 7 | La identidad que escribe el cliente (`User-Name`) no se compara con el CN del certificado | **Escalada de privilegios**: con el certificado de `equipo-01` se puede pedir la identidad `equipo-admin` y obtener la VLAN 20 | Paso 7 |
| 8 | Ficheros `.backup` en el repo | Ruido; git ya guarda el historial | Paso 3 |

---

## Cómo ejecutarlo (paso a paso)

### Requisitos

| Herramienta | Cómo comprobarlo |
|---|---|
| Docker (Docker Desktop en Mac, Docker Engine en Linux) | `docker --version` |
| Docker Compose v2 | `docker compose version` (con espacio, no `docker-compose`) |
| `git`, `openssl`, `curl`, `python3` | `git --version`, `openssl version`, `curl --version`, `python3 --version` |

`eapol_test`, `radclient` y `ldapsearch` **no** hacen falta en tu máquina: están
dentro de los contenedores.

> **Linux:** tu usuario debe poder usar Docker **sin `sudo`**. Si `docker ps` pide
> `sudo`, ejecuta `sudo usermod -aG docker $USER` y cierra sesión y vuelve a
> entrar. No ejecutes los scripts con `sudo`: los ficheros generados quedarían a
> nombre de root.

### 1. Parar lo que tengas levantado de otras ramas

Los contenedores tienen nombres fijos (`step-ca`, `freeradius`, `ldap`), así que no
pueden convivir dos copias. Desde la carpeta `T1-EAP-TLS` de la rama en la que
estuvieras:

```bash
docker compose down -v
```

`-v` borra también el volumen de LDAP, para que arranque con su base de datos limpia.

### 2. Cambiar a esta rama

```bash
git fetch
git switch final-seguro
git pull
cd T1-EAP-TLS
```

### 3. Borrar restos de la CA antigua

En otras ramas `pki/`, `freeradius/certs/` y `clients/` tenían ficheros generados.
step-ca solo crea una CA nueva si `pki/` está vacío, así que hay que limpiarlos.
Primero mira qué se va a borrar (`-n` no borra nada):

```bash
git clean -ndX .
```

Solo deben aparecer ficheros de `pki/`, `freeradius/certs/` y `clients/` (claves,
certificados, CRL). Si es así:

```bash
git clean -fdX .
ls -a pki        # debe mostrar solo .gitkeep
```

`-X` solo borra ficheros **ignorados por `.gitignore`**: nunca toca código ni configuración.

### 4. Ejecutar la demo

```bash
./scripts/demo.sh
```

Tarda **1-2 minutos** (espera a que caduque el certificado de 1 minuto). Hace todo:
levanta los contenedores, crea y configura la CA, emite los certificados y ejecuta
las pruebas. Al final debe mostrar:

```
Comprobaciones correctas : 19
Comprobaciones con error  : 0
 TODAS LAS PRUEBAS HAN FINALIZADO CORRECTAMENTE
```

### Uso diario

| Qué quieres hacer | Comando (desde `T1-EAP-TLS`) |
|---|---|
| Repetir todas las pruebas | `./scripts/demo.sh` |
| Renovar los certificados (duran **24 h**) | `./scripts/issue-certs.sh` |
| Una prueba suelta | `docker exec freeradius eapol_test -c /clients/valid/eap-tls.conf -a 127.0.0.1 -s T1_RADIUS_SECRET \| tail -1` |
| Ver los logs de FreeRADIUS | `docker compose logs freeradius \| tail -40` |
| Parar todo | './scripts/teardown.sh' |
| Empezar de cero | `./scripts/teardown.sh --purge' y `./scripts/demo.sh` |

Configuraciones de prueba disponibles en `/clients/`: `valid`, `admin`, `revoked`,
`expired`, `nocert`, `spoof` (`eap-tls.conf`) y `ttls` (`eap-ttls.conf`).

### Si algo falla

| Síntoma | Causa | Solución |
|---|---|---|
| `Conflict. The container name "/step-ca" is already in use` | Hay contenedores de otra rama o carpeta levantados | Paso 1 en esa carpeta, o `docker rm -f step-ca freeradius ldap` |
| `setup-ca.sh`: "la contraseña ya no está en los logs" | Se recreó el contenedor de step-ca después de crear la CA | Empezar de cero |
| `failed to decrypt JWE: invalid password` | `pki/` tiene restos de otra CA | Empezar de cero |
| Un certificado válido da `FAILURE` | No hay CRL instalada (`check_crl = yes` rechaza a todos) | `./scripts/refresh-crl.sh` |
| Todo falla al día siguiente | Los certificados caducaron (duran 24 h) | `./scripts/issue-certs.sh` |
| `permission denied` en `pki/` (Linux) | step-ca corre con el usuario 1000 y tu usuario tiene otro UID | `sudo chown -R 1000:1000 pki` |
| `Bind for 0.0.0.0:1812 failed` o `:9000` | Otro programa usa ese puerto | Pararlo, o comprobar con `docker ps` que no hay otra copia levantada |
| `freeradius` en bucle de reinicio | Faltan certificados o la carpeta `crl` | `./scripts/issue-certs.sh` |

## Paso 2: traer los ficheros de `desarrollo-santi`
| Fichero | Para qué |
|---|---|
| `.gitignore` | Impide subir `pki/`, claves y certificados |
| `scripts/setup-ca.sh` | Configura la CA recién creada (CRL, plantilla, certificados de 1 minuto) y guarda la contraseña del provisioner automáticamente |
| `scripts/issue-certs.sh` | Emite los certificados en cada máquina (se amplía en el paso 5) |
| `step/templates/lab.tpl` | Plantilla X.509 con el punto de distribución de la CRL. Está fuera de `pki/` porque no es secreta y el equipo la necesita |
| `.gitkeep` | Mantiene las carpetas vacías `pki/` y `freeradius/certs/` en git |

## Paso 3: Sacar los secretos y backups del repo

Se eliminan **31 ficheros** 

| Dónde | Qué era |
|---|---|
| `pki/secrets/` | Claves privadas de la CA raíz e intermedia y **la contraseña que las descifra** |
| `pki/config/`, `pki/db/` | Configuración y base de datos de esa CA |
| `pki/radius.*`, `freeradius/certs/` | Certificado y **clave privada del servidor RADIUS**, cadena de CAs y CRL |
| `clients/*/client.*` | Certificados y **claves privadas de los clientes** de prueba |

Y los **5 ficheros `.backup`**: git ya guarda todas las versiones anteriores
(`git log -p <fichero>` las muestra)

**Las capturas de Wireshark (`capturas/excelencia/*.pcapng`) se mantienen:** son
entregables y no contienen claves privadas. En la de EAP-TTLS/PAP la contraseña viaja
dentro del túnel TLS, cifrada.

> **Sobre el historial:** las claves antiguas siguen en el historial de git (commits
> anteriores). No es un problema porque **esa CA se retira**: en el paso 4 cada
> máquina genera una CA nueva y FreeRADIUS deja de confiar en la antigua. Borrar el
> historial exigiría reescribir la historia de todas las ramas del equipo, y no aporta
> nada una vez que la CA ya no se usa.

## Paso 4: la CA se crea sola al arrancar

**Cómo funciona:** al arrancar, el script de entrada de la imagen de step-ca
comprueba si existe `pki/config/ca.json`. Si **no** existe y estas variables están
definidas, ejecuta `step ca init` por sí mismo: crea la raíz y la intermedia, genera
una contraseña aleatoria y la guarda en `pki/secrets/password`, que es justo donde
step-ca la busca al arrancar.

- **Cada persona del equipo tiene su propia CA local.** Ningun secreto viaja por git.
- **`localhost` en los nombres de la CA** permite `curl --cacert pki/certs/root_ca.crt https://localhost:9000/health` sin `-k`.
- **Se quita `./clients:/clients` del contenedor de la CA:** los certificados se emiten
  en `pki/issued/` y `issue-certs.sh` los copia (paso 5). La CA no necesita ver la
  carpeta de los clientes (mínimo privilegio).

Después del primer arranque se ejecuta una vez:

```bash
./scripts/setup-ca.sh
```

que hace lo que antes se hacía a mano en `ca.json`

| Ajuste | Para qué |
|---|---|
| Guarda la contraseña del provisioner `admin` | step-ca la muestra **una sola vez** en los logs. El script la lee de ahí y la guarda en `pki/secrets/provisioner_password` (ignorado por git) |
| `insecureAddress: ":9001"` + `crl.enabled` | Publica la CRL por HTTP en `http://ca:9001/1.0/crl`. HTTP es suficiente porque la CRL va **firmada** por la CA |
| `crl.generateOnRevoke: true` | Regenera la CRL en cuanto se revoca un certificado. Sin esto, un certificado revocado seguía funcionando por horas |
| Plantilla `lab.tpl` | Añade a cada certificado la dirección de la CRL |
| `minTLSCertDuration: 1m` | Permite emitir el certificado de 1 minuto para la prueba de caducado |

El script modifica el JSON con Python (`json.load` / `json.dump`), nunca a mano, y se
puede ejecutar varias veces sin romper nada.

## Paso 5: todos los certificados se emiten en cada maquina

`scripts/issue-certs.sh` emite los 5 certificados del laboratorio. Sustituye a
`renew-admin-cert.sh` y `renew-radius-and-valid.sh`:

| Certificado | Dónde acaba | Para qué |
|---|---|---|
| `radius.lab` | `freeradius/certs/radius-chain.crt` + `radius.key` | Identidad del servidor RADIUS |
| `equipo-01` | `clients/valid/` | Empleado → VLAN 10 |
| `equipo-admin` | `clients/admin/` | Administrador → VLAN 20 |
| `equipo-revocado` | `clients/revoked/` | Se emite y **se revoca**: debe ser rechazado |
| `equipo-caducado` | `clients/expired/` | Dura **1 minuto**: debe ser rechazado |

Detalles:

- **Revocación:** `step ca revoke --cert --key` revoca demostrando la posesión de la
  clave privada del certificado. Con `generateOnRevoke` la CRL se regenera al momento.
- **Nombres de fichero** iguales a los que espera `freeradius/config/eap`
  (`radius-chain.crt`, `ca-bundle.crt`), así que la configuración de FreeRADIUS no cambia.
- **Los certificados duran 24 h:** basta con volver a ejecutar el script. Ya no se
  guardan en git, así que no "caducan en el repo".

`scripts/refresh-crl.sh` se reescribe para ejecutarse **dentro del contenedor de
FreeRADIUS**: descarga la CRL de `http://ca:9001/1.0/crl`, la pasa de DER a PEM,
ejecuta `openssl rehash` y verifica su firma. La versión anterior ejecutaba
`openssl rehash` en el host, que no existe en macOS (LibreSSL)

> **Importante:** FreeRADIUS tiene `check_crl = yes`. Si no hay CRL instalada,
> rechaza **a todos**, incluso a los certificados válidos (*fail closed*). Por eso
> `issue-certs.sh` llama a `refresh-crl.sh` al final.


## Paso 6: todo se ejecuta dentro de los contenedores

**Antes:** `eapol_test` y `radclient` se ejecutaban en el host. Hacía falta Linux con
esas herramientas instaladas, los scripts usaban `sudo`, y `demo.sh` reescribía las
configuraciones de cliente con `sed -i` para meter la ruta absoluta de cada uno
(`/home/alberto/...`). En macOS, `sed -i -E` funciona de otra manera.

**Ahora:**

- `freeradius/Dockerfile` instala `eapoltest`. `radclient` ya venía con `freeradius-utils`.
- `docker-compose.yml` monta `./clients:/clients:ro` en FreeRADIUS (solo lectura).
- Las configuraciones de cliente usan **rutas del contenedor** (`/clients/...`), iguales para todos.
- Todas las configuraciones de cliente añaden **`domain_suffix_match="radius.lab"`**:
  el cliente comprueba que el certificado del servidor es de `radius.lab`, no solo
  que lo firmó nuestra CA. Protege contra un servidor falso (*evil twin*). Es
  especialmente importante en **EAP-TTLS/PAP**: la contraseña viaja en claro dentro
  del túnel, así que si el cliente acepta un servidor falso, el atacante la recibe.

Cambios en `scripts/demo.sh`:

| Cambio | Por qué |
|---|---|
| `docker exec freeradius eapol_test -c "/$config"` | Se ejecuta dentro del contenedor con las rutas montadas |
| `docker exec -i freeradius radclient ...` | Igual para MAB. `-i` deja pasar la entrada del `echo` al contenedor |
| Dependencias del host: `docker openssl curl python3` | `eapol_test`, `radclient` y `ldapsearch` ya están en los contenedores |
| Se elimina "Adaptación de rutas" | Las rutas ya son fijas; la demo ya no modifica ficheros del repo |
| `setup-ca.sh` + `issue-certs.sh` justo después de levantar | Los certificados existen antes de validar FreeRADIUS (antes fallaba en un clon nuevo) |
| Se eliminan `renew-admin-cert.sh` y `renew-radius-and-valid.sh` | `issue-certs.sh` emite los 5 certificados sin `sudo` |
| Espera a que caduque el certificado de 1 minuto | `openssl x509 -checkend 0` falla cuando ha caducado. Sin la espera, la prueba de caducado podía pasar por casualidad |

Resultado en un Mac, desde una CA nueva:

| Prueba | Resultado |
|---|---|
| equipo-01 (EAP-TLS) | SUCCESS, VLAN 10 |
| equipo-admin (EAP-TLS) | SUCCESS, VLAN 20 |
| prueba-ttls (EAP-TTLS/PAP) | SUCCESS |
| equipo-revocado | FAILURE (CRL) |
| equipo-caducado | FAILURE |
| sin certificado | FAILURE |

> La VLAN viaja en el atributo 81 (`Tunnel-Private-Group-Id`). `eapol_test` la muestra
> en hexadecimal ASCII: `3130` = "10", `3230` = "20".

## Paso 7a: escalada de privilegios por suplantación de identidad

### El problema

FreeRADIUS busca al usuario en LDAP por `User-Name`, la identidad que **escribe el
cliente**. TLS comprueba que el certificado es válido, pero **nada comprobaba que
la identidad coincidiera con el nombre del certificado**.

**Ataque:** un empleado con el certificado de `equipo-01` configura
`identity="equipo-admin"` (`clients/spoof/eap-tls.conf`):

```bash
docker exec freeradius eapol_test -c /clients/spoof/eap-tls.conf -a 127.0.0.1 -s T1_RADIUS_SECRET
```

Resultado **antes** del arreglo (`captures/spoof-antes.log`):

```
Attribute 81 (Tunnel-Private-Group-Id)
   Value: 3230          ← VLAN 20, la de administradores
SUCCESS
```

Un empleado entra en la **VLAN de administradores**.

### El arreglo

En `freeradius/config/eap`, dentro de `tls-config tls-common`:

```
check_cert_cn = %{User-Name}
```

FreeRADIUS compara el **CN del certificado del cliente** con la identidad enviada y
rechaza la conexión si no coinciden. Solo la CA puede poner un nombre en un
certificado, así que la identidad ya no se puede falsificar. No afecta a EAP-TTLS:
ahí el cliente no presenta certificado.

Resultado **después** (`captures/spoof-despues.log`): `FAILURE`. En el log de FreeRADIUS:

```
Certificate CN (equipo-01) does not match specified value (equipo-admin)
```

`demo.sh` incluye ahora esta prueba como prueba negativa permanente

## Prueba final desde un clon limpio

```bash
git clone -b final-seguro https://github.com/pabcannav/autenticacionRedCertificados.git
cd autenticacionRedCertificados/T1-EAP-TLS
./scripts/demo.sh
```

Resultado: **17 comprobaciones correctas, 0 errores** (en macOS, desde una CA nueva).

Esta prueba encontró un fallo que no aparecía en la máquina de desarrollo:
`demo.sh` esperaba a que FreeRADIUS arrancara **antes** de emitir los certificados,
pero FreeRADIUS no puede arrancar sin ellos. Ahora espera a step-ca y LDAP, emite
los certificados, y solo entonces espera a FreeRADIUS.

---

## Limitaciones conocidas (aceptadas para el laboratorio)

| Limitación | Por qué se acepta aquí | Qué se haría en producción |
|---|---|---|
| Contraseña de admin de LDAP `admin` en `docker-compose.yml` y `freeradius/config/ldap`, y LDAP sin TLS | LDAP no publica ningún puerto (no tiene `ports:`): solo es accesible dentro de la red Docker local, y contiene dos usuarios de prueba | Contraseña en un gestor de secretos o en un `.env` fuera de git, y LDAPS (LDAP sobre TLS) |
| Contraseña de prueba `password123` del usuario `prueba-ttls` (`authorize` y `clients/ttls/eap-ttls.conf`) | Es una cuenta ficticia que solo existe para la demo de EAP-TTLS/PAP | Usuarios en LDAP con contraseñas cifradas, nunca en ficheros del repo |
| Secreto compartido RADIUS `T1_RADIUS_SECRET` en `clients.conf` | Solo protege el tráfico entre `eapol_test` y FreeRADIUS dentro del mismo contenedor | Un secreto largo y distinto por cada switch o punto de acceso |
| Todos los certificados permiten `serverAuth` **y** `clientAuth` (`step/templates/lab.tpl`) | Mitigado con `domain_suffix_match` en los clientes y `check_cert_cn` en el servidor | Plantillas separadas: servidores solo `serverAuth`, clientes solo `clientAuth` |
| MAB usa la MAC como usuario y contraseña | Es como funciona MAB: los dispositivos sin 802.1X no pueden hacer otra cosa | La MAC es pública y se falsifica con un comando: VLAN restringida para MAB, MAB solo en puertos concretos, y *profiling* del dispositivo |
| Las claves de la CA antigua siguen en el historial de git | Esa CA está retirada: nadie confía en ella | Ninguna clave privada en git desde el principio |


## Auditoría (informes `INFORME-AUDITORIA.md` y `AUDITORIA-PENTEST-final-seguro.md`)

Dos informes de pentesting generados con OpenCode: el primero sobre el montaje
anterior y el segundo sobre esta rama. Estado de cada hallazgo:

| ID | Hallazgo | Estado | Cómo / por qué |
|---|---|---|---|
| H-1 | Suplantación de identidad con un certificado ajeno | ✅ Corregido | `check_cert_cn` (paso 7a). Prueba en `demo.sh`: `suplantacion-identidad` → REJECT |
| H-2 | Certificado válido aceptado aunque el usuario no esté en LDAP | ✅ Corregido | `post-auth` rechaza por defecto si la identidad no está en `empleados` ni `admins`. Prueba en `demo.sh`: `usuario-no-ldap` → REJECT |
| H-3 | EAP-TTLS/PAP permite entrar sin certificado | Aceptado | Es intencionado: es la comparación del nivel de excelencia. En producción se deshabilitaría o iría a una VLAN aparte |
| H-4 | MAB no valida `Calling-Station-Id` | ⚠️ Mitigado parcialmente | Se rechaza si `Calling-Station-Id` ≠ `User-Name` (prueba en `demo.sh`). **No impide falsificar la MAC:** en una red real el switch rellena ambos con la MAC de la trama, y un atacante que la falsifica cambia los dos. Ver "Limitaciones conocidas" |
| H-5 | Una CRL caducada bloquea a todos | Mitigado | `issue-certs.sh` y `demo.sh` instalan una CRL nueva cada vez. En producción: refresco automático (cron) y monitorizar `nextUpdate` |
| H-6 | API de la CA y RADIUS publicados en todas las interfaces | ✅ Corregido | Puertos publicados solo en `127.0.0.1` en `docker-compose.yml` |
| H-7 | EKUs mezclados (`serverAuth` + `clientAuth`) | Aceptado | Mitigado por `check_cert_cn` y `domain_suffix_match`. Ver "Limitaciones conocidas" |
| H-8 | Endurecimiento RADIUS (secreto, `-X`, Message-Authenticator) | Aceptado | Ver "Limitaciones conocidas" |
| H-9 | LDAP sin TLS y contraseña `admin` | Aceptado | Ver "Limitaciones conocidas" |
| H-10 | Pruebas poco fiables | ✅ Corregido | Eliminados `test-all.sh` y `diagnostico.sh`; `demo.sh` compara cada resultado con el esperado |
| N-1 | En Linux, FreeRADIUS (usuario `freerad`) no podía leer la clave del servidor | ✅ Corregido | `issue-certs.sh` deja los ficheros de `freeradius/certs/` en modo `644`. En macOS no se veía porque Docker Desktop gestiona los permisos de otra forma |

### Observación: Access-Reject con EAP-Success dentro

Al añadir la prueba de H-2 apareció un comportamiento sutil. Con `usuario-no-ldap`,
el handshake TLS **termina bien** (certificado válido, CN correcto), así que el módulo
`eap` prepara un **EAP-Success**. Después, `post-auth` consulta LDAP, no encuentra
grupo y cambia la respuesta RADIUS a **Access-Reject**. El cliente recibe:

```
RADIUS message: code=3 (Access-Reject)
EAP-Message: 03da0004            ← código 03 = EAP-Success
MPPE keys OK: 0  mismatch: 1     ← sin claves de cifrado
FAILURE
```

**El acceso se deniega igualmente:** el switch decide por el código RADIUS
(Access-Reject), no por el paquete EAP de dentro, y sin claves no hay conexión
cifrada. Pero el cliente recibe mensajes contradictorios. Por eso `demo.sh` ya no
busca la palabra `SUCCESS` en cualquier parte de la salida, sino que comprueba que
no hubo `Access-Accept` y que el veredicto final es `FAILURE`.

### Por qué no se corrigió todo

Un informe automático propone arreglos que hay que **evaluar**, no aplicar sin más:

- **H-3** romperia la comparación EAP-TLS vs EAP-TTLS/PAP, que es un objetivo del trabajo.
- **H-4:** el arreglo propuesto parece correcto pero no resuelve la amenaza real
  (falsificar la MAC), y en switches reales podría rechazar dispositivos legítimos,
  porque muchos envían `User-Name` como `aabbccddeeff` y `Calling-Station-Id` como
  `AA-BB-CC-DD-EE-FF`.
- **H-8:** `require_message_authenticator = yes` protege contra **BlastRADIUS**
  (CVE-2024-3596). No se activa porque no se ha comprobado que `radclient` envíe
  ese atributo en las pruebas MAB; en producción sería obligatorio.
