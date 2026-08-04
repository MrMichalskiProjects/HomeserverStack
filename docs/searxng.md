# searxng

Self-hosted meta search engine at `https://searx.example.com` (note: subdomain
`searx`, not `searxng`) / LAN `:8082`. Authelia-gated; also the search box on
the homepage dashboard and the research backend for Odysseus.

## Placement: inside the Mullvad namespace

Like redlib, searxng queries upstream engines server-side, so it lives in
gluetun's network namespace — Google/Bing/etc. see a Mullvad IP, and the kill
switch guarantees no home-IP fallback ([vpn.md](vpn.md)). Hence:

- `GRANIAN_PORT=8082` — a **non-default port**, because redlib already owns
  8080 inside the shared namespace. It must be `GRANIAN_*`: the image serves
  through granian, which reads `GRANIAN_HOST`/`GRANIAN_PORT` (defaults `::`
  and `8080`). `SEARXNG_BIND_ADDRESS`/`SEARXNG_PORT` are legacy uwsgi-era
  vars and are silently ignored — set only those and searxng still binds 8080
  and dies with `RuntimeError: Address already in use` against redlib;
- the LAN port lives in `vpn/compose.yaml`, nginx proxies to `gluetun:8082`;
- vpn stack first; restart searxng after gluetun is recreated.

## Configuration

`searxng/config/settings.yml` is minimal on purpose
(`use_default_settings: true` inherits everything else upstream):

- `limiter: false` — SearXNG's bot limiter is off **because the Authelia
  gate already keeps bots out**. If this is ever exposed ungated, turn the
  limiter on and point it at the shared valkey in the [data](data.md) stack.
  That is not free here: searxng has no network namespace of its own (it lives
  in gluetun's), so gluetun would have to join the `data` network and carry
  `172.31.0.0/16` in `FIREWALL_OUTBOUND_SUBNETS`. Left undone on purpose.
- `image_proxy: true` — result thumbnails are fetched by the server (through
  Mullvad), not by your browser.
- `formats: [html, json]` — **json is load-bearing**: Odysseus's research
  agent queries SearXNG's JSON API (`http://localhost:8082` inside the shared
  namespace). Removing it breaks Odysseus research, not just an API nicety.
- `secret_key` comes from `SEARXNG_SECRET` in the gitignored `.env`, keeping
  settings.yml trackable.

The container keeps `cap_drop: ALL` plus the four caps its entrypoint needs
for first-boot chown/priv-drop (`CHOWN SETGID SETUID DAC_OVERRIDE` — the set
recommended by upstream).

## Image pin

SearXNG publishes rolling `YYYY.M.D-<commit>` tags, no releases. Upstream
occasionally ships a broken daily (it has happened — see the pin note in
`odysseus-mullvad.patch` history), which is exactly why the pin exists: bump
deliberately, verify search + Odysseus research after. State: none.
