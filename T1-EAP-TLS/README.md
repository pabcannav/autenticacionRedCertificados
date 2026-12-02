# T1 - Autenticación de red con certificados (EAP-TLS)

## Cómo levantar el laboratorio

Requisitos: Docker y Docker Compose (`docker compose version` debe funcionar).

```bash
cd T1-EAP-TLS
docker compose up -d --build     # 1. levantar step-ca y FreeRADIUS
```

La primera vez, como `pki/` está vacío, **step-ca crea la CA automáticamente**
(raíz + intermedia) y guarda la contraseña de la CA en `pki/secrets/password`.
Cada persona del equipo genera su propia CA local. Nada secreto se sube a git.

Antes del paso 2, guarda la contraseña del provisioner `admin` (ver sección siguiente).

```bash
./scripts/issue-certs.sh         # 2. emitir certificados de servidor y cliente
docker exec freeradius eapol_test -c /clients/eap-tls-valid.conf -a 127.0.0.1 -s testing123 | tail -1
# 3. → SUCCESS
```

> Los certificados de step-ca duran **24 horas**. Si la prueba falla al día
> siguiente, vuelve a ejecutar `./scripts/issue-certs.sh`.

## Guardar la contraseña del provisioner `admin`

Solo aparece **una vez** en los logs del primer arranque. La usa
`issue-certs.sh` para pedir certificados a la CA.

```bash
docker compose logs step-ca | grep -i password
printf '%s' 'LA_CONTRASEÑA' > pki/secrets/provisioner_password
chmod 600 pki/secrets/provisioner_password
```

## Comprobaciones

```bash
docker compose logs step-ca | tail -5      # "Serving HTTPS on :9000"
curl --cacert pki/certs/root_ca.crt https://localhost:9000/health   # {"status":"ok"}
docker compose logs freeradius | tail -3   # "Ready to process requests"
```

## Empezar de cero

```bash
docker compose down
rm -rf pki/* && touch pki/.gitkeep
docker compose up -d
```

Después hay que volver a guardar la contraseña del provisioner y ejecutar
`./scripts/issue-certs.sh`.

## Problemas conocidos

- **`permission denied` en Linux:** el contenedor de step-ca corre con el usuario 1000.
  Si tu usuario tiene otro UID: `sudo chown -R 1000:1000 pki`.
- **No subir nunca** `pki/secrets/`, claves ni certificados. El `.gitignore` ya lo evita.
