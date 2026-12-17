// Memoria final del T1. Copia de trabajo de memoria.typ.
#set page(
  paper: "a4",
  margin: (x: 2.2cm, y: 2.2cm),
  numbering: "1",
  number-align: right,
  header: context {
    if counter(page).get().first() > 1 [
      #set text(size: 8.5pt, fill: luma(120), style: "italic")
      Autenticación de red con certificados #h(1fr) Máster Ciberseguridad
      #line(length: 100%, stroke: 0.4pt + luma(180))
    ]
  }
)

#set text(font: "Libertinus Serif", size: 10.5pt, lang: "es", fill: luma(25))
#set par(justify: true, leading: 0.63em, spacing: 0.85em, first-line-indent: 1em)
#set heading(numbering: "1.1.")
#show heading: it => {
  set text(font: "Libertinus Serif", weight: "bold", fill: luma(10))
  v(1.0em, weak: true)
  it
  v(0.45em, weak: true)
}
#show table: set text(size: 8.6pt)
#show table: set par(leading: 0.55em, first-line-indent: 0pt)
#show raw.where(block: true): it => {
  set text(font: "DejaVu Sans Mono", size: 8.1pt)
  block(
    fill: luma(246),
    stroke: 0.5pt + luma(198),
    radius: 3pt,
    inset: 7pt,
    width: 100%,
    breakable: true,
    it
  )
}
#show figure.caption: set text(size: 8.8pt, style: "italic")
#show figure: set block(breakable: false)

#let comp(t, s, fill: rgb("#eef4ff")) = block(
  width: 100%,
  inset: (x: 5pt, y: 5pt),
  radius: 4pt,
  stroke: 0.55pt + rgb("#64748b"),
  fill: fill,
  align(center)[
    #text(size: 9pt, weight: "bold")[#t] \
    #text(size: 7.8pt)[#s]
  ]
)
#let arrow = text(size: 15pt, fill: rgb("#334155"))[→]
#let downarrow = text(size: 15pt, fill: rgb("#334155"))[↓]

// ---------------------------------------------------------------------------
// PORTADA Y RESUMEN
// ---------------------------------------------------------------------------
#align(center)[
  #v(0.5em)
  #text(size: 19pt, weight: "bold")[Autenticación de red con certificados (EAP-TLS)]
  #v(0.5em)
  #text(size: 11pt, style: "italic")[
    Memoria del T1 · Ibertex Logística \
    #text(size: 9.5pt, fill: luma(95))[Pablo Cano Navajas, Alberto Fraile Infantes, Santiago Alzate Echeverry]
  ]
  #v(0.3em)
  #text(size: 9.5pt, fill: luma(95))[Máster Ciberseguridad — #datetime.today().display("[day]/[month]/[year]")]
]

#v(0.8em)
#pad(x: 1.0cm)[
  #set text(size: 9.2pt)
  #set par(first-line-indent: 0pt)
  *Resumen:* El trabajo sustituye el acceso a red basado en usuario y contraseña por una
  autenticación mutua con certificados (EAP-TLS) sobre FreeRADIUS, con una PKI propia
  (step-ca), autorización por grupos en OpenLDAP, asignación dinámica de VLAN y un mecanismo
  MAB para dispositivos sin suplicante 802.1X. Se comparan EAP-TTLS/PAP y EAP-TLS a partir de
  capturas reales de Wireshark, se analiza el papel —y las limitaciones— de FreeRADIUS frente
  a un switch real y se documenta cómo la revisión del primer prototipo mediante pentesting
  asistido por un agente de código permitió localizar y corregir vulnerabilidades relevantes.
]

#v(0.5em)
#[
  #set text(size: 9pt)
  #set par(leading: 0.45em, spacing: 0.35em)
  #outline(title: [Índice], depth: 2, indent: 1.1em)
]
#pagebreak(weak: true)

// ---------------------------------------------------------------------------
= Introducción

== Contexto y motivación

El escenario de partida es la empresa ficticia *Ibertex Logística*. Un atacante consiguió
entrar en la red interna conectando un equipo a una toma de red que estaba libre. El fallo no
estaba en el cortafuegos perimetral ni en Internet, sino en el propio acceso físico: cualquier
dispositivo conectado a un puerto activo obtenía conectividad sin demostrar antes que estaba
autorizado.

La práctica anterior ya utilizaba FreeRADIUS, pero autenticaba con usuario y contraseña. Ese
modelo sigue teniendo un punto débil evidente: una credencial puede robarse, compartirse,
reutilizarse desde otro equipo o caer en un ataque de phishing. La solución que se plantea en
este trabajo cambia el factor principal de autenticación: en lugar de algo que el usuario
*sabe* (una contraseña), se exige algo que el dispositivo *posee* y puede demostrar
criptográficamente, un certificado emitido por la PKI de la organización y la clave privada
asociada.

El objetivo principal es que FreeRADIUS solo conceda acceso a dispositivos con un certificado
válido, no caducado y no revocado, emitido por la CA de Ibertex. Sobre esa base se añaden dos
capacidades: autorización por grupos mediante LDAP —con VLAN distinta para empleados y
administradores— y un acceso controlado mediante MAB para dispositivos que no pueden ejecutar
EAP-TLS, como una impresora.

== Objetivos y alcance

El trabajo se organizó en los tres niveles propuestos:

- *Mínimo:* crear una PKI propia con step-ca, configurar FreeRADIUS con EAP-TLS y comprobar
  con `eapol_test` que un certificado válido entra mientras uno revocado, caducado o ausente
  no entra.
- *Ampliación:* llevar usuarios y grupos a OpenLDAP, devolver una VLAN distinta según el grupo
  y simular con `radclient` el acceso de una impresora sin certificado mediante MAB.
- *Excelencia:* capturar con Wireshark una autenticación EAP-TTLS/PAP y otra EAP-TLS,
  comparar ambos métodos y explicar qué se gana en seguridad.

Los tres niveles se implementaron. La comparación EAP-TTLS/PAP frente a EAP-TLS no es un
añadido teórico: se habilitó EAP-TTLS/PAP en el laboratorio, se autenticó al usuario
`prueba-ttls` y se capturó el tráfico real en la interfaz de loopback. Del mismo modo, MAB se
probó con una MAC autorizada y otra desconocida.

// ---------------------------------------------------------------------------
= Arquitectura y esquema de red

== Componentes y direccionamiento

El laboratorio se ejecuta en una única máquina Linux mediante Docker Compose. Los contenedores
comparten una red bridge llamada `lab`, con subred `172.30.0.0/24`. La @fig:red resume el
esquema. Las direcciones fijas facilitan la reproducibilidad y permiten que FreeRADIUS y LDAP
se localicen por nombre de servicio dentro de la red Docker.

#figure(
  grid(
    columns: (1fr, 0.22fr, 1.25fr, 0.22fr, 1fr),
    align: center + horizon,
    gutter: 4pt,
    [], [], comp("step-ca", "PKI · 172.30.0.10"), [], [],
    [], [], downarrow, [], [],
    comp("eapol_test / radclient", "suplicante y NAS simulados", fill: rgb("#f1f5f9")),
    arrow,
    comp("FreeRADIUS", "RADIUS · 172.30.0.20", fill: rgb("#e8f7ee")),
    arrow,
    comp("OpenLDAP", "directorio · 172.30.0.30", fill: rgb("#fff4e6")),
  ),
  caption: [
    Esquema de red virtualizado. La flecha vertical representa la confianza en la CA
    (emisión y CRL); las horizontales, el flujo RADIUS y la consulta LDAP. En la rama
    `final-seguro`, `eapol_test` y `radclient` se ejecutan dentro del contenedor de
    FreeRADIUS para que el laboratorio sea portable.
  ],
) <fig:red>

#table(
  columns: (auto, 1fr, 1.25fr, auto),
  table.header([*Componente*], [*Dirección*], [*Función*], [*Puerto*]),
  [step-ca], [`172.30.0.10` / alias `ca`], [CA raíz e intermedia; API y CRL], [`9000`, `9001`],
  [FreeRADIUS], [`172.30.0.20`], [Autenticación EAP-TLS, EAP-TTLS/PAP y MAB], [`1812/udp`, `1813/udp`],
  [OpenLDAP], [`172.30.0.30`], [Usuarios y grupos para autorización], [`389/tcp`],
  [Equipo anfitrión], [gateway Docker `172.30.0.1`], [Publica servicios y ejecuta Docker Compose], [—],
)

Los puertos publicados se enlazan solo a `127.0.0.1`: la API de la CA en `9000`, la CRL en
`9001` y RADIUS en `1812/1813`. LDAP no publica ningún puerto, de modo que solo es accesible
desde la red Docker. Esta decisión se tomó después de la auditoría: en el primer prototipo los
puertos se publicaban en `0.0.0.0`, lo que exponía la CA y RADIUS a cualquier interfaz del
anfitrión.

== Flujo de una autenticación

El flujo simplificado es el siguiente:

1. El suplicante (o `eapol_test`, que lo simula) inicia EAP y envía una identidad.
2. FreeRADIUS responde con un reto EAP y se negocia EAP-TLS.
3. El servidor presenta su certificado `radius.lab`; el cliente valida la cadena y el nombre.
4. FreeRADIUS solicita el certificado del cliente y comprueba firma, fechas y CRL.
5. Si el certificado es válido, FreeRADIUS consulta LDAP para obtener el grupo.
6. Según el grupo, devuelve `Access-Accept` con los atributos `Tunnel-Type`,
   `Tunnel-Medium-Type` y `Tunnel-Private-Group-Id`; si no hay grupo autorizado, rechaza.
7. El switch —en una red real— aplicaría la VLAN indicada. En el laboratorio no hay switch:
   la VLAN se comprueba en la propia respuesta RADIUS.

== ¿FreeRADIUS funciona como switch?

*No.* FreeRADIUS es un servidor RADIUS: autentica, autoriza y devuelve atributos, pero no es un
conmutador ni un autenticador 802.1X. En una red real el autenticador es el switch o el punto
de acceso: es quien controla el estado del puerto, encapsula los mensajes EAP en RADIUS y, tras
recibir el `Access-Accept`, aplica la VLAN o abre el puerto. FreeRADIUS solo toma la decisión.

En el entorno virtualizado no se virtualiza ningún switch. La red Docker es una red bridge que
da conectividad IP entre contenedores, no un puerto 802.1X. `eapol_test` simula a la vez el
suplicante y el autenticador a nivel RADIUS, y `radclient` simula la petición que enviaría un
NAS para MAB. Por eso la VLAN no se aplica físicamente: se comprueba el atributo 81
(`Tunnel-Private-Group-Id`) en la respuesta, que `eapol_test` muestra en hexadecimal ASCII
(`3130` = “10”, `3230` = “20”). Esta es una limitación consciente del laboratorio; en
producción haría falta un switch o AP compatible con 802.1X, o un entorno de virtualización de
red que implemente el rol de autenticador.

== Estructura del repositorio

El repositorio separa configuración, material generado y evidencias para que el laboratorio sea
fácil de revisar y reproducir:

#table(
  columns: (auto, 1.5fr),
  table.header([*Ruta*], [*Contenido*]),
  [`T1-EAP-TLS/docker-compose.yml`], [Red `lab`, direcciones fijas y puertos publicados en loopback],
  [`freeradius/`], [Dockerfile, configuración de EAP, LDAP, `authorize`, `default` y certificados],
  [`step/`], [Plantilla `lab.tpl` y configuración de la CA],
  [`ldap/init.ldif`], [Base `dc=empresa,dc=local`, usuarios y grupos],
  [`scripts/`], [Alta de la CA, emisión de certificados, refresco de CRL y `demo.sh`],
  [`clients/` y `captures/`], [Perfiles de `eapol_test`, logs y capturas de las pruebas],
  [`pki/`], [Material generado de la CA; excluido de Git],
)

== Reproducibilidad

El repositorio se preparó para que el laboratorio se levante desde cero con
`./scripts/demo.sh`. El script comprueba dependencias, levanta los contenedores, configura la
CA, emite los certificados, refresca la CRL y ejecuta las pruebas comparando el resultado con
el esperado. La rama `final-seguro` eliminó secretos de Git, hizo que cada máquina genere su
propia CA y trasladó `eapol_test` y `radclient` dentro de los contenedores. Así el montaje no
depende de rutas absolutas ni de `sudo`, y funciona igual en Linux y en macOS con Docker.

// ---------------------------------------------------------------------------
= PKI: CA raíz, CA intermedia y ciclo de vida

== Por qué se crean dos niveles

Una PKI es el conjunto de componentes que permiten crear, firmar, validar y revocar
certificados. En este proyecto la empresa actúa como su propia autoridad certificadora. Se
crean dos niveles porque es una práctica estándar y reduce el impacto de un compromiso:

- La *CA raíz* es el ancla de confianza. Su certificado es autofirmado y se distribuye a los
  clientes y a FreeRADIUS. Su clave privada idealmente se mantiene offline y se usa muy pocas
  veces.
- La *CA intermedia* está firmada por la raíz y es la que firma los certificados finales
  (servidor RADIUS y clientes). Si la intermedia se compromete, se puede revocar y sustituir
  sin cambiar el ancla de confianza; la raíz permanece protegida.

La cadena queda así: `Root CA → Intermediate CA → radius.lab, equipo-01, equipo-admin,
equipo-revocado, equipo-caducado`. En el laboratorio ambas CAs viven en el mismo contenedor
step-ca por comodidad, pero la raíz no firma certificados de hoja: solo firma la intermedia.
FreeRADIUS presenta la cadena completa del servidor (`radius-chain.crt`) y confía en el bundle
`intermediate + root` para validar a los clientes.

== Creación con step-ca

La CA se inicializa con `step ca init`, indicando el nombre `EMPRESA-CA`, el DNS `ca`, la
dirección `:9000`, un provisioner llamado `admin` y el tipo de despliegue `standalone`. El
resultado son:

- `Root CA`: `O=EMPRESA-CA, CN=EMPRESA-CA Root CA`.
- `Intermediate CA`: `O=EMPRESA-CA, CN=EMPRESA-CA Intermediate CA`.
- Una huella SHA-256 de la raíz que permite verificar que el ancla de confianza es la correcta.

En la rama final la CA se genera automáticamente al arrancar el contenedor si `pki/config/ca.json`
no existe. Se generan dos contrasenas distintas, ninguna de las cuales se sube a git:
- las *claves de la CA* que step-ca guarda en `pki/secrets/password` y usa cada vez que arranca para descifrar la clave privada de la CA intermedia.
- la del *provisioner* `admin`, que serve para pedir certificados. Step-ca solo la muestra una vez, en los logs del primer arranque. `scripts/setup-ca.sh` la recupera de ahi y la guarda en `pki/secrets/provisioner_password`.
Después ajusta `ca.json` con Python —nunca a mano— para
añadir la CRL y la plantilla.

#raw(
  "ca.json (extracto)\n\"insecureAddress\": \":9001\",\n\"crl\": {\n  \"enabled\": true,\n  \"generateOnRevoke\": true,\n  \"idpURL\": \"http://ca:9001/1.0/crl\"\n}",
  block: true,
)

`generateOnRevoke: true` es clave: sin él, la CRL solo se regenera cada varias horas y un
certificado revocado seguiría siendo aceptado durante un tiempo. `minTLSCertDuration: 1m`
permite emitir el certificado de caducidad corta que se usa en las pruebas.

== Plantilla y emisión

La plantilla `step/templates/lab.tpl` añade a cada certificado el punto de distribución de la
CRL y los usos de clave:

#raw(
  "{\n  \"subject\": {{ toJson .Subject }},\n  \"sans\": {{ toJson .SANs }},\n  \"keyUsage\": [\"digitalSignature\"],\n  \"extKeyUsage\": [\"serverAuth\", \"clientAuth\"],\n  \"crlDistributionPoints\": [\"http://ca:9001/1.0/crl\"]\n}",
  block: true,
)

La emisión se automatiza con `scripts/issue-certs.sh`, que genera seis certificados y los
coloca donde los esperan FreeRADIUS y los clientes: `radius.lab` (servidor), `equipo-01`
(empleado), `equipo-admin` (administrador), `usuario-no-ldap` (identidad válida fuera de
LDAP), `equipo-revocado` (se revoca inmediatamente) y `equipo-caducado` (validez de un
minuto). Los certificados duran 24 horas por defecto, de modo
que basta volver a ejecutar el script para renovarlos. El servidor recibe `radius-chain.crt`
(hoja + intermedia), `radius.key` y `ca-bundle.crt` (intermedia + raíz).

== Revocación y CRL

Para que FreeRADIUS sepa que un certificado ya no es válido se utiliza una CRL. La CA publica
la lista en `http://ca:9001/1.0/crl`; `scripts/refresh-crl.sh` la descarga en DER, la convierte
a PEM, ejecuta `openssl rehash` dentro del contenedor y reinicia FreeRADIUS. La comprobación de
la firma de la CRL se hace con el bundle de CAs.

La configuración de FreeRADIUS usa `check_crl = yes`, lo que implica un comportamiento
*fail-closed*: si no hay una CRL válida instalada, rechaza a todos, incluso a los certificados
correctos. Es correcto desde el punto de vista de seguridad, pero exige automatizar el refresco
y monitorizar `nextUpdate`. En el laboratorio el refresco es manual (lo llama
`issue-certs.sh` y `demo.sh`); en producción debería ejecutarse por cron o systemd timer. Se
dejó `check_all_crl = no` porque la intermedia no tiene una CRL emitida por la raíz en este
laboratorio; activarlo haría fallar también certificados válidos. En una PKI completa se
comprobaría toda la cadena.

// ---------------------------------------------------------------------------
= FreeRADIUS y EAP-TLS

== Configuración

FreeRADIUS 3.2 sobre Ubuntu 24.04 se configura con EAP-TLS como método principal. El bloque `tls-config
tls-common` define la clave y el certificado del servidor, el bundle de CAs, el directorio de
CRL, la versión mínima de TLS y la comprobación de revocación:

#raw(
  "tls-config tls-common {\n  private_key_file = /etc/freeradius/3.0/certs/radius.key\n  certificate_file = /etc/freeradius/3.0/certs/radius-chain.crt\n  ca_file = /etc/freeradius/3.0/certs/ca-bundle.crt\n  ca_path = /etc/freeradius/3.0/certs/crl\n  check_crl = yes\n  check_all_crl = no\n  ca_path_reload_interval = 60\n  tls_min_version = \"1.2\"\n  check_cert_cn = %{User-Name}\n}",
  block: true,
)

`check_cert_cn = %{User-Name}` es una de las correcciones de seguridad más importantes. Sin
ella, un cliente con el certificado de `equipo-01` podía declarar en EAP la identidad
`equipo-admin` y FreeRADIUS consultaba LDAP con esa identidad, obteniendo la VLAN 20. Ahora el
CN del certificado debe coincidir con la identidad enviada; solo la CA puede emitir un
certificado con un CN determinado, así que la suplantación deja de ser posible.

== Flujo EAP-TLS

El intercambio completo es el siguiente:

1. El cliente envía `EAP-Response/Identity` con su identidad.
2. FreeRADIUS responde `EAP-Request/TLS` con el bit *Start*.
3. El cliente envía `ClientHello` dentro de un `EAP-Response/TLS`.
4. El servidor responde con `ServerHello`, su cadena de certificados, `ServerKeyExchange` y
   `CertificateRequest`.
5. El cliente valida el certificado del servidor, presenta su propio certificado y demuestra
   que posee la clave privada mediante `CertificateVerify`.
6. Ambas partes intercambian `ChangeCipherSpec` y `Finished`.
7. FreeRADIUS comprueba firma, fechas y CRL; si todo es correcto, envía `EAP-Success` dentro de
   un `Access-Accept`.

La clave privada nunca viaja por la red. Lo que se transmite son firmas y pruebas
criptográficas que demuestran su posesión. Esto es lo que diferencia EAP-TLS de un simple
usuario y contraseña, incluso aunque ambos flujos vayan dentro de TLS.

== Pruebas y resultados

Las pruebas se ejecutan con `eapol_test` contra `127.0.0.1:1812` y con `radclient` para MAB.
Los registros completos se guardan en `captures/` (`valid.log`, `revoked.log`, `expired.log`,
`nocert.log`, `spoof-antes.log`, `spoof-despues.log`) y las capturas de excelencia en
`capturas/excelencia/`.

#table(
  columns: (auto, auto, 1fr, 1.1fr, auto),
  table.header([*Prueba*], [*Método*], [*Condición*], [*Resultado*], [*VLAN*]),
  [`equipo-01`], [EAP-TLS], [certificado válido; grupo `empleados`], [*Access-Accept*], [`10`],
  [`equipo-admin`], [EAP-TLS], [certificado válido; grupo `admins`], [*Access-Accept*], [`20`],
  [`equipo-revocado`], [EAP-TLS], [serial en la CRL], [*Access-Reject*], [—],
  [`equipo-caducado`], [EAP-TLS], [`Not After` superado], [*Access-Reject*], [—],
  [`nocert`], [EAP-TLS], [sin certificado de cliente], [*Access-Reject*], [—],
  [`usuario-no-ldap`], [EAP-TLS], [certificado válido, identidad fuera de LDAP], [*Access-Reject*], [—],
  [`spoof`], [EAP-TLS], [CN `equipo-01`, identidad `equipo-admin`], [*Access-Reject*], [—],
  [`prueba-ttls`], [EAP-TTLS/PAP], [usuario y contraseña], [*Access-Accept*], [—],
  [`AA-BB-CC-DD-EE-FF`], [MAB], [MAC autorizada], [*Access-Accept*], [`30`],
  [`11-22-33-44-55-66`], [MAB], [MAC desconocida], [*Access-Reject*], [—],
)

Los resultados confirman que el sistema no solo acepta el caso correcto, sino que rechaza
revocados, caducados, ausentes, identidades no autorizadas y suplantaciones. La prueba
`usuario-no-ldap` obligó a endurecer `post-auth`: antes, si el certificado era válido pero la
identidad no pertenecía a ningún grupo, FreeRADIUS devolvía `Access-Accept` sin VLAN. Ahora se
rechaza por defecto con `reject` y un `Reply-Message` explicativo. Es un ejemplo de cómo una
prueba negativa bien diseñada revela un fallo de autorización que la prueba positiva no veía.

== Un detalle importante: Access-Reject con EAP-Success dentro

Al añadir la prueba `usuario-no-ldap` apareció un comportamiento sutil. El handshake TLS
termina bien (certificado válido y CN correcto), por lo que el módulo EAP prepara un
`EAP-Success`. Después, `post-auth` consulta LDAP, no encuentra grupo y cambia la respuesta
RADIUS a `Access-Reject`. El cliente puede recibir un `Access-Reject` que contiene un
`EAP-Message` de éxito, pero sin claves MPPE. El acceso se deniega igualmente porque el switch
decide por el código RADIUS y sin claves no hay conexión cifrada; aun así, es un comportamiento
contradictorio que conviene documentar y que obliga a que las pruebas comprueben el veredicto
final (`FAILURE`), no solo la palabra `SUCCESS` en cualquier parte de la salida.

// ---------------------------------------------------------------------------
= LDAP: directorio y esquema del proyecto

== Qué es LDAP y para qué se usa aquí

LDAP (*Lightweight Directory Access Protocol*) es un protocolo de acceso a un directorio
jerárquico. Un directorio LDAP almacena entradas identificadas por un *Distinguished Name*
(DN), cada una con un conjunto de atributos y una o varias `objectClass` que definen qué
atributos puede tener. No es una base de datos relacional ni un servidor de autenticación por
sí mismo: es un repositorio de identidades y grupos que FreeRADIUS consulta para autorizar.

La autenticación del dispositivo la resuelve EAP-TLS con el certificado. LDAP responde a la
segunda pregunta: *si el dispositivo es válido, ¿a qué grupo pertenece y qué acceso debe
recibir?* Esta separación entre autenticación y autorización es una idea central del trabajo.

== Esquema LDAP del proyecto

El contenedor `osixia/openldap:1.5.0` se inicializa con `ldap/init.ldif`. La base es
`dc=empresa,dc=local`; dentro se crean dos unidades organizativas, `ou=usuarios` y
`ou=grupos`. El esquema efectivo es:

#raw(
  "dc=empresa,dc=local\n├── ou=usuarios\n│   ├── uid=equipo-01     (inetOrgPerson: uid, cn, sn)\n│   └── uid=equipo-admin  (inetOrgPerson: uid, cn, sn)\n└── ou=grupos\n    ├── cn=empleados  (groupOfNames; member: uid=equipo-01,...)\n    └── cn=admins     (groupOfNames; member: uid=equipo-admin,...)",
  block: true,
)

Las entradas de usuario usan `objectClass: inetOrgPerson` y los atributos `uid`, `cn` y `sn`.
Los grupos usan `objectClass: groupOfNames` y el atributo `member`, que contiene el DN del
usuario. Esta elección es sencilla y suficiente para el laboratorio: no se modelan
contraseñas de usuario porque la autenticación no se hace contra LDAP, sino contra el
certificado. El usuario `equipo-01` pertenece a `empleados` y `equipo-admin` a `admins`.

== Integración con FreeRADIUS y VLAN dinámica

El módulo `ldap` de FreeRADIUS se conecta al servicio `ldap` en el puerto 389, con bind
`cn=admin,dc=empresa,dc=local` y base `dc=empresa,dc=local`. La búsqueda de usuarios se hace
en `ou=usuarios` con el filtro `(uid=%{%{Stripped-User-Name}:-%{User-Name}})`; la de grupos,
en `ou=grupos`, con `membership_filter = "(member=%{control:Ldap-UserDn})"` y
`name_attribute = cn`.

En la sección `authorize` se llama a `ldap` antes de `eap` para que el grupo esté disponible
durante el procesamiento. En `post-auth` se aplica la política:

- grupo `empleados` → `Tunnel-Type = VLAN`, `Tunnel-Medium-Type = IEEE-802`,
  `Tunnel-Private-Group-Id = "10"`.
- grupo `admins` → los mismos atributos con VLAN `"20"`.
- cualquier otro caso → `Reply-Message` y `reject`.

En una red real el switch interpretaría esos tres atributos y movería el puerto a la VLAN
correspondiente. En el laboratorio se comprueban en la respuesta RADIUS. La principal
limitación es que LDAP viaja en claro por el puerto 389 y el bind usa la cuenta de
administrador; en producción se usaría LDAPS o StartTLS y una cuenta de servicio de solo
lectura.

// ---------------------------------------------------------------------------
= MAB: funcionamiento, implementación y debilidades

== Qué es MAB

MAB (*MAC Authentication Bypass*) es un mecanismo pensado para dispositivos que no tienen
suplicante 802.1X, como impresoras, cámaras IP o equipos IoT. Cuando el switch no recibe
respuesta EAP, envía a RADIUS una petición de autenticación usando la dirección MAC del
dispositivo como identidad y, según la implementación, también como contraseña. Si la MAC está
autorizada, RADIUS devuelve `Access-Accept` y el switch aplica el acceso previsto.

MAB no es una autenticación criptográfica: es una identificación basada en un identificador
público. Su valor está en limitar qué dispositivos sin 802.1X pueden entrar y en qué VLAN,
no en demostrar que el dispositivo es realmente quien dice ser.

== Implementación y pruebas

En el proyecto se añadió al fichero `mods-config/files/authorize` una entrada para la
impresora `AA-BB-CC-DD-EE-FF`, con contraseña igual a la MAC y VLAN 30:

#raw(
  "AA-BB-CC-DD-EE-FF Cleartext-Password := \"AA-BB-CC-DD-EE-FF\"\n    Tunnel-Type := VLAN,\n    Tunnel-Medium-Type := IEEE-802,\n    Tunnel-Private-Group-Id := \"30\"",
  block: true,
)

La prueba se hace con `radclient`, enviando `User-Name`, `User-Password` y
`Calling-Station-Id` con la MAC. Una MAC autorizada obtiene `Access-Accept` y VLAN 30; una MAC
desconocida (`11-22-33-44-55-66`) obtiene `Access-Reject`. También se añadió una comprobación
en la fase `authorize` del servidor virtual `default` para rechazar si `Calling-Station-Id` no
coincide con `User-Name`, lo que mitiga parcialmente el caso de una petición que declara una
MAC autorizada pero una estación distinta.

== Debilidades de MAB

- *La MAC es pública y falsificable.* Aparece en ARP, DHCP, tablas de conmutación y tráfico
  de red. Cualquiera puede cambiarla con un comando (`ip link set dev eth0 address ...`) y
  presentarse como la impresora.
- *No hay prueba de posesión de secreto.* La contraseña es la propia MAC; conocerla es
  suficiente. No hay clave privada, certificado ni challenge criptográfico.
- *No protege frente a suplantación ni replay.* Un atacante que conozca la MAC autorizada
  puede repetir la petición. La comprobación `Calling-Station-Id == User-Name` no resuelve el
  problema: en un switch real ambos campos los rellena el propio switch con la MAC de la
  trama, y un atacante que falsifica la MAC cambia los dos.
- *Superficie de ataque en la LAN.* La MAC se puede descubrir pasivamente; además, técnicas de
  MAC flooding o saturación de la tabla de conmutación pueden afectar al puerto.
- *Ciclo de vida manual.* Hay que dar de alta, revisar y retirar MACs; una impresora sustituida
  requiere intervención administrativa.
- *No sirve como frontera de seguridad.* Debe tratarse como un acceso de bajo privilegio:
  VLAN restringida, ACLs, *profiling* del dispositivo, port security y, si es posible, migrar
  el dispositivo a 802.1X o a un mecanismo con credenciales propias.

En Ibertex, MAB se justifica solo para la impresora y con VLAN 30 separada. No debe
confundirse con el mecanismo principal: la seguridad del diseño descansa en EAP-TLS.

// ---------------------------------------------------------------------------
= Excelencia: EAP-TTLS/PAP frente a EAP-TLS

== Configuración de EAP-TTLS/PAP

Para comparar ambos métodos se añadió EAP-TTLS/PAP sin eliminar EAP-TLS. El bloque `ttls` usa
el mismo `tls-common`, PAP como método interno, `copy_request_to_tunnel = yes`,
`use_tunneled_reply = yes` y el servidor virtual `inner-tunnel`. Se creó el usuario
`prueba-ttls` con contraseña `password123` y el perfil `clients/ttls/eap-ttls.conf`, que usa
`identity="prueba-ttls"`, `anonymous_identity="anonymous"`, `phase2="auth=PAP"` y la CA de
confianza. La prueba terminó con `Access-Accept` y `SUCCESS`.

La diferencia esencial no es que uno use TLS y el otro no: *ambos* usan TLS. La diferencia es
cómo demuestra el cliente su identidad. En EAP-TTLS/PAP el túnel TLS protege un intercambio
interno de usuario y contraseña; en EAP-TLS el cliente presenta su propio certificado y
demuestra que posee la clave privada.

== Punto 6.6: captura de EAP-TTLS/PAP

La captura `capturas/excelencia/eap-ttls-pap.pcapng` se tomó en la interfaz de loopback,
porque `eapol_test` envía las peticiones a `127.0.0.1:1812`. En Wireshark se observa una
secuencia de `Access-Request` / `Access-Challenge` / `Access-Accept` con atributos
`EAP-Message`, `State` y `Message-Authenticator`. La captura real reparte el vuelo TLS del
servidor en varios paquetes RADIUS porque EAP-TLS permite fragmentación; la tabla muestra la
secuencia lógica agrupada por mensaje, no el número de paquete de Wireshark.

#table(
  columns: (auto, 1fr, 1.3fr),
  table.header([*Paso*], [*Dirección y tipo RADIUS*], [*Contenido EAP/TLS observado*]),
  [1], [cliente → servidor; `Access-Request`], [`EAP-Response/Identity`, identidad `anonymous`],
  [2], [servidor → cliente; `Access-Challenge`], [`EAP-Request/TLS` con bit *Start*],
  [3], [cliente → servidor; `Access-Request`], [`EAP-Response/Nak` indicando `TTLS`],
  [4], [servidor → cliente; `Access-Challenge`], [`EAP-Request/TTLS` con bit *Start*],
  [5], [cliente → servidor; `Access-Request`], [`TTLS` + `ClientHello` TLS 1.2],
  [6], [servidor → cliente; `Access-Challenge`], [`ServerHello` + certificado `radius.lab` + cadena + `ServerKeyExchange` + `ServerHelloDone`],
  [7], [cliente → servidor; `Access-Request`], [`ClientKeyExchange`, `ChangeCipherSpec`, `Finished`],
  [8], [servidor → cliente; `Access-Challenge`], [`ChangeCipherSpec`, `Finished` del servidor],
  [9], [cliente → servidor; `Access-Request`], [datos TTLS cifrados: autenticación PAP interna],
  [10], [servidor → cliente; `Access-Accept`], [`EAP-Success`; sin VLAN en este perfil],
)

Lo importante de esta captura es lo que *no* se ve. La identidad externa es `anonymous`; el
nombre real `prueba-ttls` y la contraseña viajan dentro del túnel TLS, en los registros de
aplicación cifrados. Sin la clave de sesión, Wireshark no puede leerlos. El certificado del
servidor sí es visible porque el handshake TLS 1.2 lo envía en claro; en él se aprecia el CN
`radius.lab`, la cadena emitida por `EMPRESA-CA Intermediate CA` y el punto de distribución de
CRL. Esto demuestra que EAP-TTLS/PAP protege las credenciales en tránsito, pero sigue
dependiendo de un secreto reutilizable: si el cliente acepta un servidor falso o si la
contraseña se filtra, el atacante puede reutilizarla.

== Punto 6.7: captura de EAP-TLS

La captura `capturas/excelencia/eap-tls.pcapng` se tomó en las mismas condiciones. La
diferencia aparece en el handshake: el servidor envía un `CertificateRequest` y el cliente
responde con su propio certificado. La secuencia lógica es la siguiente.

#table(
  columns: (auto, 1fr, 1.3fr),
  table.header([*Paso*], [*Dirección y tipo RADIUS*], [*Contenido EAP/TLS observado*]),
  [1], [cliente → servidor; `Access-Request`], [`EAP-Response/Identity`, identidad `equipo-01`],
  [2], [servidor → cliente; `Access-Challenge`], [`EAP-Request/TLS` con bit *Start*],
  [3], [cliente → servidor; `Access-Request`], [`ClientHello` TLS 1.2],
  [4], [servidor → cliente; `Access-Challenge`], [`ServerHello` + certificado `radius.lab` + cadena],
  [5], [servidor → cliente; `Access-Challenge`], [`CertificateRequest` + `ServerKeyExchange` + `ServerHelloDone`],
  [6], [cliente → servidor; `Access-Request`], [certificado de `equipo-01` + `ClientKeyExchange` + `CertificateVerify`],
  [7], [cliente → servidor; `Access-Request`], [`ChangeCipherSpec` + `Finished` del cliente],
  [8], [servidor → cliente; `Access-Challenge`], [`ChangeCipherSpec` + `Finished` del servidor],
  [9], [servidor → cliente; `Access-Accept`], [`EAP-Success`, claves MPPE y VLAN 10],
)

En esta captura se ve el certificado del cliente con CN `equipo-01`, su SAN, la CA emisora y
la CRL. También se ve el `CertificateVerify`, que demuestra que el cliente posee la clave
privada correspondiente. La clave privada no aparece en ningún paquete. El mensaje final es
`Access-Accept` con `EAP-Success`, los atributos Microsoft de claves MPPE y
`Tunnel-Private-Group-Id = 10`; esto último confirma que, tras autenticar, FreeRADIUS consultó
LDAP y aplicó la política de VLAN.

== Punto 6.9: qué se gana en seguridad con EAP-TLS

La comparación se resume en la tabla siguiente.

#table(
  columns: (1.3fr, 1fr, 1fr),
  table.header([*Característica*], [*EAP-TTLS/PAP*], [*EAP-TLS*]),
  [Túnel TLS], [Sí], [Sí],
  [Certificado del servidor], [Sí], [Sí],
  [Certificado del cliente], [No es necesario], [Sí, obligatorio],
  [Credencial principal], [Usuario y contraseña], [Certificado y clave privada],
  [La clave privada viaja], [No aplica], [Nunca],
  [Revocación individual], [Limitada a la cuenta], [Sí, por certificado],
  [Identificación del dispositivo], [Débil: credencial compartible], [Fuerte: dispositivo concreto],
  [Complejidad operativa], [Menor], [Mayor: PKI, renovación y revocación],
)

Los puntos clave del análisis son:

- Una contraseña puede ser robada, compartida o reutilizada. En EAP-TTLS/PAP, si el atacante
  obtiene la contraseña, puede autenticarse desde otro equipo sin necesidad de poseer nada
  especial. En EAP-TLS necesita el certificado *y* la clave privada; copiar solo el
  certificado no basta.
- La clave privada no se transmite durante la autenticación. Se envían firmas que demuestran
  su posesión; un atacante que capture el tráfico no obtiene la clave.
- Un certificado puede revocarse individualmente. Si un portátil se pierde o se compromete,
  se revoca su certificado y FreeRADIUS deja de aceptarlo, sin esperar a que caduque.
- EAP-TLS identifica mejor a un dispositivo concreto, no solo a un usuario. Esto encaja con el
  incidente de Ibertex: conectarse a una toma libre ya no es suficiente; hace falta un
  dispositivo autorizado por la PKI.
- La seguridad no es gratuita: EAP-TLS exige una PKI, una política de emisión, renovación,
  revocación y protección de claves privadas. Esa complejidad es el precio de eliminar la
  dependencia de contraseñas.
- EAP-TTLS/PAP sigue siendo útil para escenarios con usuarios y credenciales, pero no cumple
  el objetivo de “solo dispositivos con certificado”. Por eso, si se deja habilitado en el
  mismo servidor, se convierte en una vía de acceso sin certificado. En producción se
  aislaría en otro perfil, VLAN o servidor virtual, o se deshabilitaría.

Aplicado a Ibertex: con EAP-TTLS/PAP un atacante necesitaría credenciales válidas, pero si
las roba o las comparte podría reutilizarlas. Con EAP-TLS, además de estar conectado, necesita
un certificado emitido por la empresa y la clave privada; si el dispositivo se pierde, se
revoca. La contrapartida es que la organización debe gestionar correctamente la PKI y proteger
las claves privadas.

== Limitación del laboratorio en esta comparación

La captura se hizo en loopback y con `eapol_test`, no con un switch y un suplicante reales. Por
tanto, no se observan tramas EAPOL ni el estado del puerto; se observa el diálogo RADIUS que
transporta EAP. Aun así, el contenido EAP/TLS es real y permite comparar ambos métodos. En una
red real habría que añadir el intercambio EAPOL entre suplicante y autenticador, y comprobar
que el switch aplica la VLAN solo después del `Access-Accept`.

// ---------------------------------------------------------------------------
= Uso de la IA y pentesting con un agente de código

== Cómo se utilizó la IA

La IA se utilizó como apoyo en varias tareas: generar y revisar documentación, proponer
configuraciones de FreeRADIUS y step-ca, escribir scripts de automatización y pruebas, y
analizar el significado de las capturas. También se utilizó un agente de código basado en un
LLM (OpenCode) para revisar el repositorio y ejecutar pentesting sobre el laboratorio ya
levantado. El agente no se limitó a leer el código: lanzó `eapol_test`, `radclient`, `openssl`,
`curl` y `ss`, inspeccionó certificados y CRL, y comparó la configuración con el comportamiento
observado.

El resultado fueron dos informes: `INFORME-AUDITORIA.md`, sobre el primer prototipo, y
`AUDITORIA-PENTEST-final-seguro.md`, sobre la rama corregida. El primero encontró diez
hallazgos (H-1 a H-10). El segundo verificó la corrección de H-1, pero detectó que H-2 seguía
abierto y un fallo funcional nuevo (N-1); tras esa segunda pasada se corrigieron H-2, N-1, H-6
y parcialmente H-4, y se documentaron H-3, H-5, H-7, H-8 y H-9 como limitaciones asumidas.
== Lo que la auditoría automática no analizó

El primer informe trató explícitamente los secretos en Git como *riesgo aceptado por el
propietario* y no los analizó. Es decir, el problema más grave del proyecto no lo encontró la
auditoría automática, sino la revisión humana. Se corrigió en la rama `final-seguro`: cada
máquina genera su propia CA al arrancar, `.gitignore` impide subir claves y certificados, y
los certificados se emiten al ejecutar la demo. Las claves antiguas siguen en el historial de
Git, pero esa CA está retirada y ya no protege nada. La misma revisión detectó H-1 de forma
independiente y lo corrigió con `check_cert_cn`; el segundo informe verificó esa corrección.

El primer prototipo funcionaba en el caso feliz, pero la revisión adversarial mostró que el
modelo de seguridad no se sostenía. Los hallazgos más graves fueron:

- *H-1 — Suplantación de identidad con un certificado ajeno.* FreeRADIUS usaba el `User-Name`
  que enviaba el cliente para consultar LDAP, sin comprobar que coincidiera con el CN del
  certificado. Con el certificado de `equipo-01` y la identidad `equipo-admin`, un empleado
  obtenía la VLAN 20. Era una escalada de privilegios vertical.
- *H-2 — Acceso con certificado válido aunque la identidad no existiera en LDAP.*
  `post-auth` solo añadía la VLAN si el grupo coincidía; si no, no rechazaba. Un certificado
  emitido por la CA, con una identidad no dada de alta, obtenía `Access-Accept` sin VLAN (y en
  una red real podría caer en la VLAN por defecto).
- *H-3 — EAP-TTLS/PAP permitía entrar sin certificado de cliente.* Era intencionado para la
  comparación, pero si se dejaba habilitado en el mismo servidor que se presentaba como “solo
  certificados”, abría una vía de acceso con usuario y contraseña.
- *H-4 — MAB no validaba la estación.* Se podía presentar una MAC autorizada con otra
  `Calling-Station-Id`; el mecanismo no aportaba ninguna garantía sobre el dispositivo real.
- *H-5 — CRL caducada.* `check_crl = yes` y un refresco manual hacían que, si la CRL caducaba,
  se rechazara a todos, incluso a los certificados válidos.
- *H-6 — API de la CA y RADIUS expuestos.* Los puertos se publicaban en `0.0.0.0`, no solo en
  loopback.
- *H-7 — EKUs mezclados.* Todos los certificados servían como servidor y como cliente.
- *H-8/H-9 — Endurecimiento insuficiente.* Secreto RADIUS único, sin
  `require_message_authenticator`, FreeRADIUS en modo `-X`, LDAP en claro y credenciales
  débiles.
- *H-10 — Pruebas poco fiables.* `test-all.sh` no comparaba el resultado con el esperado y
  podía dar falsa confianza.
- *N-1 — Permisos de la clave del servidor.* En Linux, `radius.key` no era legible por el
  usuario `freerad` y FreeRADIUS entraba en bucle de reinicio. Se corrigió con permisos
  adecuados en `issue-certs.sh`.

La tabla siguiente resume el estado final tras la revisión y las correcciones aplicadas.

#table(
  columns: (auto, 1.8fr, auto, 1.5fr),
  table.header([*ID*], [*Hallazgo*], [*Severidad*], [*Estado final*]),
  [H-1], [Suplantación de identidad EAP/CN], [Crítica], [Corregido: `check_cert_cn`],
  [H-2], [Certificado válido sin grupo LDAP], [Crítica], [Corregido: rechazo por defecto],
  [H-3], [EAP-TTLS/PAP sin certificado], [Alta], [Aceptado: comparación aislada],
  [H-4], [MAB sin validar `Calling-Station-Id`], [Alta], [Mitigado parcialmente; MAC aún falsificable],
  [H-5], [CRL caducada bloquea todo], [Alta], [Mitigado: `generateOnRevoke` + refresco manual],
  [H-6], [CA/RADIUS expuestos], [Media], [Corregido: puertos en `127.0.0.1`],
  [H-7], [EKUs mezclados], [Media], [Aceptado y documentado],
  [H-8], [Endurecimiento RADIUS], [Media], [Aceptado en laboratorio],
  [H-9], [LDAP sin TLS], [Media], [Aceptado en laboratorio],
  [H-10], [Pruebas poco fiables], [Baja], [Corregido: `demo.sh` compara resultados],
  [N-1], [Permisos de `radius.key`], [Alta], [Corregido: `chmod 644` en `issue-certs.sh`],
)

== Qué se aprendió de este proceso

El uso de un agente de código como pentester fue útil por tres motivos. Primero, permitió
revisar el sistema desde fuera, sin la complacencia de quien lo ha construido. Segundo, pudo
ejecutar pruebas activas y aportar evidencia reproducible (comandos, logs, capturas), no solo
opiniones. Tercero, encontró fallos que las pruebas funcionales no veían: el caso válido
funcionaba, pero el modelo de autorización era trivialmente evitable.

También dejó lecciones sobre el uso de la IA. Un informe automático no debe aplicarse sin
criterio: algunas recomendaciones pueden romper objetivos del trabajo (H-3 era necesaria para
la comparación), otras no resuelven la amenaza real (H-4: validar `Calling-Station-Id` no
impide falsificar la MAC) y otras dependen del contexto de producción (H-8, H-9). La IA acelera
la generación y la revisión, pero la decisión final, la priorización y la validación siguen
siendo humanas. Además, el propio código generado puede contener errores; por eso el ciclo
“prototipo → auditoría → corrección → reauditoría” es más valioso que confiar en una sola
pasada.

// ---------------------------------------------------------------------------
= Conclusiones

El proyecto demuestra que es posible sustituir el acceso basado en usuario y contraseña por
autenticación mutua con certificados sobre FreeRADIUS. Un dispositivo con certificado válido
entra; uno revocado, caducado o sin certificado no entra. La PKI de dos niveles permite emitir
y revocar certificados de forma controlada, y la CRL hace efectiva la revocación. LDAP añade
autorización por grupos y permite asignar VLAN distintas a empleados y administradores. MAB
cubre el caso de dispositivos sin suplicante 802.1X, pero se documenta como un mecanismo débil
y restringido a una VLAN de bajo privilegio.

La comparación EAP-TTLS/PAP frente a EAP-TLS muestra que ambos protegen el tránsito con TLS,
pero solo EAP-TLS elimina la dependencia de una contraseña reutilizable y vincula el acceso a
un dispositivo concreto mediante un certificado y su clave privada. Esa es la mejora de
seguridad que responde al incidente de Ibertex. El precio es una mayor complejidad operativa:
PKI, renovación, revocación, protección de claves y una configuración correcta de FreeRADIUS.

El trabajo también muestra la importancia de no quedarse en el caso feliz. La revisión del
primer prototipo mediante pentesting asistido por IA encontró vulnerabilidades graves —la
suplantación de identidad con un certificado ajeno y el acceso sin grupo LDAP— que las pruebas
positivas no detectaban. Corregirlas exigió cambiar la configuración (`check_cert_cn`, rechazo
por defecto en `post-auth`) y volver a probar. La IA fue un acelerador y un adversario útil,
pero las decisiones y la validación fueron humanas.

== Trabajo futuro

- Sustituir el laboratorio por un switch o AP real compatible con 802.1X y comprobar la
  aplicación efectiva de la VLAN en el puerto.
- Automatizar el refresco de la CRL con cron o systemd timer y monitorizar `nextUpdate`.
- Separar los EKU de servidor y cliente en plantillas distintas.
- Proteger LDAP con LDAPS o StartTLS y usar una cuenta de servicio de solo lectura.
- Añadir `require_message_authenticator` y secretos RADIUS distintos por cliente.
- Aislar EAP-TTLS/PAP en un perfil de demostración separado o deshabilitarlo en el escenario
  principal.
- Mejorar MAB con *profiling*, port security y VLAN de cuarentena, y reducir al mínimo los
  dispositivos que dependen de él.

== Reproducción

Desde `T1-EAP-TLS`, con Docker y Docker Compose instalados:

#raw(
  "docker compose up -d --build\n./scripts/setup-ca.sh\n./scripts/issue-certs.sh\n./scripts/demo.sh",
  block: true,
)

`demo.sh` levanta el laboratorio, emite los certificados, refresca la CRL y ejecuta las pruebas
positivas y negativas. Los certificados duran 24 horas; si se vuelven a necesitar, se ejecuta
de nuevo `issue-certs.sh`. Para consultar LDAP:

#raw(
  "docker exec ldap ldapsearch -x -H ldap://localhost \\\n  -D \"cn=admin,dc=empresa,dc=local\" -w admin \\\n  -b \"dc=empresa,dc=local\"",
  block: true,
)

La documentación completa del repositorio, los informes de auditoría y las capturas están en
`README.md`, `DOCUMENTACION.md`, `T1-EAP-TLS-documentacion.html`, `INFORME-AUDITORIA.md`,
`AUDITORIA-PENTEST-final-seguro.md` y `capturas/`.
