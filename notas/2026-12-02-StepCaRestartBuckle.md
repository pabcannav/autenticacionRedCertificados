# Sesión 2 de diciembre: bucle de reinicio de step-ca

## Problema

Al levantar el laboratorio, el contenedor `step-ca` no arranca y repite este error:

```
step-ca  | error reading /home/step/secrets/password: open /home/step/secrets/password: no such file or directory
```

El CA busca su contraseña en `/home/step/secrets/password`, pero ese archivo no existe. Como en el `docker-compose.yml` el servicio tiene `restart: unless-stopped`, Docker lo reinicia cada vez que falla y se queda en un **bucle de reinicio**.

## Análisis

El `docker-compose.yml` monta la carpeta `pki/` como `/home/step` dentro del contenedor:

```yaml
volumes:
  - ./pki:/home/step
```

Por lo tanto, en la máquina del usuario el archivo que busca el CA es `T1-EAP-TLS/pki/secrets/password`, y ese archivo no existe. La contraseña se había guardado en `pki/password.txt`, que el CA nunca lee.

### Prueba: copiar `password.txt` al path correcto

Para comprobarlo, copié la contraseña guardada al path que busca el CA:

```bash
cp pki/password.txt pki/secrets/password   # copiar la contraseña guardada al path correcto
docker compose restart step-ca
docker compose logs step-ca | tail -5      # esperamos que ya no diga "no such file", sino que rechace la contraseña
```

**Resultado:**

```
step-ca  | error decrypting /home/step/secrets/intermediate_ca_key: x509: decryption password incorrect
step-ca  | badger 2026/12/02 16:40:08 INFO: All 0 tables opened in 0s
step-ca  | badger 2026/12/02 16:40:08 INFO: Replaying file id: 0 at offset: 0
step-ca  | badger 2026/12/02 16:40:08 INFO: Replay took: 77µs
step-ca  | error decrypting /home/step/secrets/intermediate_ca_key: x509: decryption password incorrect
```

### Interpretación

El error cambió, y eso confirma dos cosas:

1. **El path es el correcto:** el contenedor ya encuentra `pki/secrets/password` (ya no sale "no such file or directory").
2. **La contraseña de `password.txt` es incorrecta:** las claves se cifraron con la contraseña que se escribió durante el `step ca init`, no con la generada con `openssl rand`.

> Las líneas `badger ... INFO` no son errores: es la base de datos de step-ca abriéndose correctamente.

## Solución

Usé la contraseña real del `ca init`, que está en las notas del 1 de diciembre:

```bash
git show origin/writeups:notas/2026-12-01.md | grep "Password:"   # copiar la contraseña
printf '%s' 'Contraseña_guardada' > pki/secrets/password          # printf no añade salto de línea
chmod 600 pki/secrets/password
docker compose restart step-ca
docker compose logs step-ca | tail -5
curl -k https://localhost:9000/health
```

**Resultado:**

```
step-ca  | 2026/12/02 16:41:37 Config file: /home/step/config/ca.json
step-ca  | 2026/12/02 16:41:37 The primary server URL is https://ca:9000
step-ca  | 2026/12/02 16:41:37 Root certificates are available at https://ca:9000/roots.pem
step-ca  | 2026/12/02 16:41:37 X.509 Root Fingerprint: 662fec02f915a5d34b6f9a58697cb8c899f7400100cb29d10c87e63135a4d871
step-ca  | 2026/12/02 16:41:37 Serving HTTPS on :9000 ...
```

```
$ curl -k https://localhost:9000/health
{"status":"ok"}
```

El servidor ya está corriendo y listo para atender a los clientes.

> **Nota:** se usa `-k` porque el certificado del CA se emitió para el nombre `ca`, no para `localhost`.

## Pendiente

- El repo es público y contiene las claves privadas de la CA, y la contraseña está en las notas del 1 de diciembre. Hay que regenerar la CA y no subir `pki/secrets/` a git (rama `fix/step-ca-autoinit`). Con ese cambio, este procedimiento manual ya no hará falta: el CA se genera solo al arrancar.
