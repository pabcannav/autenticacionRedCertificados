problema: open /home/step/secrets/password: no such fiile or directory: #no existe este archivo que es el que busca el CA por el config step-ca tiene restart until shutoff entonces se queda en un bucle de reinicio

analysis: el archivo compose file monta el pki folder como /home/step entonces en la maquina del usuario es T1-EAP-TLS/pki/secrets/password que no existe

anaylisis: para comprobar que no se encuentra el archivo correcto corri el siguiente script:
	cp pki/password.txt pki/secrets/password # copiar la contrasena guardada en el path correcto
	docker compose restart step-ca
	docker compose lgos step-ca | tail -5 # queremos ver que el contenedor no sigue buclado mas bien denega la coneccion por ser la contrasena equivocada
	
resultado:
	step-ca  | error decrypting /home/step/secrets/intermediate_ca_key: x509: decryption password incorrect
	step-ca  | badger 2026/12/02 16:40:08 INFO: All 0 tables opened in 0s
	step-ca  | badger 2026/12/02 16:40:08 INFO: Replaying file id: 0 at offset: 0
	step-ca  | badger 2026/12/02 16:40:08 INFO: Replay took: 77µs
	step-ca  | error decrypting /home/step/secrets/intermediate_ca_key: x509: decryption password incorrect

interpretacion: con esto confirmamos 2 cosas, que la contrasena guardada en password.txt es la incorrecta y que el problema es que el contenedor no encuentra el archivo en pki/secrets/password

solucion: corri el siguiente script para conseguir la contrasena correcta
	git show origin/writeups:notas/2026-12-01.md | grep "Password:" #copiar la contrasena
	printf '%s' 'Contrasena_guardada' > pki/secrets/password
	chmod 600 pki/secrets/password
	docker compose restart step-ca
	docker compose logs step-ca | tail -5
	curl -k https://localhost:9000/health

resultado:
santiagoalzate@Santiagos-MacBook-Pro T1-EAP-TLS % docker compose logs step-ca | tail -5
	step-ca  | 2026/12/02 16:41:37 Config file: /home/step/config/ca.json
	step-ca  | 2026/12/02 16:41:37 The primary server URL is https://ca:9000
	step-ca  | 2026/12/02 16:41:37 Root certificates are available at https://ca:9000/roots.pem
	step-ca  | 2026/12/02 16:41:37 X.509 Root Fingerprint: 662fec02f915a5d34b6f9a58697cb8c899f7400100cb29d10c87e63135a4d871
	step-ca  | 2026/12/02 16:41:37 Serving HTTPS on :9000 ...

	santiagoalzate@Santiagos-MacBook-Pro T1-EAP-TLS % curl -k https://localhost:9000/health
	{"status":"ok"}
	
como podemos ver el servidor ya esta corriendo y listo para servir a clientes
