# Authelia (SSO gate)

Single sign-on portal at `https://auth.example.com` (port 9091 on the LAN).
Services without their own login never see an anonymous request: nginx asks
Authelia **per request** whether the visitor's session is valid.

## The auth_request flow

Gated vhosts carry two includes:

1. `snippets/authelia-location.conf` (server scope) defines an `internal`
   location `= /internal/authelia/authz` that proxies to
   `http://authelia:9091/api/authz/auth-request`, forwarding the original
   method/URL/IP and stripping the body.
2. `snippets/authelia-authrequest.conf` (inside `location /`) fires
   `auth_request /internal/authelia/authz;` before proxying. Authelia answers
   200 (allowed) or 401. On 401, `error_page 401 =302
   $authelia_url/?rd=<original url>` bounces the browser to the login portal,
   which redirects back after login. `$authelia_url` is an nginx variable set
   by a `map` in `00-defaults` — snippets are mounted as-is and never get
   `envsubst`, so this is how the domain reaches them. On 200, the response
   headers `Remote-User/-Groups/-Name/-Email` are copied onto the proxied
   request — apps can consume them, none currently do.

So the gate is enforced in nginx; Authelia only decides. If the Authelia
container is down, gated vhosts fail closed (5xx), everything else keeps
working.

## Configuration model

`authelia/config/configuration.yml` is **tracked** — it holds no secrets.
The domain appears in it as `{{ env "DOMAIN" }}`, which works because
compose sets `X_AUTHELIA_CONFIG_FILTERS: template`: that switches on
Authelia's Go-template filter, which runs over the file before it is parsed.
Without that variable the braces would be read as literal text and every
domain check would fail, so the two belong together. (`expand-env`, the older
`${VAR}` filter, is deprecated upstream — don't reach for it.)

The three secrets arrive as env vars from the gitignored `authelia/.env`
(template: `authelia/.env.example`), which compose maps onto Authelia's own
`AUTHELIA_*` variables. Generate each with `openssl rand -hex 32`; they are
independent, so never reuse one value for another:

- `JWT_SECRET` → `AUTHELIA_IDENTITY_VALIDATION_RESET_PASSWORD_JWT_SECRET`.
  Signs the token embedded in password-reset links. Since there is no SMTP,
  those links land in `config/notification.txt`. Rotating it only invalidates
  reset links already in flight, so it is the cheap one to change.
- `SESSION_SECRET` → `AUTHELIA_SESSION_SECRET`. Signs and encrypts the SSO
  cookie issued for `example.com` - the cookie every gated vhost's
  `auth_request` is validating. Rotating it invalidates all cookies at once,
  i.e. logs every device out and forces a fresh login.
- `STORAGE_ENCRYPTION_KEY` → `AUTHELIA_STORAGE_ENCRYPTION_KEY`. Encrypts the
  secret columns in the `authelia` MariaDB database (TOTP seeds, WebAuthn
  credentials). Set it **before first run**: the container refuses to start
  against a database written with a different key, and swapping it after the
  fact makes registered 2FA devices unreadable. To rotate deliberately, use
  `authelia storage encryption change-key`, which re-encrypts the rows
  instead of orphaning them.

Two more passwords come from the **root** `.env` rather than this stack's,
because the [data](data.md) stack has to know them too:
`AUTHELIA_DB_PASSWORD` → `AUTHELIA_STORAGE_MYSQL_PASSWORD` and
`AUTHELIA_VALKEY_PASSWORD` → `AUTHELIA_SESSION_REDIS_PASSWORD`.

Also gitignored: `users_database.yml` (accounts + argon2 hashes) and
`notification.txt`.

## Storage and sessions

Both live in the shared [data](data.md) stack; the config file names them and
compose supplies only the passwords:

- **storage** → mariadb (`storage.mysql`, which covers MariaDB too), database
  `authelia`, user `authelia`. Holds TOTP enrolments, WebAuthn credentials,
  identity-verification tokens and user preferences. Authelia creates and
  migrates its own schema on start, so a fresh database needs nothing prepared.
- **sessions** → valkey, as the ACL user `authelia` on `database_index: 1`
  (index 0 is Nextcloud's, and that user is denied `select` so it cannot reach
  index 1 at all). This is a change in behaviour, not just in location:
  sessions used to be in-memory and every `restart authelia` logged everybody
  out. Now they survive it.

If MariaDB is unreachable Authelia exits at startup rather than running
degraded, which reads exactly like "Authelia down" - every gated vhost 500s.

Key settings as configured:

- `access_control`: `default_policy: deny`, then `one_factor` for exactly the
  gated domains (`example.com`, invidious, redlib, searx, kiwix, wg
  subdomains). A domain missing here gets **denied**, not passed through —
  adding a gated vhost means touching both nginx and this list.
- `session.cookies`: one cookie for domain `example.com` — valid across all
  subdomains, which is what makes it *single* sign-on.
- `regulation`: 3 failed logins in 2 min → 5 min account ban (Authelia-level;
  the fail2ban `authelia` jail adds a network-level ban on top, reading
  `authelia.log`, which is written to disk exactly for this — with
  `keep_stdout: true` so `docker compose logs` still works).
- `notifier.filesystem`: there is no SMTP. "Emails" (TOTP registration
  confirmations, password resets) are appended to `/config/notification.txt`;
  read them with
  `docker compose --project-directory authelia exec authelia cat /config/notification.txt`.

## Two-factor

Fresh installs run `one_factor`. To upgrade: log in → register a TOTP device
(confirmation link lands in `notification.txt`) → flip the access_control
policy to `two_factor` → `./homeserver.sh restart authelia`. Do it in that
order; flipping first locks you out of registration.

## WireGuard dashboard special case

`wg.example.com` is gated **and** has its own login — deliberate layering:
Authelia keeps the dashboard's login form (and any future exploit in it) off
the open internet entirely.
