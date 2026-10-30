#!/bin/sh
# Uso:
#   ./run.sh          levanta el servicio local con go run
#   ./run.sh docker   construye la imagen y lo levanta en Docker
set -e

cd "$(dirname "$0")"

IMAGE=notification-service
RABBIT_CONTAINER=rabbitmq

if [ ! -f .env ]; then
  echo "No existe .env, creándolo desde .env.example (completá los valores)"
  cp .env.example .env
fi

env_value() {
  grep "^$1=" .env | tail -n 1 | cut -d= -f2-
}

start_rabbit_if_needed() {
  if nc -z localhost 5672 >/dev/null 2>&1; then
    return
  fi
  echo "RabbitMQ no está corriendo en localhost:5672, levantándolo en Docker..."
  if docker ps -a --format '{{.Names}}' | grep -qx "$RABBIT_CONTAINER"; then
    docker start "$RABBIT_CONTAINER" >/dev/null
  else
    docker run -d --name "$RABBIT_CONTAINER" -p 5672:5672 -p 15672:15672 rabbitmq:3-management >/dev/null
  fi
  printf "Esperando a RabbitMQ"
  until nc -z localhost 5672 >/dev/null 2>&1; do
    printf "."
    sleep 1
  done
  echo
}

if [ "$1" = "docker" ]; then
  docker build -t "$IMAGE" .

  # adentro del contenedor localhost es el propio contenedor
  rabbit_url=$(env_value RABBIT_URL)
  rabbit_url=${rabbit_url:-amqp://guest:guest@localhost:5672/}
  case "$rabbit_url" in
    *@localhost:* | *@127.0.0.1:*) start_rabbit_if_needed ;;
  esac
  rabbit_url=$(echo "$rabbit_url" | sed -e 's/@localhost:/@host.docker.internal:/' -e 's/@127\.0\.0\.1:/@host.docker.internal:/')

  port=$(env_value PORT)
  port=${port:-8080}
  host_port=${HOST_PORT:-$port}
  if nc -z localhost "$host_port" >/dev/null 2>&1; then
    echo "El puerto $host_port ya está en uso, probá con otro: HOST_PORT=8081 ./run.sh docker"
    exit 1
  fi

  set -- --rm -p "$host_port:$port" --env-file .env -e "RABBIT_URL=$rabbit_url"
  if [ -f credentials/firebase.json ]; then
    set -- "$@" -e "FCM_CREDENTIALS_JSON_B64=$(base64 < credentials/firebase.json | tr -d '\n')"
  fi

  exec docker run "$@" "$IMAGE"
fi

if [ -z "$FCM_CREDENTIALS_PATH" ] && ! grep -q '^FCM_CREDENTIALS_PATH=' .env && [ -f credentials/firebase.json ]; then
  export FCM_CREDENTIALS_PATH="$PWD/credentials/firebase.json"
fi

# grpc v1.81 no compila con Go >= 1.27 sin el http2 legacy de x/net
exec go run -tags http2legacy ./cmd "$@"
