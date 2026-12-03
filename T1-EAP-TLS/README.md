# T1 - Autenticación de red con certificados (EAP-TLS)

## Cómo levantar el laboratorio

Requisitos: Docker y Docker Compose (`docker compose version` debe funcionar) y `python3`.

```bash
cd T1-EAP-TLS
docker compose up -d --build     # 1. levantar step-ca y FreeRADIUS
sleep 5
./scripts/setup-ca.sh            # 2. configurar la CA (CRL, plantilla, contraseña)
./scripts/issue-certs.sh         # 3. emitir certificados de servidor y cliente
docker exec freeradius eapol_test -c /clients/eap-tls-valid.conf -a 127.0.0.1 -s testing123 | tail -1
# 4. → SUCCESS
```

La primera vez, como `pki/` está vacío, **step-ca crea la CA automáticamente**
(raíz + intermedia). Cada persona del equipo genera su propia CA local.
Nada secreto se sube a git (ver `.gitignore`).

> Los certificados duran **24 horas**. Si la prueba falla al día siguiente,
> vuelve a ejecutar `./scripts/issue-certs.sh`.

## Qué hace cada script

| Script | Qué hace |
|---|---|
| `setup-ca.sh` | Guarda la contraseña del provisioner `admin` (sale una sola vez en los logs), activa la CRL con `generateOnRevoke` en `http://ca:9001/1.0/crl`, asigna la plantilla `step/templates/lab.tpl` y permite certificados de 1 minuto. Se puede repetir sin romper nada. |
| `issue-certs.sh` | Emite el certificado del servidor RADIUS y el del cliente, los copia a FreeRADIUS y `clients/`, y reinicia FreeRADIUS. |

## Comprobaciones

```bash
docker compose logs step-ca | tail -5      # "Serving HTTPS on :9000"
curl --cacert pki/certs/root_ca.crt https://localhost:9000/health   # {"status":"ok"}
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:9001/1.0/crl   # 200 (CRL publicada)
docker compose logs freeradius | tail -3   # "Ready to process requests"
```

## Empezar de cero

```bash
docker compose down
rm -rf pki/*
docker compose up -d
sleep 5
./scripts/setup-ca.sh
./scripts/issue-certs.sh
```

## Problemas conocidos

- **`setup-ca.sh` dice que la contraseña ya no está en los logs:** el contenedor se
  recreó después de crear la CA, y step-ca solo la muestra una vez. Empieza de cero.
- **`failed to decrypt JWE: invalid password`:** `pki/secrets/provisioner_password` es de
  una CA anterior. Empieza de cero.
- **`permission denied` en Linux:** el contenedor de step-ca corre con el usuario 1000.
  Si tu usuario tiene otro UID: `sudo chown -R 1000:1000 pki`.
- **No subir nunca** `pki/`, claves ni certificados. El `.gitignore` ya lo evita.
