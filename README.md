# homeserver

Docker stacks for a Debian home server (`192.168.1.100` in all examples).
One folder per service,
each an independent compose project, controlled together via `./homeserver.sh`.
Everything is reachable two ways:

- **LAN**: `http://192.168.1.100:<port>` - direct, no login gate
- **Internet**: `https://<sub>.example.com` - through the reverse proxy, HTTPS,
  services without their own login sit behind the Authelia gate

| Service            | LAN port                          | Subdomain                                | Auth                             |
| ------------------ | --------------------------------- | ---------------------------------------- | -------------------------------- |
| Homepage dashboard | 8086                              | example.com                              | Authelia                         |
| Invidious          | 3000                              | invidious.example.com                    | Authelia                         |
| Redlib             | 8083                              | redlib.example.com                       | Authelia                         |
| SearXNG            | 8082                              | searx.example.com                        | Authelia                         |
| Kiwix              | 8085                              | kiwix.example.com                        | Authelia                         |
| Authelia           | 9091                              | auth.example.com                         | (is the gate)                    |
| Nextcloud          | 8081                              | nextcloud.example.com                    | own login                        |
| Plik               | 8084                              | plik.example.com                         | own/anonymous                    |
| Lavalink           | 2333                              | lavalink.example.com                     | password (`lavalink/.env`)       |
| Syncthing GUI      | 8384 (+22000 tcp/udp, 21027 udp)  | syncthing.example.com                    | own login                        |
| Odysseus           | 7000                              | odysseus.example.com                     | own login                        |
| Beszel             | 8090 (agent: 45876)               | beszel.example.com                       | own login                        |
| Uptime Kuma        | 3001                              | uptime.example.com                       | own login                        |
| Portainer          | 9000                              | portainer.example.com                    | Authelia + own login             |
| Blocky             | 53 dns, 4000 metrics              | - (LAN only!)                            | -                                |
| VPN (gluetun)      | 8888 http-proxy, 8388 shadowsocks | - (LAN only!)                            | -                                |
| WireGuard inbound  | 51820/udp (UI: 10086)             | wg.example.com (the UI)                  | Authelia + own login             |
| SimpleX SMP        | 5223/tcp                          | smp.example.com (direct TLS, not nginx)  | queue password (`simplex/.env`)  |
| SimpleX XFTP       | 5443/tcp (->443)                  | xftp.example.com (direct TLS, not nginx) | upload password (`simplex/.env`) |
| nginx              | 80 + 443                          | -                                        | -                                |
| data (mariadb + postgres + valkey) | - (internal network only) | -                              | passwords in the root `.env`     |
| fail2ban           | - (host network)                  | -                                        | -                                |

The reverse proxy reaches containers over the shared external docker network
`proxy` (172.30.0.0/16, created automatically by `homeserver.sh up`).

All databases live in **one `data` stack** - MariaDB 11.8, PostgreSQL 18 and
Valkey - reached over a second, `--internal` network `data` (172.31.0.0/16,
also auto-created). Nextcloud, Authelia and Uptime Kuma are on MariaDB;
Invidious and Plik on Postgres; Nextcloud's cache and Authelia's sessions in
Valkey. Two engines because Nextcloud needs InnoDB's row layout and Invidious
has no MySQL driver at all - the reasoning is in
[docs/data.md](docs/data.md). Beszel is the only service left with a database
of its own (PocketBase, SQLite-only by design). None of the three containers
publishes a port.

This file is the runbook; **how things work** is documented per component in
[`docs/`](docs/README.md) (start with `architecture.md`).

## How to proceed

### 0. Only after a fresh `git clone`

The repo deliberately excludes two kinds of files:

- **`odysseus/`** - an upstream clone. Recreate it and re-apply our patch:

  ```sh
  git clone https://github.com/pewdiepie-archdaemon/odysseus.git odysseus
  git -C odysseus apply ../odysseus-mullvad.patch
  ```

- **Secrets** - every `.env` (root, authelia, searxng,
  invidious, vpn, wireguard, lavalink, beszel, odysseus, simplex)
  plus `authelia/config/users_database.yml`,
  `blocky/config/10-local.yml` (has a `.example` beside it),
  `fail2ban/jail.d/HomeserverStack.local` (contains your SSH port, has a
  `.example` beside it) and the
  `wireguard/config/` + `wireguard/data/` dirs (server/uplink/peer keys).
  Restore them from your backup - keep copies in a password manager or
  encrypted storage, the repo alone cannot start the stacks.

### 1. Set your real values

```sh
cd ~/HomeserverStack
cp .env.example .env
$EDITOR .env
```

| Variable | What it is | Example |
| ----------------- | ----------------------------- | ---------------- |
| `DOMAIN` | your wildcard domain | `YOURDOMAIN.TLD` |
| `TZ` | container timezone | `Europe/Berlin` |
| `SERVER_HOSTNAME` | this machine's short name | `myserver` |
| `LAN_IP` | the server's LAN address | `192.168.1.100` |
| `LAN_SUBNET` | the LAN it sits on | `192.168.1.0/24` |

The same file also holds the **shared database credentials** - the one place
in this repo where secrets are not per-stack, because the `data` stack creates
the users and five other stacks log in with them:

| Variable | Used by |
| ----------------------------- | ------------------------------------ |
| `MARIADB_ROOT_PASSWORD` | mariadb itself (admin only) |
| `NEXTCLOUD_DB_PASSWORD` | data + nextcloud |
| `AUTHELIA_DB_PASSWORD` | data + authelia |
| `KUMA_DB_PASSWORD` | data + uptime-kuma |
| `POSTGRES_SUPERUSER_PASSWORD` | postgres itself (admin only) |
| `INVIDIOUS_DB_PASSWORD` | data + invidious |
| `PLIK_DB_PASSWORD` | data + plik |
| `VALKEY_PASSWORD` | valkey's `default` user - healthcheck only |
| `NEXTCLOUD_VALKEY_PASSWORD` | data + nextcloud |
| `AUTHELIA_VALKEY_PASSWORD` | data + authelia |

Fill all ten **before the first `up`**: the users and databases are created
on each server's first start only. `openssl rand -hex 24` each; changing one
later needs an `ALTER USER`/`ALTER ROLE` as well
([docs/data.md](docs/data.md)).

Then lock the file down, the default umask leaves it world-readable:

```sh
chmod 600 .env */.env
```

`homeserver.sh` hands this file to every stack (`docker compose --env-file
./.env --env-file <stack>/.env …`), and each service picks the values up its
own way - no file needs editing by hand:

- **compose files** substitute `${DOMAIN}`, `${TZ}`, `${LAN_IP}` … directly
- **nginx** renders `templates/*.conf.template` -> `conf.d/` through the
  image's built-in `envsubst` step on every start
- **Authelia** expands `{{ env "DOMAIN" }}` in `config/configuration.yml`
  (enabled by `X_AUTHELIA_CONFIG_FILTERS=template`)
- **homepage** expands `{{HOMEPAGE_VAR_DOMAIN}}` / `{{HOMEPAGE_VAR_HOSTNAME}}`
  in `config/*.yaml`

Three places variables cannot reach, so they are gitignored files you fill in
once:

```sh
cp blocky/config/10-local.yml.example blocky/config/10-local.yml
$EDITOR blocky/config/10-local.yml # blocky has no env vars
cp fail2ban/jail.d/HomeserverStack.local.example fail2ban/jail.d/HomeserverStack.local
$EDITOR fail2ban/jail.d/HomeserverStack.local # set your SSH port + LAN subnet
sed -i "s/example\.com/YOURDOMAIN.TLD/g" odysseus/.env # upstream clone
```

A per-stack `.env` overrides the root one for that stack, and your shell's
exported environment overrides both - so don't `export TZ` in the shell you
run `./homeserver.sh` from unless you mean it.

### 2. Set the Authelia password

Generate a hash:

```sh
docker run -it --rm authelia/authelia:4.39 authelia crypto hash generate argon2
```

Paste the `$argon2id$...` output into `authelia/config/users_database.yml`
replacing `REPLACE_WITH_ARGON2_HASH`. Quote it with single quotes.
(The file is gitignored; if it's missing after a fresh clone:
`cp authelia/config/users_database.yml.example authelia/config/users_database.yml`.)

### 3. First start

First, copy each of `.env.example` to `.env` and generate secrets for them with for example `openssl rand -hex 32`.
Then fill `vpn/.env` with your Mullvad WireGuard key/address (mapping is
described in that file and in the VPN section below) - gluetun starts first
and SearXNG/Redlib run inside its network. For the inbound VPN, put a
**second** Mullvad device's key/address into `wireguard/config/wg1.conf`,
then `./wireguard/set-country.sh 1 COUNTRY-CODE` fills the relay half -
COUNTRY-CODE is the two-letter Mullvad exit country for that group, e.g.
`jp` (Japan), `se` (Sweden) or `us` (USA);
`./wireguard/set-country.sh list` prints all of them.

Drop your wildcard certificate into `nginx/certs/` as `fullchain.pem` +
`privkey.pem` (see `nginx/certs/README.md`) - every vhost needs it to start.
Also generate snakeoil cert as described in README in `nginx/certs/`

Adjust `QUOTA` in `simplex/compose.yaml` if 10gb isn't right - it's baked in
at first start.


```sh
# Kiwix refuses to start with an empty library - grab at least one ZIM first:
wget -P kiwix/zim/ https://download.kiwix.org/zim/wikipedia/wikipedia_en_simple_all_maxi.zim   # ~300 MB example
# browse https://library.kiwix.org for more (full English Wikipedia ~100 GB)

./homeserver.sh config      # validates every compose file
./homeserver.sh up          # first run pulls everything and builds Odysseus - takes a while
./homeserver.sh ps
```

### 4. First-run setup - from the LAN

1. **Nextcloud** `http://192.168.1.100:8081` - create the admin account
   (database fields are pre-filled from env).
2. **Uptime Kuma** `http://192.168.1.100:3001` - create the admin account.
3. **Beszel** `http://192.168.1.100:8090` - create admin -> *Add system*
   (name `YOUR-HOSTNAME`, host `192.168.1.100`, port `45876`) -> copy the public
   key into `beszel/.env` -> `./homeserver.sh up beszel`.
4. **Syncthing** `http://192.168.1.100:8384` - Settings -> GUI -> set user +
   password (it starts without one!).
5. **Odysseus** `http://192.168.1.100:7000` - admin password:
   `docker compose --project-directory odysseus logs | grep -i password`
6. **WGDashboard** `http://192.168.1.100:10086` - log in with the account
   from `wireguard/.env`; wg0 + wg1 should already be up (autostart). Add one
   peer per device - the peer's **address** picks its exit (table in the
   Inbound VPN section) - and scan the QR with the phone.
7. **Authelia** - `https://auth.YOURDOMAIN.TLD`, log in with your
   `users_database.yml` user. For TOTP
   2FA: register a device, the confirmation "email" lands in
   `docker compose --project-directory authelia exec authelia cat /config/notification.txt`,
   then flip `policy: one_factor` -> `two_factor` in
   `authelia/config/configuration.yml` and `./homeserver.sh restart authelia`.
8. **SimpleX** - run the post-init steps in the SimpleX section (fingerprints
   -> cert scrub -> retention -> restart), then add both addresses to the app.
9. **Portainer** `http://192.168.1.100:9000` - create the admin account
   **within 5 minutes** of the first start (it locks itself afterwards;
   `./homeserver.sh restart portainer` reopens the window), then select the
   local environment.
10. Add all URLs as monitors in Uptime Kuma.

### 5. Verify from outside (phone on mobile data / VPN)

- `https://YOURDOMAIN.TLD` -> Authelia login -> homepage dashboard
- `https://nextcloud.YOURDOMAIN.TLD` -> Nextcloud login
- `https://<your-public-ip>` -> certificate warning + blank page (scanners see nothing)

### 6. Verify fail2ban + install logrotate

`fail2ban` runs as a container (`network_mode: host`, `NET_ADMIN` + `NET_RAW`)
started by `./homeserver.sh up`. Because Docker-published ports bypass the
`INPUT` chain, the container jails ban into `DOCKER-USER` using iptables
actions, while `sshd` bans into `INPUT` (reading the host systemd journal
read-only). Logs come from `nginx/logs/`, `authelia/config/authelia.log`, and
the external `nextcloud_nextcloud` volume.

Install the host logrotate rule (rotates nginx + Authelia logs weekly with
`copytruncate`), disable any host `fail2ban` daemon so two instances don't
fight, and check the jails:

```sh
sudo systemctl disable --now fail2ban 2>/dev/null || true
sudo cp /opt/HomeserverStack/fail2ban/logrotate.d/HomeserverStack /etc/logrotate.d/
./homeserver.sh restart fail2ban   # picks up nextcloud.log created in step 4
sudo docker compose --project-directory fail2ban exec fail2ban fail2ban-client status
```

| Jail           | Watches                           | Trigger       | Ban                                    |
| -------------- | --------------------------------- | ------------- | -------------------------------------- |
| sshd           | host journald (`ssh`/`sshd`)      | 5 in 10 min   | 10 min on your real SSH port (`INPUT`) |
| authelia       | failed gate logins                | 10 in 15 min  | 1 h, all ports (`DOCKER-USER`)         |
| nextcloud      | failed Nextcloud logins           | 10 in 15 min  | 1 h, all ports (`DOCKER-USER`)         |
| nginx-scanners | any hit on bare IP / unknown host | first hit     | 1 day, all ports (`DOCKER-USER`)       |
| nginx-abuse    | 401/403/404 floods on real vhosts | 15 in 10 min  | 1 h, all ports (`DOCKER-USER`)         |

Notes:

- Nextcloud creates `data/nextcloud.log` only during first-run setup (step 4);
  restarting `fail2ban` afterwards ensures the `nextcloud` jail starts cleanly.
- Test that bans land in the right chain:
  `sudo docker compose --project-directory fail2ban exec fail2ban fail2ban-client set nginx-scanners banip 198.51.100.1`,
  check `sudo iptables -nL DOCKER-USER`, then
  `sudo docker compose --project-directory fail2ban exec fail2ban fail2ban-client unban 198.51.100.1`.
- LAN (`192.168.1.0/24`) and the proxy subnet are `ignoreip`'d; your VPN exit
  IP is not and can't be. If you ever ban yourself:
  `sudo docker compose --project-directory fail2ban exec fail2ban fail2ban-client unban <ip>` (from LAN/SSH).
- `fail2ban/jail.d/HomeserverStack.local` pins your real SSH port and is
  gitignored because of it (`.env`-like - restore it from backup after a fresh
  clone).
- Authelia's built-in regulation (3 fails -> 5 min) still fires first; the
  fail2ban jail adds the real network-level ban on top.

## 

### 7. DNS + router

- DNS: `A` record for `YOURDOMAIN.TLD` **and** the subdomains from the table
  (or one wildcard `*.YOURDOMAIN.TLD`) -> your public IP
  (`curl ifconfig.me` on the server).
  If your public IP is dynamic, use a DynDNS updater (e.g. `ddclient` on the
  server or the router's built-in one).
- Router: forward **80** and **443** -> `192.168.1.100`.
  **51820/udp** -> `192.168.1.100` for the inbound WireGuard VPN (safe to
  expose: WireGuard never answers unauthenticated packets, scanners see
  nothing there).
  **5223/tcp** and **5443/tcp** -> `192.168.1.100` for the SimpleX relays
  (safe to expose: password-gated, and after the cert scrub in the SimpleX
  section scanners see only an anonymous `CN=none` certificate).
  Optionally **22000 tcp+udp** for faster Syncthing with remote devices
  (it works without, via relays).

## Homepage (dashboard)

The start page at `https://example.com` is
[gethomepage](https://gethomepage.dev). The whole dashboard is tracked YAML in
`homepage/config/` - tiles in `services.yaml`, title/theme/groups in
`settings.yaml`, the SearXNG search box + clock in `widgets.yaml`. Edit and
refresh the page; no restart needed.

- **Adding a tile**: new entry in `services.yaml`, logo into `homepage/icons/`
  (`curl -fsSLO https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/<name>.png`),
  referenced as `icon: /icons/<name>.png`.
- **Zero external requests**: the logos are tracked files served by homepage
  itself - the browser never touches a CDN, like the old static page.
- `HOMEPAGE_ALLOWED_HOSTS` in `homepage/compose.yaml` is a Host-header
  allowlist (`${DOMAIN},${LAN_IP}:8086`); anything else gets a 400. It follows
  the root `.env`, as do the tile links via `HOMEPAGE_VAR_DOMAIN`.
- The tiles are plain links by design. Status dots (`siteMonitor:` per tile,
  probing the internal upstreams) and live per-app widgets (API keys) are
  easy add-ons - see the gethomepage docs.
- `bookmarks.yaml`/`docker.yaml`/`kubernetes.yaml` are comments-only stubs on
  purpose: homepage copies a demo skeleton over any *missing* config file.

## Blocky (LAN-only DNS)

Deliberately outside nginx: no subdomain, no cert entry, and **never forward
53 or 4000 on the router** - an internet-reachable resolver gets abused for
DNS amplification within hours. To make the LAN use it:

1. Confirm port 53 is free on the server: `ss -ulpn | grep :53` should show
   nothing (Debian normally leaves it free; if `systemd-resolved` holds it:
   `sudo systemctl disable --now systemd-resolved`, then put a real
   nameserver in `/etc/resolv.conf`).
2. Router -> DHCP settings -> set the DNS server handed to clients to
   `192.168.1.100`. Don't list a public resolver as secondary - clients use
   both, so half the queries would bypass blocking. Reconnect devices to pick
   up the new lease.
3. Test from a LAN machine: `nslookup doubleclick.net 192.168.1.100` -> blocked
   (0.0.0.0/NXDOMAIN); any normal domain resolves.
4. Optional split-DNS: uncomment the second mapping line in
   `blocky/config/10-local.yml` and point your domain at `LAN_IP` - LAN clients
   then reach the subdomains directly (needed if the router can't do NAT
   loopback).
5. Uptime Kuma: add a monitor of type **DNS**, server `192.168.1.100`.

Trade-off to know: every device now depends on the server for DNS - if the
container is down, the LAN "loses internet" until
`./homeserver.sh restart blocky` (Beszel tracks only its CPU/RAM; the Kuma
DNS monitor is what alerts you). Blocklist is StevenBlack's hosts; add more
URLs under `denylists` in `blocky/config/00-base.yml`.

## Mullvad VPN (gluetun)

What leaves through the tunnel:

- **SearXNG + Redlib** - completely. They share gluetun's network namespace,
  so the kill switch applies: tunnel down -> they have no internet at all
  (pages just error until gluetun reconnects; nothing leaks). Their LAN
  ports (8082/8083) and nginx routing now go through the `vpn` stack.
- **Odysseus** - completely. All three of its containers (app, chromadb,
  ntfy) share gluetun's namespace, so the kill switch covers LLM/API calls,
  DNS, and anything run in the workspace; its bundled searxng is removed and
  research talks to the main SearXNG at `localhost:8082`. Note:
  cookbook SSH to remote servers also exits via Mullvad now - they'll see a
  Mullvad IP, and tunnel-down means those tasks fail instead of leaking.
  This required patching upstream's `docker-compose.yml`; the diff is saved
  as `odysseus-mullvad.patch`. After pulling upstream updates, re-apply with:
  `git -C odysseus checkout docker-compose.yml && git -C odysseus pull && git -C odysseus apply ../odysseus-mullvad.patch`
- Everything else (Nextcloud, Invidious, Lavalink, …) goes out directly -
  deliberate: YouTube/Reddit-facing playback breaks on VPN IPs, and inbound
  hosting must stay on the home IP anyway (Mullvad has no port forwarding).

Setup: put the `[Interface] PrivateKey` and `Address` lines from your Mullvad
WireGuard config into `vpn/.env` (endpoint/server public key are not needed -
gluetun carries Mullvad's server list; filter with `SERVER_COUNTRIES=` or
`SERVER_CITIES=`).

**Using Mullvad from other devices** (LAN only - never forward 8888/8388):

- HTTP proxy: set `192.168.1.100:8888` as the device/browser proxy.
- Shadowsocks (better for phones, does UDP): server `192.168.1.100`, port
  `8388`, cipher `chacha20-ietf-poly1305`, password from `vpn/.env`.

Ops notes:

- `homeserver.sh` starts `vpn` first; SearXNG/Redlib/Odysseus fail to start
  if the gluetun container doesn't exist yet.
- After gluetun is recreated (e.g. image update), restart the attached
  containers: `./homeserver.sh restart searxng redlib odysseus`.
- Verify the exit IP: `docker exec gluetun wget -qO- https://am.i.mullvad.net/connected`
  - and from a LAN device:
    `curl -x http://192.168.1.100:8888 https://am.i.mullvad.net/connected`.

## Inbound VPN (WireGuard + WGDashboard)

The `wireguard` stack is the opposite direction of gluetun: devices dial INTO
home through `YOURDOMAIN.TLD:51820/udp`. Where a device's traffic exits is
decided by the **address** you give its peer in the dashboard:

| Peer address   | Exit                            | Client DNS to set                      | MTU     |
| -------------- | ------------------------------- | -------------------------------------- | ------- |
| 10.8.0.2–126   | home connection (LAN + home IP) | `192.168.1.100` (Blocky - the default) | default |
| 10.8.0.129–158 | Mullvad **group 1** (wg1)       | `10.64.0.1`                            | `1280`  |
| 10.8.0.161–190 | Mullvad **group 2** (wg2)       | `10.64.0.1`                            | `1280`  |
| 10.8.0.193–222 | Mullvad **group 3** (wg3)       | `10.64.0.1`                            | `1280`  |
| 10.8.0.225–254 | Mullvad **group 4** (wg4)       | `10.64.0.1`                            | `1280`  |

A **device group** shares one Mullvad uplink: to the outside the whole group
poses as a single Mullvad device, so 20 phones cost one of the account's five
device slots (gluetun holds one -> up to 4 groups, all on the one account).
Groups fail **closed**: uplink missing or down -> its peers get no internet at
all (LAN still works) and never leak through the home IP. Rules for all four
groups are pre-wired in `wireguard/wg-rules.sh`; Mullvad-group peers can reach
the LAN by default (delete the three `pref 98/99` lines there for
Mullvad-only purism).

Managing devices - in the browser at `https://wg.YOURDOMAIN.TLD` (Authelia +
the dashboard's own login from `wireguard/.env`) or LAN `:10086`:

- **Add a device**: wg0 -> new peer -> set address/DNS/MTU by the table -> scan
  the QR (or download the `.conf`). One peer per device: two devices sharing
  a peer kick each other's session.
- **Add a group**: `wireguard/wg-uplink.conf.example` walks the 5 steps
  (Mullvad device -> cp template -> paste keys + Table -> `set-country.sh` ->
  start in dashboard).
- **Switch a group's country**: `./wireguard/set-country.sh 2 de` picks a
  random relay there (`./set-country.sh list` shows codes; needs `jq`). Peers
  and their QR codes survive - only the exit moves.

Notes:

- No fail2ban jail for wg0 on purpose: WireGuard never answers strangers, so
  the forwarded 51820/udp is invisible to scanners and there is nothing to ban.
- Testing from inside the LAN needs NAT loopback on the router - or uncomment
  the split-DNS line in `blocky/config/10-local.yml` (Blocky section, step 4).
- Verify the exits: a home peer on `https://am.i.mullvad.net/connected` says
  "not connected" + your home IP; a group peer says "connected". Fail-closed
  test: `docker compose --project-directory wireguard exec wireguard
  wg-quick down wg1` -> group-1 peers lose internet (home peers + other groups
  unaffected); `… wg-quick up wg1` restores.
- The dashboard rewrites `config/wg0.conf` when you add peers - that's why
  the NAT/routing logic lives in the mounted `wg-rules.sh`, not in the conf.
  Peer keys live in `wireguard/config/` + `wireguard/data/`: back up both.
- After editing any `config/wg*.conf` by hand:
  `./homeserver.sh restart wireguard` (or bounce one interface as above).

## SimpleX messaging (SMP + XFTP)

Two self-hosted relays for the SimpleX Chat apps: `smp-server` (message
queues, port 5223) and `xftp-server` (file chunks, container 443 published
as **5443**). Both speak their own TLS, and clients trust the **CA
fingerprint in the server address**, not the hostname - so they sit outside
nginx and the wildcard cert and publish their ports directly (step 3), like
WireGuard. Messages and files are E2E-encrypted blobs the server can't read;
creating queues / uploading files requires the password part of the address
(`simplex/.env`), while contacts receiving from you need no password. No
fail2ban jail on purpose, same reasoning as WireGuard: nothing
unauthenticated gets past the TLS handshake, and logs go to container
stdout, not files.

First `./homeserver.sh up simplex` generates identity keys + config into
`simplex/smp/` and `simplex/xftp/`. Then, on the server:

```sh
cd /opt/HomeserverStack

# 1. fingerprints (part of the client addresses below):
cat simplex/smp/config/fingerprint
cat simplex/xftp/config/fingerprint

# 2. the auto-generated certs broadcast smp./xftp.YOURDOMAIN.TLD in their CN
#    to anyone scanning the ports - re-issue with the snakeoil-style neutral
#    name (identity/fingerprint unchanged; clients never check the name):
docker compose --project-directory simplex exec smp-server  smp-server  cert --cn none
docker compose --project-directory simplex exec xftp-server xftp-server cert --cn none

# 3. keep files 7 days instead of 48 h:
sudo sed -i 's/^expire_files_hours = .*/expire_files_hours = 168/' simplex/xftp/config/file-server.ini

# 4. apply 2-3:
./homeserver.sh restart simplex

# 5. verify - subject must say CN=none on both ports:
echo | openssl s_client -connect 192.168.1.100:5223 2>/dev/null | openssl x509 -noout -subject
echo | openssl s_client -connect 192.168.1.100:5443 2>/dev/null | openssl x509 -noout -subject
```

Do the scrub before forwarding 5223/5443 on the router, and repeat check 5
from outside afterwards. Then move both `ca.key` files
(`simplex/smp/config/ca.key`, `simplex/xftp/config/ca.key`) into your
password manager / encrypted backup - whoever holds them can re-issue the
online cert with the same identity, so upstream advises not leaving them on
the server (you'll restore one only to run `cert` again). Everything else
under `simplex/smp` + `simplex/xftp` is the server identity and
message/file store: losing it means a new fingerprint and every contact
re-adding your server - back it up.

In the app (Settings -> Network & servers -> SMP servers / XFTP servers), add:

```
smp://<smp-fingerprint>:<SMP_PASSWORD>@smp.YOURDOMAIN.TLD
xftp://<xftp-fingerprint>:<XFTP_PASSWORD>@xftp.YOURDOMAIN.TLD:5443
```

SMP omits its port (5223 is the protocol default); XFTP **needs the explicit
`:5443`** - the server prints its address without it because inside the
container it sits on 443. Use each screen's *Test server* before enabling,
then send a message and a file end-to-end.

## Certificates

Bring your own wildcard cert (`*.YOURDOMAIN.TLD`) and drop `fullchain.pem` +
`privkey.pem` into `nginx/certs/` - see `nginx/certs/README.md`. nginx
reloads every 6 h, so replacing the files in place (e.g. on renewal from
whoever issued it) is picked up without a restart. Nothing else to maintain
on this end; there's no ACME client in this stack.
You can send certs from your main machine to remote one with
```sh
rsync -avz LOCAL_PATH_TO_CERT SSH_ALIAS:LOCATION_ON_REMOTE_HOST
```

## Bot resistance - what's in place

- **Catch-all drop**: requests to the bare IP / wrong hostname get `444`/abort
  on both proxies. IP-range scanners learn nothing.
- **SimpleX ports (5223/5443)**: their certs are re-issued with `CN=none`
  post-init (SimpleX section) - a scanner can tell *a* SimpleX relay lives
  there (generic `SMP server CA` issuer), but not the domain; clients pin
  fingerprints, so the neutral name changes nothing for them.
- **Authelia gate** in front of everything that lacks its own login, with
  brute-force regulation (3 tries -> 5 min ban).
- **noindex**: `X-Robots-Tag` header on every vhost (and the start page
  itself sits behind the Authelia gate anyway).
- **fail2ban** (container, see step 6): network bans in `DOCKER-USER` and
  `INPUT` - instant day-ban for bare-IP scanners, plus brute-force jails for
  SSH, Authelia and Nextcloud and a 4xx-flood jail on the proxy.
- **Future option**: CrowdSec for reactive banning (its nginx bouncer needs
  lua modules - left out to keep the stock image).

## Caveats

- **Invidious**: YouTube aggressively blocks datacenter/popular IPs; from a
  residential IP behind the auth gate you should be fine. If playback breaks,
  check `docker compose --project-directory invidious logs invidious-companion`.
- **Odysseus** bundles ChromaDB/ntfy (host ports unchanged:
  127.0.0.1:8100/8091, published from the vpn stack). Its bundled SearXNG is
  removed by the patch - research uses the main SearXNG instead. Shared fate:
  if a SearXNG version bump ever breaks it, odysseus research breaks with it
  until you roll the pin back.
- **LAN ports bypass the gate** by design; nothing on the router should forward
  to them except 80/443, 51820/udp for the inbound VPN, 5223 + 5443 for
  SimpleX (and optionally 22000).
- **Lavalink**: audio node for Discord bots, no web UI. Point the bot at host
  `lavalink.YOURDOMAIN.TLD`, port `443`, secure/SSL **on** (or LAN
  `192.168.1.100:2333`, insecure) with the password from `lavalink/.env`.
  YouTube playback comes from the youtube-source plugin pinned in
  `lavalink/application.yml` - if startup logs a dependency error, bump it to
  the latest release. JVM heap is capped at 1 G in `lavalink/compose.yaml`.
- **Big files (Nextcloud up to 100G, Plik up to 10G)**: handled in
  `nginx/templates/10-services.conf.template` - `client_max_body_size`, request/response
  buffering off (bodies stream instead of spooling to the container's disk),
  2 h timeout for Nextcloud's chunk-assembly `MOVE` (it answers only when the
  100G file is assembled) + `PHP_UPLOAD_LIMIT: 100G` in `nextcloud/compose.yaml`.
  Assembly briefly needs chunks **and** the result on disk - keep ~2× the file
  size free in the Nextcloud volume. Plik's own cap is `MaxFileSizeStr` in
  `plik/plikd.cfg`.
- **Updates**: every image is pinned to an exact version - nothing changes
  behind your back. To update a stack: bump the tag in its `compose.yaml`
  (check the project's releases page), then
  `./homeserver.sh pull <stack> && ./homeserver.sh up <stack>`. Mind the
  stateful ones: Nextcloud upgrades **one major at a time**; MariaDB likewise,
  and forwards only; Postgres does not upgrade in place at all (a major jump is
  a dump/restore - see [docs/data.md](docs/data.md)); Syncthing is held on 1.x
  on purpose (see its compose.yaml).
- **Backups**: the databases come out as dumps, not by copying a volume:

  ```sh
  dc() { docker compose --project-directory data exec -T "$@"; }
  dc mariadb mariadb-dump -uroot -p"$MARIADB_ROOT_PASSWORD" \
    --all-databases --single-transaction --events --routines \
    | gzip > homeserver-mariadb-$(date +%F).sql.gz   # nextcloud, authelia, kuma
  dc postgres pg_dumpall -U postgres \
    | gzip > homeserver-pg-$(date +%F).sql.gz        # invidious, plik
  ```

  Alongside them, named volumes under `/var/lib/docker/volumes/` -
  `nextcloud_nextcloud` (pair it with the MariaDB dump: `config.php` and the
  schema must match), `plik_plik-files`, `portainer_portainer-data` - plus bind
  dirs `syncthing/data`, `authelia/config`, `beszel/beszel_data`, and
  `simplex/smp` + `simplex/xftp` (SimpleX identity keys + stores). The root
  `.env` is now mandatory backup material too: it holds the database passwords.
