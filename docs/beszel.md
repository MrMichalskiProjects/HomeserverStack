# beszel

Resource monitoring: CPU, RAM, disk, network, temperatures, and
**per-container** stats, with history. Two containers with very different
privilege levels:

- **beszel** (the hub) — ordinary web app on the proxy network,
  `https://beszel.example.com` / LAN `:8090`, own login. Stores its data in
  the bind dir `beszel/beszel_data` (gitignored, on the backup list). It is
  built on PocketBase, which is SQLite-only by design and whose author has
  ruled out other engines, so this one cannot join the shared databases
  ([data.md](data.md)) no matter what — it is the last service on the box with
  a database nothing else uses.
- **beszel-agent** — the actual collector. Runs with `network_mode: host`
  (sees real host interfaces/metrics instead of a container-eye view) and a
  **read-only docker socket** mount for per-container stats. Listens on
  45876, which stays LAN-internal — the hub polls it, nothing is forwarded.

## The pairing dance (first run)

The agent authenticates the hub by public key, so the order matters and is a
README step-6 item:

1. Open the hub UI, create the admin account, *Add system* (name
   `YOUR-HOSTNAME`, host `192.168.1.100`, port `45876`).
2. The dialog shows a **public key** — put it into `beszel/.env` as
   `AGENT_KEY`.
3. `./homeserver.sh up beszel` again so the agent starts with the key. It
   connects out to the hub; the system goes green.

## Division of labour vs Uptime Kuma

Beszel answers "how much is it using / is the box healthy"; it does not
alert on service availability. [Uptime Kuma](uptime-kuma.md) answers "is it
up" and does the alerting — e.g. blocky's DNS outage is caught by a Kuma DNS
monitor while beszel would happily show the dead container's flat CPU line.
