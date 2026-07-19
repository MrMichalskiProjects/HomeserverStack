# invidious

Private YouTube frontend at `https://invidious.example.com` / LAN `:3000`
(Authelia-gated). Three containers: the app, **invidious-companion**, and
postgres.

## Why a "companion"

YouTube constantly changes its player/signature obfuscation; the companion is
the upstream project's dedicated service that handles video resolution and
playback tokens so the main app doesn't break weekly. The app finds it at the
private URL `http://invidious-companion:8282/companion`, authenticated by the
shared `COMPANION_KEY`. It runs maximally hardened — `cap_drop: ALL`,
`read_only` root fs, `no-new-privileges`, with a single writable named volume
for its youtubei.js cache. If playback breaks, its logs are the first place
to look:

```sh
docker compose --project-directory invidious logs invidious-companion
```

## Configuration model

There is no config file: the whole config is the `INVIDIOUS_CONFIG` env
block in compose (db credentials, companion wiring, `hmac_key`,
`domain`/`https_only`/`external_port: 443` so generated URLs point at the
public vhost). Secrets (`POSTGRES_PASSWORD`, `COMPANION_KEY`, `HMAC_KEY`)
come from the gitignored `invidious/.env`. `check_tables: true` lets the app
create/migrate its schema on start.

## Postgres

Pinned to major **14** (upstream's supported major; the data dir was
initialized with it — a major jump needs a real `pg_upgrade`, so only
14.x patch bumps are safe). Init script + schema mounts come from the
upstream deployment; the `postgresdata` named volume is on the backup list.
The app waits for its healthcheck (`depends_on: condition:
service_healthy`).

## Quirks

- **Rolling images**: invidious publishes only date-commit tags (no semver),
  so the pin looks like `2026.07.14-e5bde4b`. Same for the companion.
- The app's own healthcheck polls `/api/v1/trending` — i.e. it *tests actual
  YouTube reachability*, not just the process.
- Log growth is capped in compose (`max-size: 1G` × 4 files) — Invidious is
  chatty.
- **Egress is direct, not via Mullvad**, on purpose: YouTube aggressively
  blocks datacenter/VPN IPs; a residential IP behind the Authelia gate is
  what keeps playback working. If it still breaks, it's usually the
  companion needing an image bump.
