# invidious

Private YouTube frontend at `https://invidious.example.com` / LAN `:3000`
(Authelia-gated). Two containers: the app and **invidious-companion**. The
database is the shared postgres in the [data](data.md) stack.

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
public vhost). `COMPANION_KEY` and `HMAC_KEY` come from the gitignored
`invidious/.env`; the database password is `INVIDIOUS_DB_PASSWORD` in the root
`.env`, shared with the stack that creates the role.

## Postgres

Database `invidious`, role **`kemal`** (upstream's name everywhere, kept so
its docs and issue threads still apply), on the shared server described in
[data.md](data.md). Invidious builds its own schema: `check_tables: true` makes
it `CREATE TABLE` from the SQL files **baked into its own image** whenever one
is missing, and add missing columns to the ones that exist. That is why this
stack no longer carries a `config/sql` copy or a db init script - they only
ever existed to seed a dedicated postgres container.

If the schema ever needs to be inspected or replayed by hand, it is in the app
container:

```sh
docker compose --project-directory invidious exec invidious ls config/sql
```

Invidious is the reason a PostgreSQL server exists on this box at all -
everything else that has a choice is on MariaDB, and Invidious has no MySQL
driver ([data.md](data.md#why-two-engines-and-not-one)).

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
