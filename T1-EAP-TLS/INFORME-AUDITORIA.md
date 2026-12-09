# Informe de auditoría y pentesting

**Proyecto:** T1 · Autenticación de red con certificados (EAP-TLS)  
**Escenario:** Ibertex Logística (empresa ficticia)  
**Autoridad de referencia:** FreeRADIUS + step-ca + OpenLDAP sobre Docker Compose  
**Fecha del informe:** 9 de diciembre de 2026  
**Ámbito:** Revisión de la documentación (HTML/Markdown) y de la configuración, más pentesting activo en el laboratorio en ejecución.

---

## 1. Resumen ejecutivo

La prueba de concepto implementa correctamente el flujo básico de EAP-TLS: el certificado válido se acepta, y los certificados revocado, caducado y ausente se rechazan. Sin embargo, la auditoría activa ha encontrado **fallos que rompen el modelo de seguridad que la PoC quiere demostrar**, no solo detalles de endurecimiento:

- Un cliente con un certificado válido puede **suplantar la identidad de otro usuario** y obtener la VLAN de administrador.
- Un certificado válido **concede acceso aunque la identidad no exista en LDAP**, porque no hay rechazo por defecto cuando no hay grupo.
- El método **EAP-TTLS/PAP permite entrar sin certificado**, contradiciendo el objetivo de "solo dispositivos con certificado".
- El **MAB no valida la estación** (`Calling-Station-Id`), por lo que basta conocer una MAC autorizada.
- La **CRL caducada deja inoperativa toda la autenticación** hasta que se refresca manualmente.

Los tres primeros son los más relevantes: afectan directamente a lo que la PoC pretende demostrar (autenticación y autorización por certificado).

> **Riesgo aceptado por el propietario:** la presencia de claves privadas, contraseñas y secretos en el repositorio Git se considera aceptable por tratarse de una PoC académica. Por eso **no se trata como hallazgo** en este informe, aunque se recomienda no reutilizar ninguno de esos materiales fuera del laboratorio.

---

## 2. Alcance y metodología

### 2.1 Elementos revisados

- `README.md`
- `T1-EAP-TLS/DOCUMENTACION.md`
- `T1-EAP-TLS-documentacion.html`
- `T1-EAP-TLS/docker-compose.yml`
- `T1-EAP-TLS/freeradius/config/{clients.conf,eap,ldap,default,authorize}`
- `T1-EAP-TLS/ldap/init.ldif`
- `T1-EAP-TLS/pki/config/{ca.json,defaults.json}` y `pki/templates/lab.tpl`
- `T1-EAP-TLS/clients/*/eap-*.conf`
- `T1-EAP-TLS/scripts/*.sh`

### 2.2 Pruebas dinámicas ejecutadas

- `eapol_test` contra `127.0.0.1:1812` para los perfiles válido, administrador, revocado, caducado, sin certificado y TTLS.
- `radclient` para el flujo MAB (MAC autorizada y no autorizada).
- `openssl` para inspección de certificados, CRL y verificación de material criptográfico.
- `curl` y `ss` para comprobar exposición de servicios.
- Forja de un certificado de cliente con la clave intermedia presente en el entorno, para medir el impacto de una CA comprometida.

### 2.3 Estado del entorno durante las pruebas

Los tres contenedores estaban en ejecución (`step-ca`, `freeradius`, `ldap`). FreeRADIUS es la versión 3.2.5. Se ejecutó `scripts/refresh-crl.sh` porque la CRL inicial estaba caducada; esto es, en sí mismo, evidencia del hallazgo H-5.

---

## 3. Tabla resumen de hallazgos

| ID | Hallazgo | Severidad | Afecta a la PoC |
|----|----------|-----------|-----------------|
| H-1 | La identidad EAP no se vincula al CN del certificado: suplantación de rol | Crítica | Sí |
| H-2 | Un certificado válido autentica aunque la identidad no exista en LDAP | Crítica | Sí |
| H-3 | EAP-TTLS/PAP permite acceso sin certificado de cliente | Alta | Sí |
| H-4 | MAB no valida `Calling-Station-Id`; suplantación de MAC | Alta | Sí |
| H-5 | CRL caducada inutiliza toda la autenticación (refresco manual, validez 1 h) | Alta | Sí |
| H-6 | API de la CA publicada y provisioner accesible desde el host | Media | Parcial |
| H-7 | EKUs combinados (`serverAuth` + `clientAuth`) en todos los certificados | Media | Parcial |
| H-8 | Endurecimiento RADIUS insuficiente (secreto único, sin `require_message_authenticator`, `-X`) | Media | No |
| H-9 | LDAP en claro (389) y credenciales débiles | Media | No |
| H-10 | Pruebas y automatización poco fiables (`test-all.sh`, espera de contenedores, documentación) | Baja | Parcial |

---

## 4. Hallazgos detallados

### H-1 · La identidad EAP no se vincula al CN del certificado (suplantación de rol)

**Severidad:** Crítica  
**Componente:** `freeradius/config/default` (post-auth) + `freeradius/config/ldap`  
**Afecta directamente a la PoC:** sí

#### Descripción

La política `verify_tls_client_common_name` está comentada en la configuración del servidor virtual `default`. Además, la autorización LDAP se resuelve con el `User-Name` que envía el suplicante (identidad EAP externa), no con el `TLS-Client-Cert-Common-Name`.

En consecuencia, un dispositivo con un certificado legítimo puede declarar en el EAP-Response/Identity cualquier nombre de usuario y FreeRADIUS lo usará para consultar LDAP y asignar la VLAN correspondiente.

#### Evidencia

Con el certificado de `equipo-01` pero cambiando solo la identidad:

```bash
sed 's/identity="equipo-01"/identity="equipo-admin"/' clients/valid/eap-tls.conf > /tmp/spoof-admin.conf
eapol_test -c /tmp/spoof-admin.conf -a 127.0.0.1 -p 1812 -s T1_RADIUS_SECRET
```

Resultado:

```text
RADIUS message: code=2 (Access-Accept)
Attribute 81 (Tunnel-Private-Group-Id) length=4
   Value: 3230            # "20" en ASCII
EAP: EAP entering state SUCCESS
SUCCESS
```

Es decir, el certificado de empleado obtiene la **VLAN 20 (administradores)**.

#### Impacto

Escalada de privilegios vertical: cualquier titular de un certificado válido puede reclamar el rol de administrador. La PoC demuestra asignación de VLAN por grupo, pero esa asignación es trivialmente evitable.

#### Remediación

1. Activar la comprobación de que la identidad EAP coincide con el certificado. En FreeRADIUS 3.2.5:

   ```conf
   verify_tls_client_common_name
   ```

   (o una política equivalente que compare `User-Name` con `TLS-Client-Cert-Common-Name`).

2. Mejor aún, no autorizar por el `User-Name` externo: derivar la identidad del certificado en `post-auth`:

   ```conf
   if (&EAP-Message && &TLS-Client-Cert-Common-Name) {
       update request {
           &Stripped-User-Name := &TLS-Client-Cert-Common-Name
       }
   }
   ```

3. Rechazar si el `User-Name` no coincide con el CN/SAN del certificado.

---

### H-2 · Un certificado válido autentica aunque la identidad no exista en LDAP

**Severidad:** Crítica  
**Componente:** `freeradius/config/default` (post-auth)  
**Afecta directamente a la PoC:** sí

#### Descripción

La sección `post-auth` únicamente **añade** atributos de VLAN cuando `LDAP-Group` coincide con `empleados` o `admins`. Si no coincide con ningún grupo, no se rechaza la petición: el flujo continúa y termina en `Access-Accept` sin VLAN.

#### Evidencia

```bash
sed 's/identity="equipo-01"/identity="intruso"/' clients/valid/eap-tls.conf > /tmp/spoof-intruso.conf
eapol_test -c /tmp/spoof-intruso.conf -a 127.0.0.1 -p 1812 -s T1_RADIUS_SECRET
```

Log de FreeRADIUS:

```text
if (LDAP-Group == "empleados")  -> FALSE
if (LDAP-Group == "admins")     -> FALSE
Sent Access-Accept ... User-Name = "intruso"
```

#### Impacto

El control de autorización basado en LDAP no actúa como puerta de entrada: solo decora la respuesta. En una red real, un `Access-Accept` sin VLAN suele suponer acceso a una VLAN por defecto, por lo que un certificado válido garantiza conectividad aunque el usuario no esté dado de alta. Esto contradice el modelo de "solo dispositivos autorizados".

#### Remediación

Rechazar por defecto cuando no haya correspondencia. Ejemplo:

```conf
post-auth {
    if (LDAP-Group == "empleados") {
        update reply {
            Tunnel-Type := VLAN
            Tunnel-Medium-Type := IEEE-802
            Tunnel-Private-Group-Id := "10"
        }
    }
    elsif (LDAP-Group == "admins") {
        update reply {
            Tunnel-Type := VLAN
            Tunnel-Medium-Type := IEEE-802
            Tunnel-Private-Group-Id := "20"
        }
    }
    else {
        update control {
            &Auth-Type := Reject
        }
    }
}
```

Y verificar explícitamente que el usuario LDAP existe antes de aceptar.

---

### H-3 · EAP-TTLS/PAP permite acceso sin certificado de cliente

**Severidad:** Alta  
**Componente:** `freeradius/config/eap`, `freeradius/config/authorize`, `clients/ttls/eap-ttls.conf`  
**Afecta directamente a la PoC:** sí

#### Descripción

Se ha habilitado el bloque `ttls` con `default_eap_type = pap` y se ha creado el usuario `prueba-ttls` con contraseña en claro en el fichero de autorización. Esto permite autenticarse con usuario y contraseña **sin presentar certificado de cliente**, que es precisamente el mecanismo que el proyecto dice eliminar.

#### Evidencia

```bash
eapol_test -c clients/ttls/eap-ttls.conf -a 127.0.0.1 -p 1812 -s T1_RADIUS_SECRET
# RADIUS message: code=2 (Access-Accept) / SUCCESS

sed 's/password="password123"/password="malapass"/' clients/ttls/eap-ttls.conf > /tmp/ttls-bad.conf
eapol_test -c /tmp/ttls-bad.conf -a 127.0.0.1 -p 1812 -s T1_RADIUS_SECRET
# RADIUS message: code=3 (Access-Reject) / FAILURE
```

El método funciona y demuestra que un usuario con contraseña entra sin certificado.

#### Impacto

Regresión de seguridad respecto al objetivo del proyecto. Aunque la parte de "excelencia" busca comparar TTLS/PAP con EAP-TLS, si ese perfil permanece activo en la configuración principal, la red deja de exigir certificados. La comparación es válida como demostración aislada, no como método habilitado en el mismo servidor que se presenta como "solo certificados".

#### Remediación

- Mantener EAP-TTLS/PAP en un perfil/`virtual_server` de laboratorio separado y no habilitado en el escenario EAP-TLS.
- O condicionar TTLS a un `client`/puerto/realm concreto usado solo para la comparación.
- Documentar de forma explícita que el escenario seguro es EAP-TLS y que TTLS/PAP es únicamente una prueba comparativa.

---

### H-4 · MAB no valida la estación: suplantación de MAC

**Severidad:** Alta  
**Componente:** `freeradius/config/authorize`, `scripts/demo.sh`  
**Afecta directamente a la PoC:** sí

#### Descripción

La autorización MAB se hace por `User-Name` contra el fichero `mods-config/files/authorize`, con contraseña igual a la propia MAC. El atributo `Calling-Station-Id` que enviaría el switch no se comprueba en ningún punto.

#### Evidencia

```bash
echo 'User-Name = "AA-BB-CC-DD-EE-FF", User-Password = "AA-BB-CC-DD-EE-FF", Calling-Station-Id = "11-22-33-44-55-66"' \
  | radclient -x 127.0.0.1:1812 auth T1_RADIUS_SECRET
```

Resultado:

```text
Received Access-Accept Id 161 from 127.0.0.1:1812
Tunnel-Private-Group-Id:0 = "30"
```

Se ha autenticado con una `Calling-Station-Id` distinta de la MAC autorizada.

#### Impacto

El MAB no aporta ninguna garantía adicional sobre "conocer la MAC". Cualquiera puede presentar la MAC de la impresora y obtener VLAN 30. En la PoC se presenta como mecanismo de autorización para dispositivos sin 802.1X, pero tal como está implementado no valida el dispositivo real.

#### Remediación

- Si se simula un switch real, validar `Calling-Station-Id` contra la MAC autorizada:

  ```conf
  if (&User-Name != &Calling-Station-Id) {
      reject
  }
  ```

- Mantener el MAB como mecanismo de respaldo de bajo privilegio (VLAN restringida) y no como frontera de seguridad.
- Documentar que MAB es inherentemente débil y que la PoC solo demuestra el flujo, no una garantía fuerte.

---

### H-5 · CRL caducada inutiliza toda la autenticación

**Severidad:** Alta (operativa, afecta a la reproducibilidad)  
**Componente:** `freeradius/config/eap`, `scripts/refresh-crl.sh`, `pki/config/ca.json`  
**Afecta directamente a la PoC:** sí

#### Descripción

`check_crl = yes` hace que FreeRADIUS rechace **todo** certificado si no hay una CRL válida y vigente. La CRL de step-ca tiene `cacheDuration: 1h` (ventana de validez corta) y el refresco es manual mediante `refresh-crl.sh`, que además reinicia FreeRADIUS. No hay tarea programada ni monitorización de `nextUpdate`.

#### Evidencia

Con la CRL del 8 de diciembre (caducada el 8 a las 19:41) y certificados de cliente válidos:

```text
eapol_test -c clients/valid/eap-tls.conf ...
# RADIUS message: code=3 (Access-Reject) / FAILURE
```

Tras ejecutar `./scripts/refresh-crl.sh`:

```text
issuer=O=EMPRESA-CA, CN=EMPRESA-CA Intermediate CA
lastUpdate=Dec  9 10:13:45 2026 GMT
nextUpdate=Dec  9 11:13:45 2026 GMT

eapol_test -c clients/valid/eap-tls.conf ...
# RADIUS message: code=2 (Access-Accept) / SUCCESS
```

#### Impacto

La demostración falla de forma no determinista si no se refresca la CRL justo antes. Un evaluador que ejecute las pruebas sin lanzar `refresh-crl.sh` verá rechazos incluso con certificados válidos. Además, en producción una CRL caducada provoca una caída total de autenticación (fail-closed), lo cual es correcto en seguridad pero grave en disponibilidad.

#### Remediación

- Automatizar el refresco (cron/systemd timer) con margen antes de `nextUpdate`.
- Aumentar `cacheDuration` de la CRL si el laboratorio lo permite.
- Monitorizar `lastUpdate`/`nextUpdate` y alertar.
- Valorar OCSP o certificados de muy corta duración con renovación automática.
- En el script de demo, refrescar la CRL de forma explícita y comprobar que está vigente antes de las pruebas.

---

### H-6 · API de la CA publicada y provisioner accesible desde el host

**Severidad:** Media  
**Componente:** `docker-compose.yml`  
**Afecta parcialmente a la PoC:** sí, en cuanto a superficie de emisión de certificados

#### Descripción

`step-ca` publica los puertos `9000` y `9001` en `0.0.0.0` (IPv4 e IPv6). La API de la CA es alcanzable desde el host y desde cualquier interfaz:

```text
tcp LISTEN 0.0.0.0:9000
tcp LISTEN 0.0.0.0:9001
curl -sk https://127.0.0.1:9000/health -> {"status":"ok"}
curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:9001/1.0/crl -> 200
```

El provisioner `admin` usa la contraseña del laboratorio, y el servicio está pensado para emitir certificados. Si el host está en una red compartida, la CA queda expuesta.

#### Impacto

Cualquiera que alcance el host puede interactuar con la CA (emitir certificados, consultar la CRL). En una PoC local el riesgo es menor, pero rompe el aislamiento esperado del laboratorio.

#### Remediación

- Publicar los puertos solo en loopback:

  ```yaml
  ports:
    - "127.0.0.1:9000:9000"
    - "127.0.0.1:9001:9001"
  ```

- O no publicarlos y acceder solo desde la red `lab` (los clientes de prueba que corren en el host necesitarían el puerto 9001 para la CRL).
- Restringir el provisioner y separar el de emisión del de administración.

---

### H-7 · EKUs combinados (`serverAuth` + `clientAuth`)

**Severidad:** Media  
**Componente:** `pki/templates/lab.tpl`  
**Afecta parcialmente a la PoC:** sí, en cuanto a separación de roles

#### Descripción

La plantilla emite todos los certificados con:

```json
"extKeyUsage": ["serverAuth", "clientAuth"]
```

El mismo certificado sirve como cliente y como servidor. La documentación ya lo señala como simplificación del mínimo, pero tiene consecuencias: un certificado de cliente comprometido puede presentarse como servidor (por ejemplo, para intentar un MITM de TLS), y el certificado del servidor RADIUS también es válido como certificado de cliente.

#### Impacto

No rompe el flujo básico, pero debilita la separación de roles y amplía el impacto de la filtración de cualquier clave.

#### Remediación

- Plantilla y provisioner separados: `clientAuth` solo para clientes, `serverAuth` solo para el servidor RADIUS.
- Validar el EKU esperado en el servidor (cliente) y en el suplicante (servidor).

---

### H-8 · Endurecimiento RADIUS insuficiente

**Severidad:** Media  
**Componente:** `freeradius/config/clients.conf`, `freeradius/Dockerfile`, `docker-compose.yml`  
**Afecta a la PoC:** no directamente, pero es relevante en un proyecto de seguridad de red

#### Descripción

- Secreto RADIUS único `T1_RADIUS_SECRET` para todos los clientes, repetido en configuración, scripts y documentación.
- No se configura `require_message_authenticator = yes` ni `limit_proxy_state`.
- FreeRADIUS se arranca en modo depuración (`CMD ["freeradius", "-X"]`) y como root, lo que registra atributos sensibles y no es apto fuera del laboratorio.
- Los puertos `1812/1813` se publican en `0.0.0.0`.

#### Impacto

En la PoC el impacto es limitado porque los clientes RADIUS están restringidos por IP. Aun así, un secreto compartido y público permite forjar peticiones desde un cliente autorizado y facilita ataques de tipo BlastRADIUS si el entorno no aplica las mitigaciones explícitas (la versión 3.2.5 está parcheada, pero conviene declararlo).

#### Remediación

- Secretos fuertes y distintos por cliente.
- `require_message_authenticator = yes` en `clients.conf`.
- Publicar `1812/1813` solo en loopback o en la red interna.
- Ejecutar FreeRADIUS sin `-X` y con usuario no privilegiado.

---

### H-9 · LDAP en claro y credenciales débiles

**Severidad:** Media  
**Componente:** `docker-compose.yml`, `freeradius/config/ldap`  
**Afecta a la PoC:** no directamente

#### Descripción

`LDAP_TLS=false`, comunicación por el puerto 389 y bind con `cn=admin` / `admin`. La documentación reconoce que LDAP no usa TLS en el laboratorio.

#### Impacto

Dentro de la red Docker el tráfico es interceptable por otro contenedor comprometido. La cuenta de bind es la administrativa, no una cuenta de solo lectura.

#### Remediación

- LDAPS (636) o StartTLS.
- Cuenta de servicio de solo lectura para FreeRADIUS.
- Contraseña fuerte y no reutilizada.

---

### H-10 · Pruebas y automatización poco fiables

**Severidad:** Baja  
**Componente:** `scripts/test-all.sh`, `scripts/demo.sh`, documentación  
**Afecta parcialmente a la PoC:** sí, en la confianza de los resultados

#### Descripción

- `test-all.sh` ejecuta las pruebas pero **no compara** el resultado con el esperado: solo imprime `SUCCESS`/`FAILURE`. Un cambio de comportamiento no haría fallar el script.
- `demo.sh` sí compara, lo cual es correcto, pero `wait_container` solo comprueba `running`, no `healthy`, lo que puede provocar carreras.
- El README no menciona el perfil `clients/ttls`, mientras que `DOCUMENTACION.md` (sección 9) marca LDAP/VLAN/MAB como "pendiente" cuando ya están implementados.
- Hay ficheros `.backup` y artefactos de estado versionados.

#### Impacto

Puede dar falsa confianza sobre el estado del laboratorio y dificultar la reproducción por parte del evaluador.

#### Remediación

- Hacer que `test-all.sh` valide `expected` vs `actual` y devuelva código de error si no coincide.
- Esperar a estado `healthy` o a que el puerto esté disponible.
- Unificar README y documentación con el estado real.
- Limpiar backups y artefactos.

---

## 5. Controles que funcionan correctamente

- Certificado válido: `Access-Accept` y VLAN correcta (10/20) cuando la identidad coincide.
- Certificado revocado: `Access-Reject` tras refrescar la CRL.
- Certificado caducado: `Access-Reject`.
- Cliente sin certificado: `Access-Reject`.
- EAP-TLS exige certificado de cliente (por defecto en el módulo EAP).
- `tls_min_version = "1.2"` y `filter_username` activos.
- `check_crl = yes` falla en cerrado (correcto en seguridad).
- `generateOnRevoke: true` hace que la revocación se refleje en la CRL.

---

## 6. Prioridad de corrección (orientada a la PoC)

1. **H-1** · Vincular identidad EAP y CN del certificado; evitar la suplantación de administrador.
2. **H-2** · Rechazar por defecto si la identidad no existe en LDAP o no tiene grupo.
3. **H-3** · Sacar EAP-TTLS/PAP del escenario principal o aislarlo como demostración.
4. **H-4** · Validar `Calling-Station-Id` en MAB o degradarlo a acceso restringido.
5. **H-5** · Automatizar y verificar la vigencia de la CRL antes de las pruebas.
6. **H-6/H-7** · Restringir la exposición de la CA y separar EKUs.
7. **H-8/H-9** · Endurecer RADIUS y LDAP (medidas de laboratorio avanzado).
8. **H-10** · Hacer que las pruebas fallen de verdad y alinear la documentación.

---

## 7. Anexo · Comandos de reproducción

```bash
# Línea base
eapol_test -c clients/valid/eap-tls.conf -a 127.0.0.1 -p 1812 -s T1_RADIUS_SECRET

# H-1: suplantación de identidad con certificado de empleado
sed 's/identity="equipo-01"/identity="equipo-admin"/' clients/valid/eap-tls.conf > /tmp/spoof-admin.conf
eapol_test -c /tmp/spoof-admin.conf -a 127.0.0.1 -p 1812 -s T1_RADIUS_SECRET

# H-2: certificado válido con identidad inexistente en LDAP
sed 's/identity="equipo-01"/identity="intruso"/' clients/valid/eap-tls.conf > /tmp/spoof-intruso.conf
eapol_test -c /tmp/spoof-intruso.conf -a 127.0.0.1 -p 1812 -s T1_RADIUS_SECRET

# H-3: acceso sin certificado mediante TTLS/PAP
eapol_test -c clients/ttls/eap-ttls.conf -a 127.0.0.1 -p 1812 -s T1_RADIUS_SECRET

# H-4: MAB con Calling-Station-Id distinta de la MAC autorizada
echo 'User-Name = "AA-BB-CC-DD-EE-FF", User-Password = "AA-BB-CC-DD-EE-FF", Calling-Station-Id = "11-22-33-44-55-66"' \
  | radclient -x 127.0.0.1:1812 auth T1_RADIUS_SECRET

# H-5: vigencia de la CRL
openssl crl -in freeradius/certs/crl/ca.crl.pem -noout -lastupdate -nextupdate
./scripts/refresh-crl.sh

# H-6: exposición de la CA
ss -lntup | grep -E ':(9000|9001|1812|1813)\b'
curl -sk https://127.0.0.1:9000/health
```

---

**Conclusión:** la PoC demuestra el flujo EAP-TLS y la integración con LDAP y VLAN, pero los hallazgos H-1 y H-2 permiten que un certificado válido obtenga privilegios que no le corresponden, y H-3 introduce un método sin certificado. Corregir esos tres puntos es lo que convierte la demostración en una PoC de autenticación por certificado coherente con el objetivo planteado.
