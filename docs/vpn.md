# vpn (gluetun — outbound Mullvad tunnel)

[gluetun](https://github.com/qdm12/gluetun) maintains one Mullvad WireGuard
tunnel and acts as the network container for everything that must egress
through it. Credentials (the `[Interface] PrivateKey` + `Address` from a
Mullvad WireGuard config) live in `vpn/.env`; endpoint and server public key
are *not* needed — gluetun ships Mullvad's relay list, filtered with
`SERVER_COUNTRIES=` / `SERVER_CITIES=`. `TZ` and `FIREWALL_OUTBOUND_SUBNETS`
sit in `compose.yaml` instead, built from `TZ` and `LAN_SUBNET` in the root
`.env` — a value set in both places resolves to the `compose.yaml` one, since
`environment:` outranks `env_file:`.

## The shared-namespace pattern (the complex part)

SearXNG, Redlib and Odysseus's three containers declare
`network_mode: "container:gluetun"`. That is not "same network" — it is the
**same network namespace**: one shared IP stack, as if all processes ran on
one machine whose only route is the tunnel. gluetun's firewall is the kill
switch: tunnel down → *nothing* leaves, DNS included. Nothing ever falls back
to the home IP.

Mechanical consequences:

- `container_name: gluetun` is pinned (the only stack that does this)
  because `network_mode: "container:…"` and nginx (`gluetun:<port>`) address
  it by name.
- Tenants cannot publish ports — **their host ports live here** in
  `vpn/compose.yaml`: 8082 (searxng), 8083→8080 (redlib), 7000 (odysseus UI),
  `127.0.0.1:`8100→8000 (chromadb), `127.0.0.1:`8091→80 (ntfy).
- Inside the namespace everyone is `localhost`; ports must not collide
  (redlib owns 8080, searxng binds 8082, odysseus talks to chromadb/searxng
  on localhost). gluetun's own control server is moved off its `:8000`
  default to `127.0.0.1:8001` — chromadb owns 8000.
- `extra_hosts: host.docker.internal:host-gateway` is declared **here** and
  inherited by every tenant (compose forbids it on containers without their
  own namespace) — that's how Odysseus reaches host services like Ollama.
- The `vpn` stack is first in `STACKS`; tenants fail to start if the gluetun
  container doesn't exist, and need `./homeserver.sh restart searxng redlib
  odysseus` after gluetun is **recreated** (image bump), because their
  namespace reference goes stale.

## DNS

gluetun's internal resolver forwards plaintext to Mullvad's in-tunnel DNS
(`10.64.0.1`) instead of the default DoT-to-Cloudflare — one party sees the
queries instead of two, and the address only exists inside the tunnel, so it
can't leak (tunnel down = unreachable). No fallback entry: Mullvad hijacks
all plaintext :53 in-tunnel and answers it itself, so one would be a no-op.

## Mullvad for other LAN devices

Two LAN-only proxies ride the same tunnel — **never forward these ports**
(that would be an open proxy for the internet):

- HTTP proxy `192.168.1.100:8888`
- Shadowsocks `192.168.1.100:8388` (TCP+UDP, cipher
  `chacha20-ietf-poly1305`, password in `vpn/.env`) — the better choice for
  phones.

## What stays off the tunnel, and why

Nextcloud, Invidious, Lavalink, and everything else egress directly:
YouTube/Reddit block datacenter/VPN IPs (Invidious would die), and inbound
hosting must answer on the home IP anyway — Mullvad has no port forwarding.
The tunnel is for the privacy-sensitive *outbound* frontends only.

## Verifying

```sh
docker exec gluetun wget -qO- https://am.i.mullvad.net/connected
curl -x http://192.168.1.100:8888 https://am.i.mullvad.net/connected   # from LAN
```
