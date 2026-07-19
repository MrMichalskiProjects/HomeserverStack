# lavalink

Standalone audio node for Discord bots — the bot process (running anywhere)
offloads voice streaming to this server. **No web UI**: `lavalink.example.com`
serves only the REST API + websocket, so a browser shows nothing useful.

## Connecting a bot

Two equivalent endpoints; auth is the `LAVALINK_SERVER_PASSWORD` from the
gitignored `lavalink/.env` (the env var overrides whatever `application.yml`
would say):

- Internet: host `lavalink.example.com`, port `443`, secure/SSL **on** —
  nginx terminates TLS and proxies to 2333. The session is a long-lived
  websocket (`/v4/websocket`); Lavalink's 60-second stats frames keep it
  alive through the proxy's idle timeouts.
- LAN: `192.168.1.100:2333`, insecure.

## The YouTube plugin (the moving part)

Since Lavalink v4 the built-in YouTube source is deprecated
(`sources.youtube: false`) and playback comes from the **youtube-source
plugin**, declared as a Maven dependency in `application.yml`:

```yaml
- dependency: 'dev.lavalink.youtube:youtube-plugin:1.13.3'
```

Lavalink downloads the jar at startup into the `plugins` named volume (so
restarts don't re-download). This version chases YouTube's changes, and a
too-old plugin is the usual cause of broken playback — if startup logs a
dependency-resolve error or YT tracks fail, bump the version to the latest
from <https://github.com/lavalink-devs/youtube-source/releases> and restart.
Enabled built-in sources: bandcamp, soundcloud, twitch, vimeo, http.

## Resource cap

`_JAVA_OPTIONS: -Xmx1G` caps the JVM heap — the box has 11 G shared by
everything, and an uncapped JVM happily grows. If audio stutters under many
simultaneous players, this is the knob.

State: none worth backing up (the plugins volume re-downloads itself);
`application.yml` is tracked, mounted read-only.
