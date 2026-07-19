# uptime-kuma

Availability monitoring and alerting: polls every service, keeps
response-time history, and pushes notifications (Telegram/ntfy/email/…,
configured in its UI) when something goes down. `https://uptime.example.com`
/ LAN `:3001`, own login created on first run.

## What to monitor (first-run step 9)

- Every public URL (`https://<sub>.example.com`) — this exercises the whole
  chain: DNS → router → nginx → cert → Authelia (gated services answer the
  redirect to the login page, which still proves the path works) → app.
- A **DNS monitor** (server `192.168.1.100`) for blocky — the one outage the
  URL monitors can't distinguish from "internet down", and the one that
  takes the whole LAN with it.
- Optionally the LAN ports for the direct path, and **docker container
  monitors**: the compose mounts the docker socket read-only precisely so
  Kuma can watch container state (a container can be "running" while its
  vhost is broken, and vice versa — the two monitor types catch different
  failures).

## Placement quirk

Kuma runs on the same box it monitors — it cannot tell you the *server* is
down (nothing on a dead box can). Its job is granular per-service alerting;
whole-box death is what an external check or your own noticing covers. Kuma
2.x is the pinned major (`2.4.0`).

State: the `uptime-kuma_kuma-data` named volume (monitors, history, notifier
configs) — on the backup list.
