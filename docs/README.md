# Documentation

The main [README](../README.md) is the **runbook**: setup steps in order,
first-run actions, verification. These files are the **explanation**: how each
component works, how they fit together, and why the non-obvious parts look
the way they do. Read [architecture.md](architecture.md) first — every
component doc assumes it.

Placeholders (`example.com`, `YOUR-HOSTNAME`, `192.168.1.100`) appear
throughout as illustration. They are **not** substituted anywhere: the real
values live in the root `.env` and reach the configs on their own - see
[architecture.md](architecture.md#where-the-host-specific-values-live).

## Index

| Doc | Component |
|---|---|
| [architecture.md](architecture.md) | The whole system: networks, TLS/domain strategy, auth tiers, egress paths, deploy & update model |
| [storage.md](storage.md) | Every volume and bind dir: what holds state, what to back up, how to reset it |
| [data.md](data.md) | The shared mariadb + postgres + valkey: who uses which database, credentials, backups, upgrades |
| **Edge & security** | |
| [nginx.md](nginx.md) | Reverse proxy: vhost pattern, catch-all drop, certificates, big-file streaming |
| [authelia.md](authelia.md) | SSO gate: the `auth_request` flow, policies, TOTP, secrets |
| [fail2ban.md](fail2ban.md) | Host-level bans in `DOCKER-USER` and `INPUT` (containerized) - why and how |
| **Networking** | |
| [vpn.md](vpn.md) | Outbound Mullvad tunnel (gluetun) + the shared-namespace pattern |
| [wireguard.md](wireguard.md) | Inbound VPN, device groups, fail-closed policy routing |
| [blocky.md](blocky.md) | LAN DNS: DoT upstreams, blocklists, split-DNS |
| **Applications** | |
| [homepage.md](homepage.md) | Dashboard / start page |
| [nextcloud.md](nextcloud.md) | Files/calendar/contacts + the 100 GB upload pipeline |
| [syncthing.md](syncthing.md) | Folder sync (and why it's held on 1.x) |
| [plik.md](plik.md) | Temporary file sharing |
| [kiwix.md](kiwix.md) | Offline wiki library |
| [invidious.md](invidious.md) | YouTube frontend + companion |
| [redlib.md](redlib.md) | Reddit frontend (VPN-routed) |
| [searxng.md](searxng.md) | Meta search (VPN-routed) |
| [odysseus.md](odysseus.md) | AI workspace: upstream clone + the Mullvad patch |
| [lavalink.md](lavalink.md) | Discord audio node |
| [simplex.md](simplex.md) | SimpleX SMP/XFTP relays + their trust model |
| **Monitoring & management** | |
| [beszel.md](beszel.md) | Resource monitoring (hub + host agent) |
| [uptime-kuma.md](uptime-kuma.md) | Availability monitoring & alerts |
| [portainer.md](portainer.md) | Docker management UI (root-equivalent — double-gated) |
