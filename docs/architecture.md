# Architecture

One Linux host runs ~20 docker-compose **stacks** - one directory per stack,
each self-contained (`compose.yaml` + configs + gitignored `.env`), all
orchestrated by `homeserver.sh`. The repo is edited on a laptop and rsync'd
to `/opt/HomeserverStack` on the server (README steps 1–4); the server never needs
git.

## Traffic map

```
                          INTERNET
                             │
              router forwards: 80, 443, 51820/udp,
                    5223, 5443 (, 22000)
                             │
        ┌────────────────────┼───────────────────────┐
        │ 80/443             │ 51820/udp             │ 5223 / 5443
   ┌────▼─────┐        ┌─────▼──────┐          ┌─────▼──────┐
   │  nginx   │        │ wireguard  │          │  simplex   │
   │ (proxy)  │        │ (inbound   │          │ SMP + XFTP │
   └────┬─────┘        │  VPN)      │          │ (own TLS)  │
        │ proxy net    └────────────┘          └────────────┘
        │ 172.30.0.0/16
  ┌─────┴──────────────────────────────────────────┐
  │ homepage · authelia · nextcloud · syncthing ·  │
  │ invidious · kiwix · plik · lavalink · beszel · │
  │ uptime-kuma · portainer · wg-UI · gluetun ─────┼── Mullvad ──▶ internet
  │      │                         │ shared netns  │   (egress)
  │      │                         ├ searxng       │
  │      │                         ├ redlib        │
  │      │                         └ odysseus (×3) │
  └──────┼─────────────────────────────────────────┘
         │ data net 172.31.0.0/16 (internal, no route out)
  ┌──────┴──────────────────────────┐
  │ mariadb · postgres  ·  valkey   │  nextcloud · authelia · uptime-kuma
  └─────────────────────────────────┘  invidious · plik

   blocky (53/4000) answers the LAN directly — never forwarded
```

Two ways in, by design:

- **LAN**: `http://192.168.1.100:<port>` — every stack publishes a plain HTTP
  port, no login gate. This is the fallback when nginx is down and the whole
  interface when `PROXY=none` is set in the root `.env` (homeserver.sh then
  skips the nginx stack entirely).
- **Internet**: `https://<sub>.example.com` through nginx — TLS, one wildcard
  cert, and Authelia in front of everything that lacks its own login.

Two services sit **outside** nginx on purpose: WireGuard and the SimpleX
relays authenticate cryptographically at the protocol level, speak their own
TLS/UDP, and gain nothing from an HTTP proxy (details in their docs).

## Two shared networks

Both are **external** docker networks, created by `homeserver.sh up` if
missing, and both work by name: every container resolves the others' **compose
service names** through Docker's embedded DNS at `127.0.0.11`. No stack sets
`container_name` — service names are the contract.

| Network | Subnet | Who joins | What for |
|---|---|---|---|
| `proxy` | `172.30.0.0/16` | every HTTP stack + nginx | nginx reaches apps as `http://nextcloud:80`, `http://authelia:9091`, … |
| `data` | `172.31.0.0/16`, `--internal` | mariadb, postgres, valkey and their five clients | apps reach `mariadb:3306` / `postgres:5432` / `valkey:6379` |

`data` is created `--internal`: the bridge has no route off the host, so the
database containers - which sit on nothing else - cannot reach the internet at
all. Their clients are on `data` *and* something external, and Docker only ever
offers a default gateway on a non-internal network, so their egress is
unaffected. Details in [data.md](data.md).

Exceptions to the service-name rule:

- **gluetun** pins `container_name: gluetun` because other stacks join its
  network *namespace* by that name (see below) — nginx reaches the tenants as
  `gluetun:<port>`.
- **nextcloud's cron** container is the one that needs a third network: `data`
  for the database plus the stack's own `default` bridge, because `data` gives
  it no way out and some background jobs need the internet.

## Egress: two paths out

Most stacks egress directly through the home connection (Invidious and
Lavalink *must* — YouTube blocks VPN IPs, and inbound hosting needs the home
IP anyway). SearXNG, Redlib and all three Odysseus containers instead run
inside **gluetun's network namespace** (`network_mode: "container:gluetun"`):
they share its Mullvad tunnel and its kill switch — tunnel down means *no*
traffic, never a leak through the home IP. Consequences that follow from
shared-namespace mechanics:

- their published LAN ports live in `vpn/compose.yaml` (a container without
  its own network namespace cannot publish ports);
- inside the namespace they are all `localhost` to each other, so each needs
  a unique port (redlib 8080, searxng 8082, odysseus 7000/8000/80);
- the `vpn` stack must start first (`STACKS` order) and the tenants need a
  restart whenever the gluetun container is recreated.

## Domain privacy & TLS

The design goal: **an IP scanner must never learn the domain.**

- nginx serves real vhosts only when the client sends a known hostname (SNI).
  The `default_server` catch-alls answer the bare IP with `return 444`
  (connection dropped) and present a self-signed **snakeoil cert with
  `CN=none`** — the real wildcard cert, which would name the domain, is never
  shown. Every catch-all hit lands in `scanners.log` → instant fail2ban ban.
- The wildcard certificate (`nginx/certs/fullchain.pem` + `privkey.pem`,
  gitignored) is user-supplied — there is **no ACME client** in the stack.
  nginx reloads every 6 h, so renewals are just overwriting two files.
- The SimpleX relays speak raw TLS on their own ports, so the same leak
  exists there — closed by re-issuing their certs with `CN=none` post-init
  (their clients pin fingerprints and ignore names; see [simplex.md](simplex.md)).
- Every vhost sends `X-Robots-Tag: noindex, nofollow`.

## Auth tiers

| Tier | Services | Mechanism |
|---|---|---|
| Authelia-gated (no own login) | homepage (root domain), invidious, redlib, searx, kiwix | nginx `auth_request` → Authelia session (see [authelia.md](authelia.md)) |
| Authelia **and** own login | wireguard dashboard, portainer | both, layered |
| Own login only | nextcloud, syncthing, odysseus, plik*, lavalink, beszel, uptime-kuma, auth itself | app-level |
| LAN-only, no auth | blocky (DNS), gluetun proxies (8888/8388) | never forwarded on the router |
| Protocol-level crypto | wireguard (51820), simplex (5223/5443) | keys / fingerprints + passwords in addresses |

\* plik runs with accounts disabled — anonymous by design, bounded by TTL
and size caps ([plik.md](plik.md)).

The LAN ports bypass all gates — the router's forwarding list is the actual
perimeter.

## Where the host-specific values live

Tracked files never contain real values. Everything host-specific comes from
the **root `.env`** (`DOMAIN`, `TZ`, `SERVER_HOSTNAME`, `LAN_IP`,
`LAN_SUBNET`, plus `PROXY` for `homeserver.sh` itself). `homeserver.sh` passes
it to every stack ahead of the stack's own file — `docker compose --env-file
./.env --env-file <stack>/.env` — so `${DOMAIN}` and friends resolve in every
`compose.yaml`, and the per-stack `.env` (real secrets, gitignored) still wins
where it sets the same key. The shell environment outranks both, which is
Compose's own precedence rule, not something this repo adds.

Secrets normally live in the per-stack `.env`, with one deliberate exception:
the **shared database credentials** are in the root `.env`. Two different
stacks need each of those values - `data` to create the role, the app to log in
with it - and the root file is the only one both of them are handed
([data.md](data.md#credentials-live-in-the-root-env)).

Config files that compose does not interpolate reach the same values through
whatever their own app provides:

| File | Mechanism |
|---|---|
| `nginx/templates/*.conf.template` | the nginx image's `envsubst` entrypoint step, output to `conf.d/` on a tmpfs; `NGINX_ENVSUBST_FILTER` limits it to `DOMAIN`/`LAN_IP` so nginx's own `$host`, `$scheme` … survive |
| `authelia/config/configuration.yml` | Authelia's Go-template filter, `{{ env "DOMAIN" }}`, enabled with `X_AUTHELIA_CONFIG_FILTERS=template` |
| `homepage/config/*.yaml` | homepage's own `{{HOMEPAGE_VAR_*}}` substitution, fed by `HOMEPAGE_VAR_DOMAIN`/`HOMEPAGE_VAR_HOSTNAME` |
| `wireguard/wg-rules.sh` | plain shell, reads `$LAN_SUBNET` from the container environment |

The one exception is **blocky**, which has no variable substitution at all.
Its config is therefore a folder that blocky merges in lexical order: tracked
`config/00-base.yml` holds everything generic, gitignored
`config/10-local.yml` (with a `.example` beside it) holds the LAN records that
name this machine. The docs and the `.example` files still say `example.com`
and `192.168.1.100` — as illustration only; nothing rewrites them any more.

## homeserver.sh

A ~60-line dispatcher: `./homeserver.sh <up|down|pull|restart|ps|logs|config>
[stack…]`. Every command loops over `STACKS` (or the given subset) and runs
`docker compose --project-directory <stack> --env-file ./.env [--env-file
<stack>/.env] …`. Because the explicit `--env-file` flags replace Compose's
automatic `.env` discovery, the stack's own file has to be listed too — and
being listed *last* is what keeps it overriding the root one. Points that
matter:

- `STACKS` order: `vpn` first (netns dependency), then `data` (four stacks
  need a database before they can start), `nginx` prepended only when
  `PROXY=nginx`.
- `odysseus` is the one **built** stack (`up -d --build`, `pull` becomes
  `build --pull`) — it's a patched upstream clone, not an image.
- `up` creates the `proxy` and `data` networks on demand.
- Run stacks through the script, not `cd <stack> && docker compose up`: the
  bare form sees only the stack's own `.env`, so every `${DOMAIN}` would come
  up empty.

## State, backups, updates

- **Two database volumes for five apps**: `data_mariadbdata` holds
  `nextcloud`, `authelia` and `kuma`; `data_pgdata` holds `invidious` and
  `plik`. Back both up with `mariadb-dump` / `pg_dumpall` rather than by
  copying the directories ([data.md](data.md#backups)). `data_valkeydata` is
  cache and sessions - disposable.
- **Named volumes** (under `/var/lib/docker/volumes/`): `data_mariadbdata`,
  `data_pgdata`, `nextcloud_nextcloud`, `plik_plik-files`,
  `uptime-kuma_kuma-data`, `portainer_portainer-data`,
  `fail2ban_fail2ban-data`. **Bind dirs**:
  `syncthing/data`,
  `authelia/config` (users + config; its database is in mariadb now),
  `beszel/beszel_data`,
  `simplex/smp` + `simplex/xftp` (server identity — irreplaceable),
  `wireguard/config` + `wireguard/data` (peer keys). Back these up; never
  `rsync --delete` over the bind dirs.
- **Images are pinned to exact versions** — updates are deliberate: bump the
  tag in the stack's compose.yaml, `./homeserver.sh pull <stack> && up
  <stack>`. Stateful caveats: Nextcloud upgrades one major at a time, MariaDB
  one major at a time and forwards only, Postgres not in place at all (a major
  jump is a dump/restore), Syncthing is held on 1.x intentionally.

## Failure modes worth knowing

- **mariadb down** → authelia won't start, so every gated vhost 500s; plus
  nextcloud and uptime-kuma are down. The biggest blast radius on the box,
  which is the price of a shared database.
- **postgres down** → invidious 502s and plik won't start; nothing else
  notices. Everything file-backed (beszel, portainer, syncthing, kiwix,
  blocky…) is unaffected by either.
- **Authelia down** → every gated vhost 500s (the `auth_request` subrequest
  fails). Ungated services keep working.
- **Blocky down** → the whole LAN "loses internet" (it's the DHCP-advertised
  DNS). The Uptime-Kuma DNS monitor is the alarm; `./homeserver.sh restart
  blocky` the fix.
- **gluetun down/recreated** → searxng/redlib/odysseus unreachable (they
  live in its namespace) until it's back *and* they're restarted.
- **nginx down** → LAN ports still work (that's why they exist).
