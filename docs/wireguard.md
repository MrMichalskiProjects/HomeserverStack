# wireguard (inbound VPN + WGDashboard)

The mirror image of [vpn](vpn.md): devices dial **into** home through
`example.com:51820/udp` (the only forwarded port). Peers are managed in the
WGDashboard web UI (`https://wg.example.com` — Authelia *and* the dashboard's
own login from `wireguard/.env` — or LAN `:10086`, never forwarded).

## Interfaces

- **wg0** (`10.8.0.1/24`) — the server every device connects to. Peers are
  added in the UI (QR / .conf export; strictly one peer per device — two
  devices on one peer kick each other's session).
- **wg1…wg4** — optional Mullvad uplinks, one per **device group**. Each is a
  plain WireGuard client config (`config/wgN.conf`, from
  `wg-uplink.conf.example`) with `Table = 5N`: its routes land in a dedicated
  routing table instead of the main one.

## Device groups (the complex part)

A group makes many peers share one Mullvad uplink — to the outside the whole
group is a single Mullvad "device", so 20 phones cost one of the account's
five device slots (gluetun holds one slot → up to 4 groups on the same
account). **Where a peer exits is decided purely by the address you assign
it**:

| Peer address | Exit | Client DNS | MTU |
|---|---|---|---|
| 10.8.0.2–126 | home connection | `192.168.1.100` (Blocky) | default |
| 10.8.0.129–158 | Mullvad group 1 (wg1 / table 51) | `10.64.0.1` | 1280 |
| 10.8.0.161–190 | group 2 (wg2 / 52) | `10.64.0.1` | 1280 |
| 10.8.0.193–222 | group 3 (wg3 / 53) | `10.64.0.1` | 1280 |
| 10.8.0.225–254 | group 4 (wg4 / 54) | `10.64.0.1` | 1280 |

## wg-rules.sh — policy routing, fail closed

The dashboard **rewrites `wg0.conf`** whenever peers change, so the conf
can't safely hold routing logic. Instead wg0's `PostUp`/`PostDown` run the
read-only-mounted `wg-rules.sh`, which is idempotent in both directions
(`up` adds, `down` deletes the same rules):

1. `MASQUERADE` for `10.8.0.0/24` out of `eth0` and each `wgN` — peers NAT
   whichever way they leave.
2. `ip rule pref 98/99`: group peers (`10.8.0.128/25`) still reach other VPN
   peers, the LAN, and the docker subnet via the main table — delete these
   three lines for Mullvad-only purism. The LAN one reads `$LAN_SUBNET` from
   the container environment (compose passes it through from the root `.env`);
   the script aborts if it is unset, which fails the interface bring-up rather
   than guessing a subnet and quietly tunnelling LAN traffic.
3. Per group: `ip rule pref 100 from 10.8.0.X/27 lookup 5N`, then
   `pref 101 … blackhole`. Traffic tries the group's table first; if the
   uplink is missing or down (its routes absent), the packet falls through to
   the **blackhole** — a group never leaks out through the home IP. All four
   groups are pre-wired even if only wg1 exists.

`$LAN_SUBNET` reaching the script depends on the dashboard handing the
container environment down to `wg-quick`, which spawns `PostUp`. If it ever
doesn't, the failure is loud and total: `LAN_SUBNET not set in the wireguard
container environment` in the logs, `PostUp` exits non-zero, and `wg-quick`
aborts the whole interface — wg0 simply never comes up. Confirm the value is
visible from inside before relying on it:

```sh
docker compose --project-directory wireguard exec wireguard printenv LAN_SUBNET
```

Fail-closed test: `wg-quick down wg1` inside the container → group-1 peers
lose internet (home peers and other groups unaffected); `up wg1` restores.

## set-country.sh

`./wireguard/set-country.sh <group> <cc>` asks Mullvad's public relay API for
a random relay in that country and rewrites only `PublicKey`/`Endpoint` in
`config/wgN.conf` (bouncing the interface if running; needs `jq`). The
group's device key and address never change, so **peers and their QR codes
survive every country switch**. `set-country.sh list` prints codes.

## Keys & ops

- `wireguard/config/` (server + uplink confs, rewritten by the dashboard) and
  `wireguard/data/` (dashboard db) are gitignored — they *are* the keys.
  Back both up.
- `wg_autostart: wg0,wg1` in compose is what the container brings up at
  start; add new groups there.
- Container needs `NET_ADMIN` + sysctls `ip_forward` and `src_valid_mark`
  (containers default to 0; NAT between wg0 and eth0/wgN requires them).
- No fail2ban jail on purpose: WireGuard never answers unauthenticated
  packets, so the forwarded port is invisible to scanners and there's
  nothing to ban.
- Testing from inside the LAN needs NAT loopback on the router — or Blocky's
  split-DNS line ([blocky.md](blocky.md)).
