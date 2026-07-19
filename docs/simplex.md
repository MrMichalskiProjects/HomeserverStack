# simplex (SMP + XFTP relays)

Two self-hosted relays for the [SimpleX Chat](https://simplex.chat) apps:
`smp-server` (message queues, port 5223) and `xftp-server` (file chunks,
container port 443 published as **5443** because nginx owns host 443). Both
ports are forwarded on the router. Messages and files are E2E-encrypted blobs
the server cannot read; the server's value is availability + metadata
minimization.

## Trust model (why this sits outside nginx)

SimpleX clients connect to an address like

```
smp://<CA-fingerprint>:<password>@smp.example.com
xftp://<CA-fingerprint>:<password>@xftp.example.com:5443
```

The client pins the **CA fingerprint** from the address and ignores
hostnames/CN entirely. So: no wildcard cert, no vhost, no HTTP anywhere —
the relays terminate their own TLS with a self-generated identity created on
first start. The `:5443` must be typed into the app by hand (the server
prints its address portless, not knowing about the port mapping).

The password halves are `SMP_PASSWORD`/`XFTP_PASSWORD` from the gitignored
`simplex/.env`: required to *create* queues / *upload* files (i.e. only your
own devices), while contacts receiving from you need nothing. The compose
uses `${VAR:?}` guards because an **empty** XFTP password would silently
mean an open public file relay.

## The CN=none cert scrub (the complex part)

First start writes the FQDN (`ADDR`) into the online TLS certificate's CN —
readable by anyone scanning ports 5223/5443, which would defeat the
snakeoil/domain-hiding design ([architecture](architecture.md)). Since
clients never check the name, the post-init runbook (README, SimpleX
section) re-issues both online certs with `cert --cn none`: **identity and
fingerprint stay the same**, the scan now shows `CN=none` with a generic
`SMP server CA` issuer. A scanner can tell *a* SimpleX relay lives there,
but not whose. Do the scrub before forwarding the ports; verify with
`openssl s_client | openssl x509 -noout -subject`.

## State: what's what

Everything is baked into `./smp/` + `./xftp/` on the **first** start only
(changing `ADDR`/`PASS`/`QUOTA` later means editing the generated `.ini`
files):

- `*/config/` — CA + TLS keys, `fingerprint`, server ini. This **is the
  server identity**: losing it means a new fingerprint and every contact
  re-adding your server. Back it up. Upstream advises moving both
  `config/ca.key` files off the server after setup (whoever holds one can
  re-issue the online cert with the same identity); restore only to run
  `cert` again.
- `*/data/` — the **store log**: an append-only journal of queues,
  undelivered messages and file chunks. This is persistence, not activity
  logging — without `--store-log`, every restart would wipe all queues and
  in-flight messages. Daily stats are anonymous aggregate counters.
- `xftp/files/` — the chunks themselves, capped by `QUOTA` (10gb; lowercase
  `<n>gb` only — the entrypoint rejects other spellings) and expired after
  7 days (`expire_files_hours = 168`, set by the runbook sed; default 48 h).

No fail2ban jail, same reasoning as WireGuard: nothing unauthenticated gets
past the TLS handshake, and logs go to container stdout, not files.
