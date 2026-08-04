# blocky (LAN DNS)

Ad/tracker-blocking resolver for the whole LAN: the router's DHCP hands out
`192.168.1.100` as DNS, so every device uses it without per-device setup.
Deliberately **outside** nginx — no subdomain, no cert — and ports 53/4000
must **never** be forwarded on the router: an internet-reachable resolver is
abused for DNS amplification within hours.

## Resolution path

- Upstreams are **DNS-over-TLS** (`tcp-tls:dns.quad9.net`,
  `tcp-tls:dns.mullvad.net`), fastest answer wins — the ISP sees only
  encrypted DNS traffic.
- `bootstrapDns` pins IPs for those two hostnames: the DoT upstreams are
  themselves names that need resolving — chicken-and-egg without it.
- `init.strategy: fast` + `loading.strategy: fast`: blocky starts and answers
  immediately, loading blocklists in the background, instead of refusing to
  start because an upstream or list URL was briefly unreachable (remember:
  when blocky is down, the LAN has no DNS).
- Blocklists, three groups: StevenBlack's hosts (`ads`), hagezi Pro
  (`trackers` — tracking/telemetry) and hagezi TIF medium (`malware` —
  malware/phishing/scam). TIF *full* would double blocky's RAM for marginal
  gain. More lists = more URLs under the matching group.
- Caching with `prefetching` re-resolves popular names before their TTL
  expires.

## Custom DNS

These records name this machine, so they are **not** in the tracked config.
Blocky is the one service here with no environment-variable substitution of
any kind, so `--config` points at the `config/` *folder* instead of a single
file: blocky loads every `*.yml` in it in lexical order and merges them, later
files winning. Tracked `00-base.yml` holds everything generic; gitignored
`10-local.yml` (copy it from `10-local.yml.example`) holds just this:

- `YOUR-HOSTNAME.lan → 192.168.1.100` — the server by name. Keep it in step
  with `SERVER_HOSTNAME` and `LAN_IP` in the root `.env` by hand; nothing
  cross-checks them.
- **Split-DNS** (commented out): `example.com → 192.168.1.100` maps the
  public domain *and all subdomains* straight to the server for LAN clients.
  Uncomment if the router lacks NAT loopback (symptom: `https://example.com`
  works from outside but not from the LAN) — traffic then stays local instead
  of going out and back through the router.
- A `conditional` block (commented) can forward router-managed zones
  (`.lan`, reverse lookups) to the router.

## Trade-off & monitoring

Every device now depends on this container: blocky down = the LAN "loses
internet" until `./homeserver.sh restart blocky`. Beszel only tracks its
CPU/RAM — the alert comes from the **Uptime Kuma DNS monitor** (type DNS,
server `192.168.1.100`), which is part of first-run setup. Port 4000 serves
Prometheus metrics + REST API (blocky has no web UI). Query logging is off by
default and stays off by design — flip `queryLog` on only for debugging.
