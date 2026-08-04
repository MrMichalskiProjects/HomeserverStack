# plik

Temporary file sharing (send someone a link, it expires). Web UI + API at
`https://plik.example.com` / LAN `:8084`.

## Access model — anonymous on purpose

`FeatureAuthentication = "disabled"` in `plikd.cfg`: no accounts, and the
vhost carries no Authelia gate — anyone with the URL can upload. That is the
point (sharing *with* outsiders works in both directions), and the abuse
surface is bounded instead of gated:

- `MaxFileSizeStr = 10GB`, TTL default **and** max 30 days (`FeatureSetTTL`
  lets uploaders choose shorter; `FeatureExtendTTL` disabled so links can't
  be kept alive forever).
- Per-upload protections are available in the UI: password (HTTP basic),
  **one-shot** (deleted after first download), removable-by-anyone, and
  E2E encryption (age).
- `EnableArchiveCompression` stays true (nicer downloads); flip to false if
  CPU-exhaustion DoS via archive downloads ever becomes a concern.
- The `nginx-abuse` fail2ban jail covers request floods; `UploadWhitelist`
  (CIDR list) exists in the config as the escalation if open upload is ever
  abused.

If you ever want accounts anyway: `FeatureAuthentication = "forced"` +
`FeatureLocalLogin`, and the commented `DefaultAdminLogin/Password` block
bootstraps an admin.

## Streaming & the proxy

`FeatureStream` enables uploads that are **never stored**: the download is
fed live from the uploader's open connection (`StreamTimeoutStr = 5m` is how
long an upload waits for its downloader). This only works because the nginx
vhost disables request/response buffering; the same block raises body size to
10G and timeouts to 1 h ([nginx.md](nginx.md)). `SourceIpHeader =
X-Forwarded-For` makes plik log real client IPs behind the proxy.

## State

Two halves, in two places:

- **File blobs** in the named volume `plik_plik-files`.
- **Metadata** (links, TTLs, passwords, one-shot flags) in the shared postgres
  ([data.md](data.md)), database `plik`, role `plik`.

They have to be wiped together or not at all: dropping the metadata leaves the
blobs behind as unreachable orphans, and dropping the blobs leaves links that
404.

`plikd.cfg` is tracked and mounted read-only, which is why the DSN in it
carries **no password**:

```
ConnectionString = "host=postgres port=5432 user=plik dbname=plik sslmode=disable"
```

Plik can override any top-level config key from the environment
(`PLIKD_<SCREAMING_SNAKE>`) but **not** keys nested inside
`[MetadataBackendConfig]`, so the DSN cannot come from `.env` the usual way.
The way out is the driver: Plik's postgres backend is gorm on pgx, which
applies libpq's environment defaults for anything the DSN omits - so compose
sets `PGPASSWORD` from `PLIK_DB_PASSWORD` in the root `.env` and the secret
never touches a tracked file.

**That is also why Plik is the one service on Postgres by choice.** Everything
else with a driver choice went to MariaDB, but Go's MySQL driver has no
`PGPASSWORD` equivalent - a MariaDB DSN would have to carry the password inline
in this tracked file. Postgres runs for [Invidious](invidious.md) regardless,
so putting Plik there costs nothing.
