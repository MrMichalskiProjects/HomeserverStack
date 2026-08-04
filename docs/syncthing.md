# syncthing

Continuous folder sync between your devices; the server is the always-on
node. GUI at `https://syncthing.example.com` / LAN `:8384` — **it starts with
no GUI password**: setting Settings → GUI → user+password is a first-run
step, not optional, because the vhost is not Authelia-gated (Syncthing counts
as "own login").

## Ports

| Port | Role |
|---|---|
| 8384 | web GUI (proxied) |
| 22000 tcp+udp | sync transfers (QUIC on udp) |
| 21027/udp | local discovery broadcasts |

Forwarding 22000 on the router is **optional**: without it, remote devices
still sync via Syncthing's community relays (slower); with it, direct
connections. LAN devices connect directly either way via 21027 discovery.

## Why it's pinned to 1.30.0

Syncthing 2.x migrates the internal database **one-way** on first start —
after that there is no rolling back to 1.x binaries against the same data
dir. The pin (`syncthing/syncthing:1.30.0`, the final 1.x) makes that jump a
deliberate decision instead of a side effect of an image pull. When you do
bump to 2.x: back up `syncthing/data` first, expect the migration pause on
first start, and re-verify the GUI credentials survived.

## State

Everything (config, keys, the synced folders themselves by default) lives in
the bind mount `syncthing/data` → `/var/syncthing` — gitignored, on the
backup list, and excluded from any `rsync --delete`. `hostname:
${SERVER_HOSTNAME}` (root `.env`) is what other devices see as the device
name; PUID/PGID 1000 keep the files owned by the regular host user.
