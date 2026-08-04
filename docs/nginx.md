# nginx (reverse proxy)

Stock `nginx:1.30.4-alpine` with everything mounted read-only:
`templates/` (two files), `snippets/` (three includes), `certs/`. Only `logs/`
is writable — the bind mount **shadows the image's stdout symlinks**, turning
access/error logs back into real files so host fail2ban can tail them (side
effect: `docker compose logs nginx` is quiet; read the files instead).

## Config layout

Files are *templates*, not final config. The image's entrypoint runs
`envsubst` over `/etc/nginx/templates/*.template` into `/etc/nginx/conf.d/`
before nginx starts, which is how `${DOMAIN}` from the root `.env` gets in.
Two consequences worth knowing:

- `conf.d/` is a **tmpfs**, not a bind mount. It has to be writable for the
  render step (the entrypoint skips silently if it isn't, leaving nginx with
  no vhosts), and mounting it also drops the image's own `default.conf`,
  which would otherwise clash with our `default_server`. Nothing there
  survives a restart — edit `templates/`, then
  `./homeserver.sh restart nginx`.
- `NGINX_ENVSUBST_FILTER: "^(DOMAIN|LAN_IP)$"` restricts the substitution to
  those two names. Without it `envsubst` would also replace any `$var` in the
  config that happens to match an environment variable — `$host`, `$scheme`
  and `$request_uri` are only safe because nothing exports those names.

- `templates/00-defaults.conf.template` — http-level defaults + the catch-alls.
- `templates/10-services.conf.template` — every real vhost, split by a comment
  banner into *gated by Authelia* vs *own login, proxied directly*.
- `snippets/proxy.conf` — the standard proxy headers (Host, X-Forwarded-*,
  websocket Upgrade/Connection via the `map $http_upgrade` in 00-defaults).
- `snippets/authelia-location.conf` + `authelia-authrequest.conf` — the SSO
  gate, two include lines per vhost (see [authelia.md](authelia.md)). Only
  `templates/` is rendered, so the 401 redirect target reaches this snippet as
  `$authelia_url`, an nginx variable published by a `map` in 00-defaults.

## The variable-upstream pattern

Every vhost proxies like this:

```nginx
set $upstream http://nextcloud:80;
proxy_pass $upstream;
```

With a literal `proxy_pass`, nginx resolves all upstreams **at startup** and
refuses to start if any container is down — one broken stack would take the
whole proxy down. A variable defers resolution to request time via the
`resolver 127.0.0.11 valid=30s;` (Docker's embedded DNS) declared in
00-defaults: nginx always boots, and a stopped app just 502s its own vhost.

## Catch-all: what scanners see

Requests that don't match a real hostname hit the `default_server` blocks:
port 80 answers `444` (nginx's "close the connection, send nothing"); port
443 completes the TLS handshake with the **snakeoil `CN=none` certificate**
and then `444`s. The real wildcard cert never appears without correct SNI, so
the domain stays invisible to IP-range scanners. Both blocks log to
`scanners.log`, where the `nginx-scanners` fail2ban jail bans on the first
line. A third catch-all on port 80 redirects real hostnames to HTTPS.

## Certificates

`certs/fullchain.pem` + `privkey.pem`: one user-supplied wildcard for
`example.com` + `*.example.com`, referenced by every vhost, gitignored. There
is no ACME client; the compose command runs a `sleep 6h && nginx -s reload`
loop, so renewing means overwriting the two files in place. The snakeoil pair
is tracked-adjacent (regeneration one-liner in `certs/README.md`):

```sh
openssl req -x509 -nodes -newkey rsa:2048 -days 3650 -subj /CN=none \
  -keyout snakeoil-privkey.pem -out snakeoil-fullchain.pem
```

## Big-file streaming (the complex vhosts)

Defaults are `proxy_read/send_timeout 360s` at http level; two vhosts
override heavily:

- **nextcloud** (`client_max_body_size 100G`): Nextcloud clients upload in
  chunked PUTs, then send one `MOVE` that makes the server assemble the file
  — nothing comes back until assembly finishes, so `proxy_read_timeout 7200s`
  must cover ~200 GB of disk I/O for a 100 GB file.
  `proxy_request_buffering off` + `proxy_buffering off` stream bodies through
  instead of nginx spooling every upload to its own disk first. Also hosts
  the `/.well-known/carddav|caldav → /remote.php/dav/` redirects.
- **plik** (`10G`, 3600s): same treatment; buffering off is additionally
  *required* for plik's stream mode, where a download is fed live by the
  uploader's connection.

Other one-offs: odysseus allows `200M` bodies (file uploads to the
workspace); lavalink's vhost carries a long-lived websocket
(`/v4/websocket`) which `proxy.conf`'s Upgrade headers already handle —
Lavalink's 60 s stats messages keep it alive past the idle timeouts.

## Adding a vhost

Copy any server block in `10-services.conf`: change `server_name` and the
`set $upstream`; keep the cert lines and `X-Robots-Tag`; include the two
authelia snippets only if the app has no login of its own (then also add the
domain to Authelia's `access_control` — both halves are needed). The wildcard
cert already covers any new subdomain; DNS needs nothing if you use a
wildcard record.
