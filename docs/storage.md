# Persistent storage (and how to reset it)

Every stack's state, where it lives, whether losing it hurts, and the exact
command to wipe it. Two kinds of storage are in play:

- **Named volumes** - live under `/var/lib/docker/volumes/`, named
  `<project>_<volume>`. The project name is the stack **directory** name
  (`homeserver.sh` runs `docker compose --project-directory <stack>`), so
  `nextcloud/compose.yaml`'s `db:` volume is `nextcloud_db`.
  Removed only by `down -v` or `docker volume rm` - a plain `down` keeps them.
- **Bind dirs** - plain directories inside this repo. `down` never touches
  them; you delete them with `rm`. Most are gitignored (see `.gitignore`).

`down -v` removes **all** named volumes of that stack, so for multi-volume
stacks (nextcloud, invidious, odysseus) use `docker volume rm` when you want
to drop just one.

## Named volumes

| Volume | Stack / service | Mount | Contents | Losing it |
|---|---|---|---|---|
| `nextcloud_nextcloud` | nextcloud, cron | `/var/www/html` | App + `config.php` (instanceid, secret, passwordsalt) + **all user files** | Total data loss |
| `nextcloud_db` | nextcloud db | `/var/lib/mysql` | MariaDB: accounts, shares, calendars, contacts, file index | Total data loss |
| `invidious_postgresdata` | invidious-db | `/var/lib/postgresql/data` | Accounts, subscriptions, playlists, video metadata cache | Accounts + subs gone; schema re-created by `docker/init-invidious-db.sh` |
| `invidious_companioncache` | invidious-companion | `/var/tmp/youtubei.js` | youtubei.js session cache | Harmless, rebuilt |
| `plik_plik-files` | plik | `/home/plik/server/files` | Uploaded file blobs | Uploads gone |
| `uptime-kuma_kuma-data` | uptime-kuma | `/app/data` | SQLite: login, monitors, notification channels, full history | Re-create every monitor |
| `portainer_portainer-data` | portainer | `/data` | Admin user, endpoints, stacks, settings | Re-run first-run admin setup |
| `vpn_gluetun-data` | gluetun | `/gluetun` | Mullvad server list cache, port-forward state | Harmless, re-fetched on start |
| `odysseus_chromadb-data` | chromadb | `/chroma/chroma` | Vector store (research/memory embeddings) | Embeddings gone, re-indexable |
| `odysseus_ntfy-cache` | ntfy | `/var/cache/ntfy` | Cached notifications | Harmless |

Only if you run odysseus from a standalone GPU compose file
(`docker-compose.gpu-*.yml`) you also get `odysseus_searxng-data`
(`/etc/searxng`). The default `docker-compose.yml` has no bundled SearXNG.

**Not persisted, on purpose:** nextcloud's `redis` (cache only) and plik's
metadata DB. Plik defaults to SQLite at `/home/plik/server/plik.db`, which is
**inside the container layer** - the volume holds only the blobs. Recreating
the plik container therefore drops upload metadata (links, TTLs) while the
files stay behind as orphans; wipe `plik_plik-files` too when that happens.

## Bind dirs (runtime state)

| Path | Stack | Contents | Losing it |
|---|---|---|---|
| `authelia/config/db.sqlite3` | authelia | **TOTP enrolments**, sessions, identity-verification tokens, user prefs | Every user re-enrols their authenticator |
| `authelia/config/users_database.yml` | authelia | Users + argon2 password hashes | Users gone (re-create from `.example`) |
| `authelia/config/notification.txt` | authelia | File-notifier drop: reset/enrol links | Harmless |
| `authelia/config/authelia.log` | authelia | Auth log, tailed by host fail2ban | Harmless |
| `beszel/beszel_data` | beszel hub | PocketBase DB: hub login, systems, full metrics history | Re-create login **and re-pair the agent** (new key -> `beszel/.env`) |
| `beszel/beszel_agent_data` | beszel-agent | Agent state/fingerprint | Re-pair with the hub |
| `wireguard/config` | wireguard | `wg0.conf` / `wg1.conf` - **server private keys + all peers** | New server keys; every client reconfigured from scratch |
| `wireguard/data` | wireguard | WGDashboard DB: dashboard users, peer names, jobs, traffic stats | Peers still work (they're in the confs); names/stats lost |
| `syncthing/data` | syncthing | `/var/syncthing`: **device ID + keys**, config, and the synced folders | New device ID - every peer must re-accept this device |
| `simplex/smp/config` + `smp/data` | smp-server | **Server identity keys** (the address others added) + message queues | Address changes; every contact must re-add the server |
| `simplex/xftp/config` + `xftp/data` + `xftp/files` | xftp-server | Identity keys + file store (20 GB quota) | Same: address changes, in-flight files gone |
| `nginx/certs/*.pem` | nginx | Wildcard `fullchain.pem` + `privkey.pem`, and the snakeoil pair | Real cert: restore from your ACME/issuer. Snakeoil: regenerate (`nginx/certs/README.md`) |
| `nginx/logs` | nginx | access/error/scanners logs, tailed by host fail2ban | Harmless (see the truncate note below) |
| `homepage/config/logs` | homepage | Runtime logs | Harmless |
| `searxng/config` | searxng | `settings.yml` is **repo config** - keep it; the container may add `uwsgi.ini` | Deleting `settings.yml` breaks the stack |
| `lavalink/plugins` | lavalink | Downloaded plugin jars (youtube-source). **Must stay `322:322`** - the image runs as the non-root `lavalink` user and writes here on start | Harmless, re-downloaded - but re-`chown 322:322` after |
| `kiwix/zim` | kiwix | Downloaded `.zim` libraries (tens of GB) | Re-download from the Kiwix library |
| `odysseus/data` | odysseus | `app.db` (SQLite), `ssh/` key, `huggingface/` model cache, `local/` pip installs | App state gone; model cache is a large re-download |
| `odysseus/logs` | odysseus | App logs | Harmless |

Read-only config mounts (`blocky/config`, `plik/plikd.cfg`,
`lavalink/application.yml`, `nginx/templates`, `nginx/snippets`,
`homepage/config/*.yaml`, `homepage/icons`, `invidious/config/sql`,
`invidious/docker`, `wireguard/wg-rules.sh`) are repo files, not state - never
delete them to "reset" anything. Two of them are gitignored rather than
tracked and belong in your backup: `blocky/config/10-local.yml` and
`authelia/config/users_database.yml`. nginx's `/etc/nginx/conf.d` is a tmpfs
holding the rendered templates - disposable by design, re-created at start. Blocky itself keeps nothing on disk: its
cache is in memory and the query log is off, so restarting it *is* the reset.

## Outside Docker

| What | Where | Reset |
|---|---|---|
| fail2ban ban history | `/var/lib/fail2ban/fail2ban.sqlite3` | `sudo systemctl stop fail2ban && sudo rm /var/lib/fail2ban/fail2ban.sqlite3 && sudo systemctl start fail2ban` |
| Active bans (nftables/iptables `DOCKER-USER`) | kernel | `sudo fail2ban-client unban --all` |
| fail2ban config copies | `/etc/fail2ban/filter.d/*`, `/etc/fail2ban/jail.d/homeserver.local`, `/etc/logrotate.d/homeserver` | Re-copy from `fail2ban/` (README step 8) |
| Container stdout logs | `/var/lib/docker/containers/<id>/*-json.log` (invidious caps its own at 4x1 GB) | Removed when the container is recreated; `docker compose ... down && up -d` |
| `proxy` network | Docker | `docker network rm proxy`; `homeserver.sh up` re-creates it (172.30.0.0/16) |

## Reset commands

Run from the repo root. `./homeserver.sh down <stack>` first is implied by the
`down -v` forms below (they *are* the down). Anything with a `rm -rf` should be
preceded by `./homeserver.sh down <stack>`.

### Volume-only stacks

```sh
# uptime-kuma: wipes monitors + history
docker compose --project-directory uptime-kuma down -v

# portainer: wipes admin user + endpoints
docker compose --project-directory portainer down -v

# gluetun: wipes server-list cache (safe). Credentials live in vpn/.env
docker compose --project-directory vpn down -v

# plik: wipes uploaded files
docker compose --project-directory plik down -v

# nextcloud: wipes files AND database - do both together or neither
docker compose --project-directory nextcloud down -v

# invidious: wipes postgres + companion cache
docker compose --project-directory invidious down -v
# ...or just the throwaway cache, keeping accounts:
docker compose --project-directory invidious down
docker volume rm invidious_companioncache

# odysseus: chromadb + ntfy volumes AND its bind data
docker compose --project-directory odysseus down -v
rm -rf odysseus/data odysseus/logs
# keep the model cache (re-download is several GB):
#   rm -rf odysseus/data/app.db odysseus/data/uploads
```

### Bind-dir stacks

```sh
# authelia - reset TOTP enrolments/sessions, keep users and config
./homeserver.sh down authelia
rm -f authelia/config/db.sqlite3 authelia/config/notification.txt authelia/config/authelia.log
./homeserver.sh up authelia
# full reset (also drops users):
#   rm -f authelia/config/users_database.yml
#   cp authelia/config/users_database.yml.example authelia/config/users_database.yml

# lavalink - wipes downloaded plugin jars (safe, re-downloaded on start).
# The dir must be owned by 322:322 or the download fails with "Permission denied".
./homeserver.sh down lavalink
sudo rm -rf lavalink/plugins
sudo install -d -o 322 -g 322 lavalink/plugins
./homeserver.sh up lavalink

# beszel - hub + agent. After this, re-pair: new key from the hub UI -> beszel/.env
./homeserver.sh down beszel
rm -rf beszel/beszel_data beszel/beszel_agent_data
./homeserver.sh up beszel

# syncthing - NEW DEVICE ID, every peer must re-accept
./homeserver.sh down syncthing
rm -rf syncthing/data
./homeserver.sh up syncthing
# config only, keeping synced files:
#   rm -rf syncthing/data/config

# wireguard - dashboard DB only (peers survive, they live in the confs)
./homeserver.sh down wireguard
rm -rf wireguard/data
./homeserver.sh up wireguard
# full reset - NEW SERVER KEYS, every client reconfigured:
#   rm -rf wireguard/config wireguard/data
#   then re-create wg0.conf/wg1.conf from wireguard/wg0.conf.example

# simplex - NEW SERVER ADDRESS, every contact must re-add the relay
./homeserver.sh down simplex
rm -rf simplex/smp simplex/xftp
./homeserver.sh up simplex
# drop stored messages/files but keep the address (identity is in */config):
#   rm -rf simplex/smp/data simplex/xftp/data simplex/xftp/files

# kiwix - deletes the downloaded libraries (large re-download)
./homeserver.sh down kiwix
rm -f kiwix/zim/*.zim
```

### Logs

nginx logs are tailed by host fail2ban and rotated with `copytruncate`, so
**truncate, never delete** - `rm` leaves nginx writing to an unlinked inode
until it's restarted:

```sh
sudo truncate -s 0 nginx/logs/*.log
: > homepage/config/logs/*.log 2>/dev/null || rm -rf homepage/config/logs
: > authelia/config/authelia.log
```

### Everything

Full factory reset of the whole server. This destroys all user data - files,
accounts, VPN keys, SimpleX identities:

```sh
./homeserver.sh down                              # stop every stack
docker volume rm $(docker volume ls -q | grep -E \
  '^(nextcloud|invidious|plik|uptime-kuma|portainer|vpn|lavalink|odysseus)_')
rm -rf authelia/config/db.sqlite3 authelia/config/notification.txt \
       beszel/beszel_data beszel/beszel_agent_data \
       syncthing/data wireguard/config wireguard/data \
       simplex/smp simplex/xftp odysseus/data odysseus/logs \
       nginx/logs homepage/config/logs kiwix/zim/*.zim
docker network rm proxy
sudo systemctl stop fail2ban && sudo rm -f /var/lib/fail2ban/fail2ban.sqlite3
sudo systemctl start fail2ban
```

Then follow the README from step 1 (secrets in the `.env` files and
`nginx/certs/*.pem` are untouched by the above - delete those too for a
genuinely clean slate).

Reclaiming space from stopped containers, unused images and build cache is a
separate thing and touches no volume unless you add `--volumes`:

```sh
docker system prune -a          # images + build cache, keeps volumes
docker volume ls -qf dangling=true   # inspect before removing anything
```

## Backups

The short list worth backing up, in priority order:

1. `nextcloud_nextcloud` + `nextcloud_db` (together - `config.php` and the DB
   must match)
2. `wireguard/config`, `simplex/smp/config`, `simplex/xftp/config` -
   irreplaceable identity keys
3. `syncthing/data/config`, `authelia/config`, `beszel/beszel_data`
4. `invidious_postgresdata`, `uptime-kuma_kuma-data`, `portainer_portainer-data`
5. `nginx/certs/*.pem` and every `.env` file (not in git by design)

Everything else in this document is a cache and can be thrown away.
