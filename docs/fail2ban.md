# fail2ban (host-level bans)

Runs as a container (`crazymax/fail2ban:1.1.1-debian`) with `network_mode: host`
and `NET_ADMIN` + `NET_RAW`, so its `iptables` commands modify the host's own
netfilter tables directly. Managed by `homeserver.sh` like every other stack
(listed last in `STACKS` so the apps create their log files first).

## Mounts and how it sees logs

- `./filter.d` -> `/data/filter.d:ro` and `./jail.d` -> `/data/jail.d:ro` (the
  image symlinks both into `/etc/fail2ban/` at startup).
- `fail2ban-data` -> `/data/db` (named volume `fail2ban_fail2ban-data`, keeps
  `fail2ban.sqlite3` so active bans survive container restarts).
- `../nginx/logs` -> `/var/log/nginx:ro` (`access.log` and `scanners.log`).
- `../authelia/config` -> `/var/log/authelia:ro` (`authelia.log`).
- External volume `nextcloud_nextcloud` -> `/var/log/nextcloud:ro`
  (`data/nextcloud.log`, without hardcoding `/var/lib/docker/volumes/...`).
- `/run/log/journal`, `/var/log/journal`, `/etc/machine-id` (read-only) so the
  `-debian` variant's `python3-systemd` backend can tail host `sshd` events
  straight from journald (Debian writes no `/var/log/auth.log` by default).

## Why DOCKER-USER, and why iptables actions

Docker publishes ports with DNAT rules that route through the `FORWARD`
chain - packets to containers **never traverse `INPUT`**, so a stock fail2ban
ban (which inserts into `INPUT`) does nothing against container traffic.
Every container jail therefore sets:

```
banaction = iptables-allports
chain     = DOCKER-USER
```

`DOCKER-USER` is the chain Docker guarantees to consult before its own
forwarding rules. The action must be the `iptables-*` family even on nftables
distros: Docker still programs iptables(-nft), while a native nftables
input-hook action never sees forwarded traffic. The image auto-detects
`iptables-nft` vs `iptables-legacy` against the host kernel on startup.

These two lines are **set per container jail on purpose**, while `sshd`
explicitly sets `chain = INPUT` and `banaction = iptables-multiport` because
SSH runs on the host itself.

## The jails

| Jail | Watches | Trigger | Ban |
|---|---|---|---|
| `sshd` | host journald (`ssh.service` / `sshd.service`) | fail2ban defaults (5 / 10 min) | 10 min on your real SSH port (`INPUT`) - that's why `HomeserverStack.local` is **gitignored**; copy `HomeserverStack.local.example` and set `port` |
| `authelia` | `/var/log/authelia/authelia.log` | 10 failed gate logins / 15 min | 1 h, all ports (`DOCKER-USER`) |
| `nextcloud` | `/var/log/nextcloud/data/nextcloud.log` | 10 failed logins / 15 min | 1 h, all ports (`DOCKER-USER`) |
| `nginx-scanners` | `/var/log/nginx/scanners.log` | **first hit** | 1 day, all ports (`DOCKER-USER`) |
| `nginx-abuse` | `/var/log/nginx/access.log` | 15x 401/403/404 / 10 min | 1 h, all ports (`DOCKER-USER`) |

Filter notes (`filter.d/`): the scanners filter matches *every* line -
anything in that log already spoke to the bare IP / an unknown hostname and
got `444`, so one strike is fair. The abuse threshold is generous so a broken
favicon can't ban a legitimate user. The Nextcloud filter parses the JSON
log; `remoteAddr` is the real client IP only because `TRUSTED_PROXIES` is set
in the Nextcloud compose. The Authelia filter also catches password-reset
username probing.

## ignoreip and self-bans

Every jail ignores `127.0.0.1/8`, the LAN (`192.168.1.0/24`) and the docker
proxy subnet (`172.30.0.0/16`) - you can't ban yourself from home. Your VPN
exit IP is *not* exempt (it can't be; it changes). If you trip a jail from
outside, run from LAN/SSH:

```sh
sudo docker compose --project-directory fail2ban exec fail2ban fail2ban-client unban <ip>
```

## Ops notes

- If the host already has the system `fail2ban` package installed, disable it
  (`sudo systemctl disable --now fail2ban`) so two daemons don't fight over the
  same chains.
- `fail2ban` is last in `STACKS`, and on a brand-new server Nextcloud only
  creates `data/nextcloud.log` once its first-run admin wizard has run (or if
  you pre-touch the file) - a jail whose log file doesn't exist yet refuses to
  start until `./homeserver.sh restart fail2ban` after first-run setup.
- Test that bans land in the right chain:
  `sudo docker compose --project-directory fail2ban exec fail2ban fail2ban-client set nginx-scanners banip 198.51.100.1`,
  check `sudo iptables -nL DOCKER-USER`, then unban.
- `fail2ban/logrotate.d/HomeserverStack` still goes into `/etc/logrotate.d/` on
  the host to rotate `nginx/logs/*.log` and `authelia/config/authelia.log`
  weekly x4 with `copytruncate` (keeps container file handles valid; fail2ban
  follows truncation). Nextcloud rotates its own log.
- WireGuard (51820) and SimpleX (5223/5443) have **no jail on purpose**:
  both protocols ignore unauthenticated traffic, so there is nothing to
  observe or ban.
