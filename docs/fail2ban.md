# fail2ban (host-level bans)

Not a container — fail2ban runs on the **host** (README step 8 copies
`fail2ban/filter.d/*`, `jail.d/HomeserverStack.local`, and a logrotate file into
`/etc/`). The stacks' job is only to write greppable logs to disk.

## Why DOCKER-USER, and why iptables actions

Docker publishes ports with DNAT rules that route through the `FORWARD`
chain — packets to containers **never traverse `INPUT`**, so a stock fail2ban
ban (which inserts into `INPUT`) does nothing against container traffic.
Every jail here therefore sets:

```
banaction = iptables-allports
chain     = DOCKER-USER
```

`DOCKER-USER` is the chain Docker guarantees to consult before its own
forwarding rules. The action must be the `iptables-*` family even on nftables
distros: Docker still programs iptables(-nft), while a distro-default
nftables action would hook only the input path and never see forwarded
traffic.

These two lines are **repeated per jail on purpose**. Putting them in
`[DEFAULT]` would leak into `sshd` and every other host jail, moving *their*
bans into `DOCKER-USER` where they'd stop protecting host services.

## The jails

| Jail | Watches | Trigger | Ban |
|---|---|---|---|
| `sshd` | host SSH | distro defaults | pins your real SSH port - that's why the whole jail file is **gitignored**; after a clone, copy `HomeserverStack.local.example` to `HomeserverStack.local` and set the port (or restore from backup) |
| `authelia` | `authelia/config/authelia.log` | 5 failed gate logins / 10 min | 1 h, all ports |
| `nextcloud` | `nextcloud.log` inside the `nextcloud_nextcloud` volume | 5 failed logins / 10 min | 1 h, all ports |
| `nginx-scanners` | `nginx/logs/scanners.log` | **first hit** | 1 day, all ports |
| `nginx-abuse` | `nginx/logs/access.log` | 15× 401/403/404 / 10 min | 1 h, all ports |

Filter notes (`filter.d/`): the scanners filter matches *every* line —
anything in that log already spoke to the bare IP / an unknown hostname and
got `444`, so one strike is fair. The abuse threshold is generous so a broken
favicon can't ban a legitimate user. The Nextcloud filter parses the JSON
log; `remoteAddr` is the real client IP only because `TRUSTED_PROXIES` is set
in the Nextcloud compose. The Authelia filter also catches password-reset
username probing.

## ignoreip and self-bans

Every jail ignores `127.0.0.1/8`, the LAN (`192.168.1.0/24`) and the docker
proxy subnet (`172.30.0.0/16`) — you can't ban yourself from home. Your VPN
exit IP is *not* exempt (it can't be; it changes). If you trip a jail from
outside: `sudo fail2ban-client unban <ip>` from LAN/SSH.

## Ops notes

- Start fail2ban only **after** the stacks have run once — a jail whose log
  file doesn't exist yet refuses to start.
- Test that bans land in the right chain:
  `sudo fail2ban-client set nginx-scanners banip 198.51.100.1`, check
  `sudo iptables -nL DOCKER-USER`, then unban.
- `logrotate.d/HomeserverStack` rotates nginx + Authelia logs weekly ×4 with
  `copytruncate` (keeps container file handles valid; fail2ban follows
  truncation). Nextcloud rotates its own log.
- WireGuard (51820) and SimpleX (5223/5443) have **no jail on purpose**:
  both protocols ignore unauthenticated traffic, so there is nothing to
  observe or ban.
