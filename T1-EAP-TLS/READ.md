# T1 - Autenticación de red con certificados (EAP-TLS)

## Cómo levantar el laboratorio

Requisitos: Docker y Docker Compose (`docker compose version` debe funcionar).

```bash
cd T1-EAP-TLS
docker compose up -d --build
docker compose ps        # los dos contenedores deben estar "Up"
```

La primera vez, como `pki/` está vacío, **step-ca crea la CA automáticamente**
(raíz + intermedia) y guarda la contraseña de la CA en `pki/secrets/password`.
Cada persona del equipo genera su propia CA local. Nada secreto se sube a git
(ver `.gitignore`).

## Guardar la contraseña del provisioner `admin`

Solo aparece **una vez** en los logs del primer arranque. Hace falta para
emitir certificados con `step ca certificate`.

```bash
docker compose logs step-ca | grep -i password
printf '%s' 'LA_CONTRASEÑA' > pki/secrets/provisioner_password
chmod 600 pki/secrets/provisioner_password
```

## Comprobaciones

```bash
docker compose logs step-ca | tail -5    # "Serving HTTPS on :9000"
curl --cacert pki/certs/root_ca.crt https://localhost:9000/health   # {"status":"ok"}
docker compose logs freeradius | tail -3   # "Ready to process requests"
docker exec freeradius radtest test test 127.0.0.1 0 testing123   # Access-Reject = el servidor responde
```

## Empezar de cero

```bash
docker compose down
rm -rf pki/* && touch pki/.gitkeep
docker compose up -d
```

## Problemas conocidos

- **`permission denied` en Linux:** el contenedor de step-ca corre con el usuario 1000.
  Si tu usuario tiene otro UID: `sudo chown -R 1000:1000 pki`.
- **No subir nunca** `pki/secrets/` ni contraseñas. El `.gitignore` ya lo evita.
