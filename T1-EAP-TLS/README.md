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
