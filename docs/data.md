# data (shared mariadb + postgres + valkey)

One stack holding every database on the server that can be shared:

| Container | Image | Serves |
|---|---|---|
| `mariadb` | `mariadb:11.8.8` | nextcloud, authelia, uptime-kuma |
| `postgres` | `postgres:18.4-trixie` | invidious, plik |
| `valkey` | `valkey/valkey:9.1.1-alpine` | nextcloud (cache + file locking), authelia (sessions) |

None of them publishes a host port. Nothing outside Docker can reach them.

## Why two engines and not one

Neither engine can be dropped, so the question was only which apps go where:

- **MariaDB is required by Nextcloud.** Not by the driver - Nextcloud speaks
  both - but by row overhead. PostgreSQL spends 23 bytes of tuple header plus
  alignment on every row, and because its indexes are separate structures
  rather than clustered, the primary key is stored twice. `oc_filecache` is
  millions of narrow rows; on a large instance the difference is real disk and
  real cache pressure. InnoDB's clustered primary key and ~13-byte per-row
  overhead is the better fit for that shape.
- **PostgreSQL is required by Invidious.** No MySQL/MariaDB driver exists and
  none is planned.

So both run. Everything with a choice went to MariaDB, which is why Uptime
Kuma - excluded when Postgres was the only option, since Kuma 2.x speaks
SQLite or MariaDB and nothing else - is now a shared-database tenant like the
rest.

**Plik is the one deliberate exception.** It could use MariaDB, but its config
loader cannot read keys nested under `[MetadataBackendConfig]` from the
environment, and Go's MySQL driver has no `PGPASSWORD` equivalent - so a
MariaDB DSN would put a live password in the tracked `plikd.cfg`. On Postgres
the same DSN is password-less and pgx picks `PGPASSWORD` up from the
environment. Since Postgres runs for Invidious regardless, this costs nothing
and keeps the secret out of git ([plik.md](plik.md)).

## What still has a database of its own, and why

| Service | Storage | Why it stays |
|---|---|---|
| beszel | PocketBase (SQLite) in `beszel/beszel_data` | PocketBase is SQLite-only by design; upstream has ruled out other engines |
| portainer | BoltDB in `portainer_portainer-data` | Embedded key-value store, no external option |
| searxng | none | Its bot limiter is off (Authelia gates it), which is the only thing that would want valkey. Wiring it would mean dragging the `data` network into gluetun's namespace - see [searxng.md](searxng.md) |
| blocky, lavalink, syncthing, kiwix, redlib, simplex, wireguard | files / memory | No SQL database at all |

Beszel is now the only service on the box running a database nothing else can
share.

## Databases and users

Created once, by `data/init/<engine>/00-databases.sh`, on that server's
**first start against an empty volume**. Each database gets its own user with
rights on nothing else, so apps share a server without being able to read each
other's data.

| Engine | Database | User | Consumer |
|---|---|---|---|
| mariadb | `nextcloud` | `nextcloud` | nextcloud + cron |
| mariadb | `authelia` | `authelia` | authelia |
| mariadb | `kuma` | `kuma` | uptime-kuma |
| postgres | `invidious` | `kemal` | invidious (the odd name is upstream's; all of its docs assume it) |
| postgres | `plik` | `plik` | plik |

MariaDB users are created as `'<name>'@'%'`: every client connects over the
`data` network, never locally. Each database is created `CHARACTER SET utf8mb4
COLLATE utf8mb4_general_ci` explicitly - Nextcloud needs 4-byte characters, and
MariaDB's own default utf8mb4 collation (`uca1400_ai_ci`) is newer than what
Nextcloud expects.

On the Postgres side, since version 15 the `public` schema belongs to
`pg_database_owner`, so the database owner can create tables in it with no
extra `GRANT` - which is what lets Invidious build its own schema
(`check_tables: true`).

Valkey has no per-app isolation, only numbered indexes: **0** is Nextcloud
(the image offers no way to change it), **1** is Authelia
(`session.redis.database_index`).

## Server-wide MariaDB settings

The `command:` in `data/compose.yaml` is not decoration:

| Flag | Why |
|---|---|
| `--transaction-isolation=READ-COMMITTED` | Nextcloud's documented requirement; the default `REPEATABLE-READ` produces deadlocks under its file-locking pattern |
| `--log-bin=binlog --binlog-format=ROW` | also Nextcloud's requirement |
| `--expire-logs-days=7` | binlogs are otherwise kept **forever** and will eventually fill the disk |
| `--character-set-server=utf8mb4 --collation-server=utf8mb4_general_ci` | belt and braces alongside the per-database charset |

These are server-wide, so Authelia and Kuma inherit them. Neither cares.

## Credentials live in the root `.env`

Unusually for this repo, the passwords are **not** in a per-stack `.env`.
Both sides of every connection need the same value - the `data` stack to
create the user, the app stack to log in - and compose only ever loads the
root `.env` plus the stack's own
([architecture.md](architecture.md#where-the-host-specific-values-live)).
The root file is the only place both can see:

```
MARIADB_ROOT_PASSWORD=         # admin only
NEXTCLOUD_DB_PASSWORD=
AUTHELIA_DB_PASSWORD=
KUMA_DB_PASSWORD=
POSTGRES_SUPERUSER_PASSWORD=   # admin only
INVIDIOUS_DB_PASSWORD=
PLIK_DB_PASSWORD=
VALKEY_PASSWORD=
```

Every one of them is referenced with `${VAR:?...}` in `data/compose.yaml`, so
an unset value fails the `up` with a named error instead of silently creating
a passwordless user.

`data/.env.example` exists only to point here; the stack has no `.env`.

## Ordering

`homeserver.sh` runs `data` second in `STACKS`, right after `vpn`, so it is up
before authelia/nextcloud/invidious/plik/uptime-kuma. Compose `depends_on`
cannot cross projects, so that ordering plus `restart: unless-stopped` is the
whole mechanism: an app that starts too early crashes, gets restarted, and
finds the database on the next attempt. The healthchecks are what `docker ps`
shows you while that settles.

## The `data` network

`172.31.0.0/16`, external, created by `homeserver.sh up` with `--internal`:
the bridge has no route off the host, so the three database containers -
which sit on nothing else - cannot reach the internet even if something inside
them tried. Their clients are multi-homed (`data` + `proxy`, or `data` + the
stack's own bridge) and take their default route from the non-internal one -
Docker never offers a gateway on an internal network.

One consequence worth remembering: `nextcloud`'s **cron** container is on
`data` + `default` rather than `data` alone, because some background jobs need
outbound internet.

## Operating it

Everything goes through `docker compose exec` - there are no exposed ports.
Both of these read the password straight out of the root `.env`:

```sh
# mariadb shell
docker compose --project-directory data exec mariadb \
  mariadb -uroot -p"$(grep '^MARIADB_ROOT_PASSWORD=' .env | cut -d= -f2)"

# postgres shell
docker compose --project-directory data exec postgres psql -U postgres

# sizes
docker compose --project-directory data exec postgres psql -U postgres -c '\l+'

# valkey
docker compose --project-directory data exec valkey \
  valkey-cli -a "$(grep '^VALKEY_PASSWORD=' .env | cut -d= -f2)" info keyspace
```

### Changing a password after first run

The init scripts never run again, so editing the root `.env` alone gets you a
mismatch. Do both:

```sh
# mariadb
docker compose --project-directory data exec mariadb \
  mariadb -uroot -p"$OLD_ROOT_PW" \
  -e "ALTER USER 'nextcloud'@'%' IDENTIFIED BY 'the-new-value'"

# postgres
docker compose --project-directory data exec postgres \
  psql -U postgres -c "ALTER ROLE plik PASSWORD 'the-new-value'"
```

Then put the same value in `.env` and `./homeserver.sh up <stack>` the
consumer. `VALKEY_PASSWORD` is the exception - it is only read at startup, so
change it in `.env` and restart `data`, nextcloud and authelia together.

### Backups

Dump, don't copy the volumes: a file-level copy of a running server is not
consistent, and it can only be restored into the same major version.

```sh
dc() { docker compose --project-directory data exec -T "$@"; }

dc mariadb mariadb-dump -uroot -p"$MARIADB_ROOT_PASSWORD" \
  --all-databases --single-transaction --events --routines \
  | gzip > homeserver-mariadb-$(date +%F).sql.gz

dc postgres pg_dumpall -U postgres | gzip > homeserver-pg-$(date +%F).sql.gz
```

Restoring:

```sh
gunzip -c homeserver-mariadb-2026-08-04.sql.gz | \
  dc mariadb mariadb -uroot -p"$MARIADB_ROOT_PASSWORD"

gunzip -c homeserver-pg-2026-08-04.sql.gz | dc postgres psql -U postgres
```

Both dumps contain the users **and their passwords**, so a restore re-creates
everything the init scripts would have. Nextcloud's database is worthless
without the matching `nextcloud_nextcloud` volume (`config.php` holds the
instance id, secret and password salt) - back up the pair together or neither.

Valkey holds only cache and sessions. Losing it logs everyone out; nothing
else.

### Major version upgrades

Both pins are deliberate. Patch bumps (`11.8.x`, `18.x`) are a tag change and a
restart. Majors are not:

- **MariaDB** upgrades in place, but only **one major at a time** and only
  forwards; it runs `mariadb-upgrade` on start. Take a dump first anyway.
- **PostgreSQL** does not upgrade in place at all - the on-disk format changes.
  Dump, drop the volume, bump the tag, restore:

  ```sh
  ./homeserver.sh down                     # everything, so nothing writes
  ./homeserver.sh up data
  docker compose --project-directory data exec -T postgres pg_dumpall -U postgres > /tmp/pg.sql
  ./homeserver.sh down data
  docker volume rm data_pgdata
  # bump the image tag in data/compose.yaml, then:
  ./homeserver.sh up data                  # init script re-creates the roles
  docker compose --project-directory data exec -T postgres psql -U postgres < /tmp/pg.sql
  ./homeserver.sh up
  ```

The `pgdata` volume mounts `/var/lib/postgresql`, **not**
`/var/lib/postgresql/data`: Postgres 18 moved `PGDATA` to
`/var/lib/postgresql/18/docker` and dropped the volume one level up, precisely
so a future `pg_upgrade --link` can see both majors side by side. Mounting the
old path makes the container refuse to start.

## Reset

```sh
# everything shared, both engines
./homeserver.sh down nextcloud authelia uptime-kuma invidious plik
docker compose --project-directory data down -v   # this is data's `down` too
./homeserver.sh up data nextcloud authelia uptime-kuma invidious plik
```

Dropping one app's data means recreating its database, keeping the user:

```sh
./homeserver.sh down nextcloud
my() { docker compose --project-directory data exec -T mariadb \
       mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" -e "$1"; }
my "DROP DATABASE nextcloud"
my "CREATE DATABASE nextcloud CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci"
my "GRANT ALL PRIVILEGES ON \`nextcloud\`.* TO 'nextcloud'@'%'"
./homeserver.sh up nextcloud
```

On the Postgres side it is two calls, because `DROP DATABASE` cannot run
inside a transaction block:

```sh
pg() { docker compose --project-directory data exec -T postgres psql -U postgres "$@"; }
pg -c 'DROP DATABASE plik'
pg -c 'CREATE DATABASE plik OWNER plik'
```

For Nextcloud specifically that also means wiping `nextcloud_nextcloud`, or
the app will start against its old `config.php` and an empty schema.

## Failure modes

- **mariadb down** -> nextcloud errors, authelia won't start (so every gated
  vhost 500s), uptime-kuma won't start. The biggest blast radius on the box,
  which is the price of a shared database.
- **postgres down** -> invidious 502s, plik won't start. Nothing else notices.
- **valkey down** -> nextcloud gets slow and noisy in the log but works (it
  degrades to no distributed cache); authelia can't read sessions, so everyone
  is logged out until it's back.
- **`data` network missing** -> every consumer fails to start with "network
  data not found". `./homeserver.sh up` re-creates it.
- Everything file-backed (beszel, portainer, syncthing, kiwix, blocky,
  lavalink, simplex, wireguard, redlib, searxng) is unaffected by all of the
  above.
