# nextcloud

Two containers: the **app** (`nextcloud:34.0.1-apache`) and a **cron** runner
(same image, entrypoint `/cron.sh` — background jobs run reliably instead of
piggybacking on page loads), sharing the `nextcloud` volume.

The database and cache are **not** in this stack: both come from the shared
[data](data.md) stack over the internal `data` network — MariaDB 11.8 database
`nextcloud` (user `nextcloud`, password `NEXTCLOUD_DB_PASSWORD` in the root
`.env`) and valkey index 0 as the ACL user `nextcloud`
(`NEXTCLOUD_VALKEY_PASSWORD`, same file - that user is denied `select`, so it
can never see Authelia's index 1). Only the app joins
`proxy`; cron sits on `data` plus the stack's own bridge, because `data` is
internal and some background jobs need outbound internet.

MariaDB 11.8 is Nextcloud 34's recommended engine, and it is Nextcloud that
makes MariaDB non-negotiable for the whole box: PostgreSQL's 23-byte tuple
header and non-clustered indexes cost real space on `oc_filecache`-shaped
tables, which are millions of narrow rows
([data.md](data.md#why-two-engines-and-not-one)). The server-wide
`READ-COMMITTED` + ROW-binlog settings Nextcloud requires are set in
`data/compose.yaml`, and its database is created `utf8mb4` for 4-byte
character support.

There is no `depends_on` across compose projects, so a cold boot may show the
app restarting once or twice until MariaDB accepts connections -
`restart: unless-stopped` covers it.

## Proxy-awareness (the fiddly env block)

- `NEXTCLOUD_TRUSTED_DOMAINS: nextcloud.example.com 192.168.1.100` — both
  front doors. Any other Host header gets Nextcloud's "untrusted domain"
  page.
- `TRUSTED_PROXIES: 172.30.0.0/16` — the docker proxy subnet; makes Nextcloud
  take the client IP from `X-Forwarded-For`. This is also what makes the
  fail2ban filter meaningful: `remoteAddr` in `nextcloud.log` is the real
  attacker IP, not nginx's.
- The `OVERWRITE*` group pins generated URLs to
  `https://nextcloud.example.com`, but `OVERWRITECONDADDR: ^172\.30\..*`
  applies it **only to requests arriving through the proxy** — direct LAN
  access via `http://192.168.1.100:8081` keeps working un-rewritten.

## The 100 GB upload pipeline (the complex part)

Desktop/mobile clients upload big files in chunks (many PUTs), then issue one
`MOVE` and the server assembles the final file — answering only when done.
Three places must agree:

1. **nginx vhost**: `client_max_body_size 100G`, request/response buffering
   **off** (bodies stream through instead of spooling to the proxy's disk),
   `proxy_read_timeout 7200s` so the silent assembly of ~100 GB doesn't get
   cut off ([nginx.md](nginx.md)).
2. **PHP**: `PHP_UPLOAD_LIMIT: 100G` (and `PHP_MEMORY_LIMIT: 1G`) in compose.
3. **Disk**: assembly briefly needs chunks *and* result simultaneously — keep
   ~2× the largest file free in the `nextcloud` volume.

## Extra config (`config/csrf-optout.config.php`)

Nextcloud loads `config/config.php` plus every other `*.config.php` in that
directory and merges them (the image itself uses this for `redis.config.php`,
`apcu.config.php`, ...), so anything that has no env var can be bind-mounted in
read-only instead of being poked in with `occ`. Only `config.php` is ever
written by Nextcloud, so the `:ro` mount is safe and survives the entrypoint's
rsync on upgrade.

Currently that file holds `csrf.optout`, which exempts matching user agents
from SameSite cookie protection - the mobile apps need it or logins/uploads
fail. The setting **replaces** the upstream default rather than extending it,
so `/^WebDAVFS/` and `/^Microsoft-WebDAV-MiniRedir/` are repeated in the array
next to the RaiDrive, CrKey and Nextcloud-android/iOS entries.

## State & upgrades

One named volume now: `nextcloud_nextcloud` (files + config + `nextcloud.log`).
The database lives in `data_mariadbdata` and is backed up with `mariadb-dump`
([data.md](data.md#backups)) — the two belong together, since `config.php`
holds the instance id, secret and password salt that the schema is keyed to.
Restore or wipe them as a pair.

The image is pinned; Nextcloud upgrades **one major at a time** (the entrypoint
auto-migrates on start but refuses to skip majors), so never jump the pin more
than one major. First-run: the admin account is created via LAN `:8081` (db
fields pre-filled from env).

Misc: the vhost also fixes the `/.well-known/carddav|caldav` redirects that
calendar/contacts clients probe.
