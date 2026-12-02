echo "=== DIRECTORIO ACTUAL ==="
pwd

echo "=== FICHERO EN UBUNTU ==="
ls -l ./pki/secrets/password
stat ./pki/secrets/password

echo "=== MONTAJE DOCKER ==="
docker inspect step-ca --format '{{json .Mounts}}'

echo "=== FICHERO DESDE EL CONTENEDOR ==="
docker exec step-ca sh -c '
  echo "Usuario:"
  id
  echo "Directorio /home/step:"
  ls -ld /home/step /home/step/secrets
  echo "Password:"
  ls -l /home/step/secrets/password
  test -r /home/step/secrets/password && echo "LECTURA CORRECTA" || echo "NO SE PUEDE LEER"
'
