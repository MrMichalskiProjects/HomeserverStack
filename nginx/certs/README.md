# TLS certificates

Drop your wildcard certificate here as:

- `fullchain.pem` — certificate + any intermediates, in that order
- `privkey.pem`   — private key

Covers `YOURDOMAIN.TLD` and `*.YOURDOMAIN.TLD` (every vhost in
`../conf.d/10-services.conf` references these two files). nginx reloads
every 6h (see `../compose.yaml`), so a replaced cert is picked up without a
restart — just overwrite the files in place before/at renewal.

## Snakeoil pair

`snakeoil-fullchain.pem` + `snakeoil-privkey.pem` (CN=none) are served by the
bare-IP catch-all vhost in `../conf.d/00-defaults.conf`, so IP scanners never
see the real certificate (which would reveal the domain). All `*.pem` files
here are gitignored; regenerate the pair if missing:

```sh
openssl req -x509 -nodes -newkey rsa:2048 -days 3650 -subj /CN=none \
  -keyout snakeoil-privkey.pem -out snakeoil-fullchain.pem
```
