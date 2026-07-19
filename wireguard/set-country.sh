#!/usr/bin/env bash
# Point a Mullvad device group at a (random) relay in the given country.
#   ./set-country.sh <group 1-4> <country-code>     e.g.  ./set-country.sh 1 ch
#   ./set-country.sh list                           show country codes
# Rewrites PublicKey/Endpoint in config/wg<N>.conf and bounces the uplink if
# the stack is running. The device key/address never change, so peers and
# their QR codes survive every country switch. Run on the server; needs jq.
set -euo pipefail
cd "$(dirname "$0")"
API=https://api.mullvad.net/public/relays/wireguard/v1/

if [ "${1:-}" = list ]; then
  curl -fsSL "$API" | jq -r '.countries[] | "\(.code)\t\(.name)"'
  exit 0
fi

group="${1:?usage: $0 <group 1-4|list> <country-code>}"
country="${2:?usage: $0 <group 1-4> <country-code>}"
case "$group" in 1|2|3|4) ;; *) echo "group must be 1-4" >&2; exit 1 ;; esac

conf="config/wg${group}.conf"
if [ ! -f "$conf" ]; then
  echo "$conf doesn't exist — create the group first (wg-uplink.conf.example" >&2
  echo "has the 5 steps: Mullvad device -> cp template -> keys -> this script)" >&2
  exit 1
fi

relay=$(curl -fsSL "$API" | jq -r --arg c "$country" \
  '.countries[] | select(.code == $c) | .cities[].relays[]
   | "\(.public_key) \(.ipv4_addr_in) \(.hostname)"' | shuf -n 1)
if [ -z "$relay" ]; then
  echo "no WireGuard relays for '$country' — codes: $0 list" >&2
  exit 1
fi
read -r pubkey ip host <<<"$relay"

sed -i \
  -e "s|^PublicKey *=.*|PublicKey = $pubkey|" \
  -e "s|^Endpoint *=.*|Endpoint = $ip:51820|" "$conf"
echo "group $group -> $host ($ip)"

# peers of this group stay fail-closed (blackhole rule) during the bounce
if docker compose ps --status running wireguard 2>/dev/null | grep -q wireguard; then
  docker compose exec wireguard sh -c \
    "wg-quick down wg$group 2>/dev/null || true; wg-quick up wg$group"
  echo "wg$group restarted"
else
  echo "stack not running — applies on next start"
fi
