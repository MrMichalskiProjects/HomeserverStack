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
   https://auth.example.com/?rd=<original url>` bounces the browser to the
   login portal, which redirects back after login. On 200, the response
   headers `Remote-User/-Groups/-Name/-Email` are copied onto the proxied
   request — apps can consume them, none currently do.

So the gate is enforced in nginx; Authelia only decides. If the Authelia
container is down, gated vhosts fail closed (5xx), everything else keeps
working.

## Configuration model

`authelia/config/configuration.yml` is **tracked** — it holds no secrets.
The three secrets (reset-password JWT, session, storage encryption) arrive as
env vars from the gitignored `authelia/.env` via compose. Also gitignored:
`users_database.yml` (accounts + argon2 hashes), `db.sqlite3` (sessions,
TOTP devices — lands in the bind-mounted config dir; back the dir up),
`notification.txt`.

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
