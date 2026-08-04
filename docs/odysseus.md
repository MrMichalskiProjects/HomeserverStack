# odysseus

AI workspace (app + ChromaDB vector store + ntfy notifications) at
`https://odysseus.example.com` / LAN `:7000`. Own login — the admin password
is printed to the logs on first run:
`docker compose --project-directory odysseus logs | grep -i password`.

## The unusual part: an upstream clone + a patch

`odysseus/` is **not our code and not in git** — it's a clone of
`pewdiepie-archdaemon/odysseus`, recreated after a fresh checkout (README
step 0) and modified by the tracked `odysseus-mullvad.patch`. It's also the
only stack that is **built, not pulled** (`homeserver.sh` runs
`up -d --build` / `build --pull` for it). After pulling upstream updates:

```sh
git -C odysseus checkout docker-compose.yml && git -C odysseus pull \
  && git -C odysseus apply ../odysseus-mullvad.patch
```

## What the patch does, and why

Goal: **all** Odysseus egress (LLM APIs, web research, DNS, anything run in
the workspace) leaves via Mullvad, fail-closed. The patch rewrites upstream's
`docker-compose.yml`:

- `network_mode: "container:gluetun"` on all three containers (app,
  chromadb, ntfy) — the shared-namespace pattern from [vpn.md](vpn.md).
- Port publishing moves to `vpn/compose.yaml` (7000 UI,
  `127.0.0.1:`8100 chromadb, `127.0.0.1:`8091 ntfy — same host bindings as
  upstream's defaults), since namespace tenants can't publish ports.
- `extra_hosts: host.docker.internal` moves to the gluetun service (compose
  forbids it on shared-namespace containers) — that's how the app still
  reaches host services like Ollama at `http://host.docker.internal:11434`.
- Service-name DNS dies with the namespace share, so siblings become
  `localhost`: `CHROMADB_HOST=localhost`, and
  `SEARXNG_INSTANCE=http://localhost:8082`.
- Upstream's **bundled SearXNG service is deleted** — research uses the main
  [searxng](searxng.md) stack, which listens on 8082 *in the same
  namespace*. One instance instead of two; shared fate: a SearXNG bump that
  breaks search also breaks Odysseus research until rolled back.

Side effect worth knowing: workspace tasks that SSH to remote machines now
exit via Mullvad — those servers see a Mullvad IP, and tunnel-down makes the
tasks fail instead of leaking.

## State & secrets

Data lives under `odysseus/data/` (bind mounts from upstream's compose,
including `.local` persisted so installed serve engines survive recreation);
the whole `odysseus/` dir is gitignored. Being an upstream clone it sits
outside this repo's conventions, so `odysseus/.env` is the one file where the
domain still has to be written in by hand
(`sed -i "s/example\.com/YOURDOMAIN.TLD/g" odysseus/.env`, README step 1).
The nginx vhost allows 200 MB bodies for workspace uploads.
