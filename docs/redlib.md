# redlib

Private Reddit frontend at `https://redlib.example.com` / LAN `:8083`
(Authelia-gated; no accounts — preferences live in browser cookies).

## Placement: inside the Mullvad namespace

Redlib scrapes Reddit server-side, so *its* IP is what Reddit profiles. It
runs with `network_mode: "container:gluetun"` — all egress leaves through
the Mullvad tunnel with gluetun's kill switch ([vpn.md](vpn.md)). Practical
consequences:

- its LAN port (8083→8080) is published by `vpn/compose.yaml`, and nginx
  proxies to `gluetun:8080`;
- it owns port 8080 **inside the shared namespace** (searxng had to move to
  8082 for this reason);
- the vpn stack must be up first; restart redlib after gluetun is recreated;
- tunnel down → redlib errors instead of leaking the home IP.

## Hardening

The most locked-down container in the repo: `user: nobody`, `read_only`
root filesystem, `cap_drop: ALL`, `no-new-privileges`. Redlib is a stateless
Rust binary, so nothing needs to write anywhere. `REDLIB_ROBOTS_DISABLE_INDEXING`
adds its own noindex on top of the vhost's `X-Robots-Tag`. The healthcheck
polls `/settings` locally every 5 minutes.

## Image pin

quay.io publishes only rolling `sha-<commit>` tags (no semver), so the pin is
a specific master commit. Bumping = picking a newer `sha-*` tag from
<https://quay.io/repository/redlib/redlib?tab=tags>. State: none — nothing to
back up.
