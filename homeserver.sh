# Usage: ./homeserver.sh <up|down|pull|restart|ps|logs|config> [stack...]
set -euo pipefail
cd "$(dirname "$0")"
. ./.env

STACKS=(vpn data wireguard authelia blocky homepage nextcloud syncthing invidious redlib searxng odysseus kiwix plik lavalink simplex beszel uptime-kuma portainer)
case "${PROXY:-nginx}" in
  nginx) STACKS=("$PROXY" "${STACKS[@]}") ;;
  none) ;;
  *) echo "PROXY in .env must be nginx or none" >&2; exit 1 ;;
esac

cmd="${1:-}"
shift || true
targets=("$@")
[ ${#targets[@]} -eq 0 ] && targets=("${STACKS[@]}")

dc() {
  d="$1"; shift
  env_args=(--env-file ./.env)
  [ -f "$d/.env" ] && env_args+=(--env-file "$d/.env")
  docker compose --project-directory "$d" "${env_args[@]}" "$@"
}

ensure_networks() {
  docker network inspect proxy >/dev/null 2>&1 \
    || docker network create --subnet 172.30.0.0/16 proxy
  # --internal: postgres/valkey get no route off the host. Their clients are
  # multi-homed (data + proxy) and take their default route from proxy.
  docker network inspect data >/dev/null 2>&1 \
    || docker network create --subnet 172.31.0.0/16 --internal data
}

case "$cmd" in
  up)
    ensure_networks
    for s in "${targets[@]}"; do
      echo "== $s"
      if [ "$s" = odysseus ]; then dc "$s" up -d --build; else dc "$s" up -d; fi
    done ;;
  down)
    for s in "${targets[@]}"; do echo "== $s"; dc "$s" down; done ;;
  pull)
    for s in "${targets[@]}"; do
      echo "== $s"
      if [ "$s" = odysseus ]; then dc "$s" build --pull; else dc "$s" pull; fi
    done ;;
  restart)
    for s in "${targets[@]}"; do echo "== $s"; dc "$s" restart; done ;;
  ps)
    for s in "${targets[@]}"; do echo "== $s"; dc "$s" ps; done ;;
  logs)
    [ $# -eq 0 ] && { echo "usage: $0 logs <stack>" >&2; exit 1; }
    for s in "${targets[@]}"; do dc "$s" logs -f --tail=70; done ;;
  config)
    for s in "${targets[@]}"; do printf '%-14s' "$s"; dc "$s" config -q && echo OK; done ;;
  *)
    echo "usage: $0 <up|down|pull|restart|ps|logs|config> [stack...]" >&2
    echo "stacks: ${STACKS[*]}" >&2
    exit 1 ;;
esac
