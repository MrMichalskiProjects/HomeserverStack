# portainer

Web UI for the Docker daemon itself: inspect containers, tail logs, open an
exec console, restart things, browse images/volumes/networks — from a
browser instead of SSH. `https://portainer.example.com` / LAN `:9000`.

## Threat model: this one is root-equivalent

Portainer mounts the docker socket **read-write** — that's its job, and it
means anyone controlling Portainer controls the host (a rw socket can start
a privileged container over `/`). Consequences in this setup:

- It gets the wireguard-dashboard treatment: **Authelia in front AND its own
  admin login** — the login form (and any future Portainer exploit) is never
  reachable from the internet anonymously.
- Only HTTP 9000 is published (nginx terminates TLS; on the LAN the perimeter
  is the router, as everywhere here). Portainer's own 9443 TLS and the 8000
  edge-agent tunnel port stay unpublished — no edge agents in use.
- The LAN port bypasses Authelia like every LAN port, but still hits
  Portainer's own login.

## First run — the 5-minute window

For exactly the reason above, Portainer refuses to accept a *late* admin
registration: create the admin account **within 5 minutes of first start**,
or it locks and needs `./homeserver.sh restart portainer` to reopen the
window (README step 6). Then select the **local** environment (the socket).

## Coexisting with homeserver.sh (read this one)

The compose files in this repo are the **source of truth**. Portainer sees
the stacks as "external" compose projects: use it freely for *observing and
ad-hoc ops* (logs, console, stats, restart, prune), but don't *reconfigure*
compose-managed containers through it — any change made in Portainer
(env, ports, images) is silently reverted the next time
`./homeserver.sh up <stack>` recreates the container from its compose file.
Config changes belong in the repo, deployed the usual way.

The exec console and log streaming run over websockets, which the nginx
`proxy.conf` Upgrade headers already handle — they work through the vhost
with a valid Authelia session.

## State & updates

The `portainer_portainer-data` named volume holds users, settings and
environment definitions — on the backup list. Image pinned
(`portainer/portainer-ce:2.39.5`, the LTS line); bump like every other pin.
