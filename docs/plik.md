# plik

Temporary file sharing (send someone a link, it expires). Web UI + API at
`https://plik.example.com` / LAN `:8084`.

## Access model — anonymous on purpose

`FeatureAuthentication = "disabled"` in `plikd.cfg`: no accounts, and the
vhost carries no Authelia gate — anyone with the URL can upload. That is the
point (sharing *with* outsiders works in both directions), and the abuse
surface is bounded instead of gated:

- `MaxFileSizeStr = 10GB`, TTL default **and** max 30 days (`FeatureSetTTL`
  lets uploaders choose shorter; `FeatureExtendTTL` disabled so links can't
  be kept alive forever).
- Per-upload protections are available in the UI: password (HTTP basic),
  **one-shot** (deleted after first download), removable-by-anyone, and
  E2E encryption (age).
- `EnableArchiveCompression` stays true (nicer downloads); flip to false if
  CPU-exhaustion DoS via archive downloads ever becomes a concern.
- The `nginx-abuse` fail2ban jail covers request floods; `UploadWhitelist`
  (CIDR list) exists in the config as the escalation if open upload is ever
  abused.

If you ever want accounts anyway: `FeatureAuthentication = "forced"` +
`FeatureLocalLogin`, and the commented `DefaultAdminLogin/Password` block
bootstraps an admin.

## Streaming & the proxy

`FeatureStream` enables uploads that are **never stored**: the download is
fed live from the uploader's open connection (`StreamTimeoutStr = 5m` is how
long an upload waits for its downloader). This only works because the nginx
vhost disables request/response buffering; the same block raises body size to
10G and timeouts to 1 h ([nginx.md](nginx.md)). `SourceIpHeader =
X-Forwarded-For` makes plik log real client IPs behind the proxy.

## State

Everything is in the named volume `plik_plik-files`: the uploaded files *and*
the sqlite metadata db (`ConnectionString = "files/plik.db"` deliberately
points inside the same volume so metadata survives container recreation
together with the data). One volume to back up. `plikd.cfg` itself is
tracked and mounted read-only.
