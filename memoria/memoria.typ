// 1. Configuración general de página
#set page(
  paper: "a4",
  margin: (x: 2.5cm, y: 2.5cm),
  numbering: "1",
  number-align: right,
  header: context {
    if counter(page).get().first() > 1 [
      #set text(size: 9pt, fill: luma(120), style: "italic")
      Autenticación de red con certificados #h(1fr) Máster Ciberseguridad
      #line(length: 100%, stroke: 0.4pt + luma(180))
    ]
  }
)

// 2. Configuración tipográfica (Georgia)
#set text(
  font: "Times New Roman",
  size: 11pt,
  lang: "es",
  fill: luma(30)
)

// 3. Párrafos y espaciado
#set par(
  justify: true,
  leading: 0.7em,
  first-line-indent: 1.2em
)

// 4. Estilo de encabezados (secciones)
#set heading(numbering: "1.1.")
#show heading: it => {
  set text(font: "Times New Roman", weight: "bold", fill: luma(15))
  v(1.2em, weak: true)
  it
  v(0.6em, weak: true)
}

// 5. Bloque de título, autor y fecha
#align(center)[
  #text(size: 20pt, weight: "bold")[
    Autenticación de red con certificados (EAP-TLS)
  ]
  
  #v(0.6em)
  
  #text(size: 11pt, style: "italic")[
    Pablo Cano Navajas, Alberto Fraile Infantes, Santiago Alzate Echeverry \
    #text(size: 9.5pt, fill: luma(100))[Máster Ciberseguridad — #datetime.today().display("[day]/[month]/[year]")]
  ]
]

#v(1em)

// 6. Resumen (Abstract) opcional
#pad(x: 1.5cm)[
  #set text(size: 9.5pt)
  #set par(first-line-indent: 0pt)
  *Resumen:* Implementación de EAP-TLS sobre FreeRADIUS. Usuarios y grupos en LDAP, VLAN asignada según el grupo al que se pertenezca. EAP-TTLS/PAP vs EAP-TLS.
]

// Bloques de código dentro de una caja visual
#show raw.where(block: true): it => {
  set text(font: "DejaVu Sans Mono", size: 8.8pt)
  block(
    fill: luma(245),
    stroke: 0.6pt + luma(200),
    radius: 4pt,
    inset: 10pt,
    width: 100%,
    breakable: true,
    it
  )
}

#v(1.2em)
#line(length: 100%, stroke: 0.5pt + luma(200))
#v(1em)

#outline()

// ==========================================
// CONTENIDO DEL ARTÍCULO
// ==========================================

= Introducción

La presente memoria trata acerca del trabajo fin de modulo número 1: Autenticación de red con certificados.
El contexto es el siguiente: En la empresa *Ibertex Logística* un atacante entró conectandose a una toma de red libre.
Nuestro objetivo es mitigar esto implementando un servidor FreeRADIUS utilizando EAP-TLS (Extensible Authentication Protocol - Transport Layer Security), 
que permite la autenticación de usuarios utilizando certificados digitales, evitando el uso de usuarios y contraseñas. 
Esto es una mejora con respecto a lo visto en la práctica 6, donde el servidor RADIUS utilizaba usuario y contraseña.

El objetivo principal es el siguiente: conseguir que el servidor RADIUS solo dé acceso a los equipos con un certificado válido emitido por la propia empresa.

== Alcance

Se habían propuesto 3 niveles:

- *Mínimo:* Crear una PKI propia con step-ca y pasar el FreeRADIUS de la P6 a EAPTLS. Probarlo con eapol_test, que hace a la vez de cliente y de switch: un certificado válido entra; uno revocado o caducado no entra.
- *Ampliación:* Llevar usuarios y grupos a LDAP y hacer que RADIUS devuelva una VLAN distinta según el grupo. En una red real la aplicaría el switch; aquí se comprueba en la respuesta del servidor. Simular con radclient el acceso de una impresora sin certificado (MAB).
- *Excelencia*, a elegir:
	- Capturar con Wireshark las autenticaciones con EAP-TTLS/PAP (la de la P6) y con EAP-TLS, y explicar qué ganamos en seguridad.
	- Un LLM genera la política de acceso de FreeRADIUS a partir de requisitos y se valida con pruebas automáticas con eapol_test.

En nuestro caso, hemos implementado los 3 puntos, eligiendo en el apartado de _Excelencia_ capturar con wireshark y analizar posteriormente las dos capturas.

== Estructura del repositorio

TO-DO: Se queda para una vez preparado el zip con el entregable final. A su vez, aquí se podría explicar el despliegue y pruebas.

= Crear una PKI propia y FreeRADIUS sobre EAP-TLS

Para este trabajo, se han simulado los elementos de red en contenedores docker, ya que se usará un entorno virtualizado. La red virtualizada que utilizarán internamente los contenedores es
`172.30.0.0/24`.

#figure(
  image("assets/Pasted image 20261209131232.png", width: 50%),
  caption: [Esquema de red virtualizado]
) <esquemaRed>
// Al final habrá que cambiar la imagen, se ve fatal.

Los siguientes componentes son:
- _step-ca_: Es la autoridad que crea y firma los certificados. Se puede entender como la entidad que confirma que un certificado pertenece realmente a un equipo autorizado.
- _FreeRADIUS_: Es quien toma la decisión final. Comprueba el certificado, consulta LDAP y devuelve ACCEPT o REJECT.
- _OpenLDAP_: Guarda información de usuarios y grupos. Nos permite saber si un usuario es empleado o administrador.
- _eapol_test_: Simula un cliente 802.1X. Gracias a él podemos probar EAP-TLS sin tener un switch físico.
- _radclient_: Permite enviar directamente peticiones RADIUS. Lo usamos para simular MAB.

Aunque en la @esquemaRed se ve un switch, es simplemente ilustrativo, no estamos virtualizando ninguno. Tanto _eapol_test_ como _radclient_ se ejecutan en el equipo anfitrión, la VM con linux sobre la que estamos montando todo.
