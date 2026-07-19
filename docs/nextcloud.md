# nextcloud

Four containers: the **app** (`nextcloud:34.0.1-apache`), a **cron** runner
(same image, entrypoint `/cron.sh` — background jobs run reliably instead of
piggybacking on page loads), **mariadb 11.4** (LTS; `READ-COMMITTED` +
row-format binlog per Nextcloud's recommendation) and **redis** (locking +
cache). Only the app joins the `proxy` network; db/redis live on the stack's
private `default` network and share the `nextcloud` volume with cron.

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

## State & upgrades

Named volumes `nextcloud_nextcloud` (files + config + `nextcloud.log`) and
`nextcloud_db` — both on the backup list. The image is pinned; Nextcloud
upgrades **one major at a time** (the entrypoint auto-migrates on start but
refuses to skip majors), so never jump the pin more than one major, and bump
mariadb only within 11.4.x unless you plan a real migration. First-run: the
admin account is created via LAN `:8081` (db fields pre-filled from env).

Misc: the vhost also fixes the `/.well-known/carddav|caldav` redirects that
calendar/contacts clients probe.
