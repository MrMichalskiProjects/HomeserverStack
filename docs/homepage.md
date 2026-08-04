# homepage (dashboard / start page)

[gethomepage](https://gethomepage.dev) serves the start page at the bare root
domain `https://example.com` (Authelia-gated) and LAN `:8086`. It replaced a
hand-written static HTML page; the design keeps that page's property of
**zero external requests**.

## Configuration = five tracked YAMLs

Everything lives in `homepage/config/` and is picked up on page refresh — no
restart:

- `services.yaml` — the tiles (groups → name/icon/href/description). This
  file *is* the dashboard. The "(gated)" group mirrors which services have no
  login of their own.
- `settings.yaml` — title (`{{HOMEPAGE_VAR_HOSTNAME}}`), dark theme, group
  layout. Group names here must match `services.yaml` exactly.
- `widgets.yaml` — header row: a search box submitting to the local SearXNG
  (same Authelia session, so no login hop; search *suggestions* are
  deliberately off — they'd be a cross-origin browser fetch that CORS
  blocks) and a clock (renders in the browser, hence no TZ in compose).
- `bookmarks.yaml`, `docker.yaml`, `kubernetes.yaml` — **comments-only stubs
  that must exist**: homepage copies a demo skeleton over any *missing*
  config file (the check is per-file, on every load for the docker/k8s
  pair). The stubs pin them to "nothing".

## Self-hosted icons

`homepage/icons/` holds the logo files (downloaded once from the
dashboard-icons set, committed) and is mounted at `/app/public/icons`, so
homepage itself serves them as `/icons/<name>.png` — the browser never
touches a CDN. Three services without a public logo use tinted Material
Design SVGs (`upload.svg`, `music.svg`, `crystal-ball.svg` — pre-filled with
`#94a3b8` because raw MDI paths are black and would vanish on the dark
theme). Adding a tile: entry in `services.yaml` + drop a PNG here
(`curl -fsSLO https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/<name>.png`).

## The two compose gotchas

- `HOMEPAGE_ALLOWED_HOSTS: ${DOMAIN},${LAN_IP}:8086` — a Host-header
  allowlist; any other `Host:` gets HTTP 400. nginx forwards `Host: <domain>`;
  direct LAN access arrives as IP:port. `localhost:3000` is always implicitly
  allowed, which is what the image's **built-in healthcheck** relies on. Both
  values come from the root `.env`.
- `HOMEPAGE_VAR_DOMAIN` / `HOMEPAGE_VAR_HOSTNAME` — homepage substitutes any
  `HOMEPAGE_VAR_*` variable into the config files wherever
  `{{HOMEPAGE_VAR_NAME}}` appears, which is how the tile links and the title
  follow the root `.env`. The prefix is mandatory; a plain `DOMAIN` would be
  ignored.
- `LOG_TARGETS: stdout` — otherwise homepage writes a logfile *into the
  tracked config dir* (`config/logs/`, gitignored defensively anyway). With
  it, `./homeserver.sh logs homepage` shows everything and the stack holds
  zero runtime state — nothing to back up, nothing for rsync to fight over.

## Deliberate omissions

Tiles are plain links: no docker socket (no container discovery — that would
hand the dashboard read access to all of Docker) and no `siteMonitor` status
probes. Both are documented upstream and slot in per-tile in `services.yaml`
if ever wanted; internal probe targets would be the same upstreams nginx
uses (`http://gluetun:8082` for searxng, etc.).
