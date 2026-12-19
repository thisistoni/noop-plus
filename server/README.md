# Noop+ server

Keeps a copy of your Noop+ history on a machine of yours, holds the full backups the app sends, and lets AI apps read your data if you switch that on.

It's one small container: Node, SQLite, and no other dependencies.

## Start it

```sh
curl -O https://raw.githubusercontent.com/thisistoni/noop-plus/main/server/compose.yaml
docker compose up -d
docker compose logs
```

The log shows a code like `K7QM3-XWPA2`. On your iPhone, open Noop+, then **Settings**, then **Your server**, and enter the server's address and the code. It works once.

**Without Docker**, Node 24.2 or later is enough: `DATA=./data PORT=8080 npm start` in this folder.

**On Dokploy, Coolify or Portainer**, use this repository as the source, build the `server` folder with its Dockerfile, mount a volume at `/data`, and point a domain at port 8080. Don't publish the port as well: the domain reaches the container without it.

## The address

In your home network, the machine's address is enough, for example `192.168.1.20:8080`. The app accepts plain http only there.

To reach it from anywhere, put it behind something that adds https: Caddy, Traefik, Nginx or a Cloudflare tunnel. Claude and ChatGPT on the web need this too, because they connect from outside.

Then delete the line `ports: ["8080:8080"]` in `compose.yaml`, or make it `"127.0.0.1:8080:8080"` if the proxy runs on the same machine outside Docker. Docker opens that port past firewalls like ufw, so otherwise anyone can skip the proxy: talk to the server over plain http, and make up the address the proxy would pass on, which gets around the limit on wrong codes.

| Setting | |
|---|---|
| `PUBLIC_URL` | The address from outside, like `https://noop.example.com`. Only needed if the app shows a wrong one under AI access. |
| `TRUST_PROXY` | What stands in front of the server, see below |
| `PORT` | 8080 unless you change it |
| `DATA` | Where everything is stored, `/data` in the container |
| `WEBHOOK_URL`, `WEBHOOK_SECRET` | Tell another service when a day is ready, see below |

The server limits wrong codes per visitor. Behind a proxy or a tunnel it needs `TRUST_PROXY` to tell visitors apart:

| How people reach the server | `TRUST_PROXY` |
|---|---|
| Directly, in your home network or over a VPN | leave it out |
| Through Caddy, Traefik or Nginx (also on Dokploy and Coolify), with or without Cloudflare's normal proxy before it | `1` |
| Through a Cloudflare tunnel, with or without Caddy, Traefik or Nginx after it | `cloudflare-tunnel` |

Everything works without it, but then all visitors count as one, and a stranger's wrong codes can make you wait ten minutes too. Both settings trust what the proxy or tunnel says, so use them only when it is the only way in from outside, with the server's port closed as above. Otherwise people could make up an address and get around the limit per visitor. The limit of 50 wrong tries for each code holds either way.

## Let an AI app read your data

First, in Noop+, open **Settings**, **Your server**, and switch on **Let other AI apps read my data**. Copy the address shown there. It ends in `/mcp`, like `https://noop.example.com/mcp`. Claude and ChatGPT reach it from the internet, so it has to be the https address, not the one from your home network.

When the AI app connects, a Noop+ page opens in your browser. It shows a word. Noop+ on your iPhone shows the same request with the same word: check it and tap **Approve**. The page moves on by itself. With an older Noop+, tap **Type a code instead** on the page, then **Connect an AI app** in Noop+ for the code.

**Claude** (web, desktop and phone, every plan; the free plan allows one): open [Customize, Connectors](https://claude.ai/customize/connectors), choose **Add**, then **Add custom connector**. Paste the address, click **Continue**, keep the sign-in settings Claude picks, click **Add**, then **Connect**. On Team and Enterprise, an Owner adds it under Organization settings, Connectors.

**Claude Code**: `claude mcp add --transport http noop https://noop.example.com/mcp`, then start `claude`, type `/mcp`, pick **noop** and sign in. Add `--scope user` to have it in every project.

**ChatGPT** (on the web): open [ChatGPT Plugins](https://chatgpt.com/plugins), choose the plus button, then **Add custom MCP server**. Enter a name and the address, choose **OAuth** for authentication, confirm the warning and choose **Create as a plugin**. Then type `@` and its name in a chat to use it.

**Cursor**: add this to `~/.cursor/mcp.json` (or `.cursor/mcp.json` in a project), then sign in when Cursor asks:

```json
{ "mcpServers": { "noop": { "url": "https://noop.example.com/mcp" } } }
```

Then ask things like *"How did my sleep change since October?"*, *"What does coffee do to my sleep?"* or *"How hard was yesterday’s run?"*

| Tool | What it reads |
|---|---|
| `get_today` | Today and yesterday with every reading, your normal ranges, the strain that suits today, tonight’s sleep need, and how fresh the data is |
| `get_days` | Every reading of single days (up to 92), with naps, logs and your answers; `fields` keeps it short |
| `compare_periods` | Up to eight readings side by side in up to four periods: average, median, lowest, highest, days |
| `get_trend` | One reading by day, week or month |
| `get_habit_effect` | A reading with and without a habit or log, always with the number of days, and whether that’s enough to say anything |
| `list_workouts` | Workouts, newest first, with `sport`, `limit` and `offset` |
| `get_heart_rate` | Heart rate minute by minute through a workout, or by the hour for a day |
| `list_options` | The names of readings (with units), sports and habits |

All of them only read. Every answer tells the AI how many days ago the phone last synced, the time zone, and what the phone hasn’t sent yet. Each connected app is listed in Noop+ with where it returns to, when it was added and when it last read; connecting the same app again replaces the older entry. Switching AI access off ends every connection.

## Tell another service when a day is ready

For Home Assistant, n8n or a script of yours that should react in the morning. Set two variables, and only there: nothing in the app or from an AI app can make the server call an address.

```sh
WEBHOOK_URL=http://192.168.1.20:8123/api/webhook/noop-morning
WEBHOOK_SECRET=whsec_...      # make one with: echo whsec_$(openssl rand -base64 32)
```

Use the machine's address or a name Docker knows, since `.local` names don't resolve inside a container. Plain http works only for addresses in your own network or VPN; anything else needs https. Without a secret, or with a short one, the log says so and nothing is sent.

When a synced day first has a recovery or sleep score, and it's today or yesterday, the server sends `day.ready`. When one of those two scores changes later, it sends `day.changed`. A first sync and a restored history send nothing, and syncs in quick succession are merged into one.

```json
{ "event": "day.ready", "id": "msg_…", "time": "2026-12-17T06:42:10.512Z", "date": "2026-12-17", "recovery": 71, "sleep_score": 84 }
```

Only the two scores travel, with the names the AI tools use: enough to set a light or send a message, while the night's details stay on your server. Strain isn't in it, because in the morning the day has only begun.

It's signed like [Standard Webhooks](https://www.standardwebhooks.com): the headers `webhook-id`, `webhook-timestamp` and `webhook-signature`, so their libraries can check it with the same secret. The server sends it after it has answered the phone, waits ten seconds at most, follows no redirects, and tries again after 1, 5 and 30 minutes, then 2 and 6 hours, even after a restart. Then it gives up with one line in the log, which names only the host. An answer like 401 or 410 won't change by itself, so it gives up on those at once; 408 and 429 are tried again. Only the newest scores of a day go out: an older event never arrives after a newer one.

## Good to know

- **Backups**: the app sends a full one when it syncs on Wi-Fi and the newest here is more than a day old. The two newest stay, and the largest, so a new phone can't push out a long history. Restore them in the app.
- **New phone**: run `docker compose exec noop-plus node server.mjs code` for a new code, link the phone, then restore a backup.
- **Security**: access to your data always needs a token, and only hashes of tokens are stored. AI apps sign in with OAuth 2.1 and PKCE, and need a yes or a code from your phone. Ten wrong codes from one address wait ten minutes, and a code is replaced after 50 wrong guesses in all. A new code from the app starts afresh, so a stranger can't lock you out. Apps that describe themselves at an https address (Client ID Metadata Documents) are read from public addresses only; registration still works for the others. Such an app may prove itself at the token step with PKCE alone or, as ChatGPT prefers, with a note signed by a key it publishes (`private_key_jwt`, RS256 or ES256); a note is checked against those keys and works once. Apps that want a client secret are turned away. Each app may make 120 requests a minute. The data itself isn't encrypted on disk, so treat the volume like any private file.
- **Update**: `docker compose build --pull --no-cache && docker compose up -d`
- **MCP versions**: 2026-07-28, and 2025-03-26 to 2025-11-25 for older clients.
- **Claude from outside**: if a firewall stands in front, let in [Anthropic’s addresses](https://platform.claude.com/docs/en/api/ip-addresses).

Run the tests with `npm test`.

## What the phone sends

For whoever works on the app. `POST /api/sync` with the phone's token takes `{ "put": [{ "kind", "id", "data" }], "drop": [{ "kind", "id" }] }`. Kinds are `day` (id `2026-12-15`), `workout`, `note` (id a date) and `profile` (id `me`). A record replaces the one with the same kind and id. Leave out what wasn't measured rather than sending 0 or null. Fields the server doesn't know are kept as they are, and an older server keeps the new fields too, so nothing breaks either way.

Times are the phone's clock time, `yyyy-MM-dd'T'HH:mm`, read in the time zone from the profile; adding the offset (`2026-12-15T18:00+01:00`) is fine too.

What the app sends today stays as it is. These fields are new and optional; tools say "not sent yet" until a phone sends them for the first time:

| Where | Field | What |
|---|---|---|
| `profile` | `tz` | IANA time zone, like `Europe/Vienna` (`TimeZone.current.identifier`) |
| `profile` | `sleep_tonight` | `{ "need_min": 480, "debt_min": 35, "bed_by": "22:40" }`: tonight’s need, the debt owed now, and when to be in bed |
| `day` | `naps` | `[{ "start": "2026-12-15T14:10", "end": "2026-12-15T14:35", "asleep_min": 22 }]`: sleep other than the main night that ended that day. `[]` when there was none |
| `day` | `sleep_need_min`, `sleep_debt_min` | What the main night needed, and the debt going into it, in minutes |
| `day` | `stress` | Average stress through the day, 0 to 3, one decimal |
| `day` | `unrecorded_min` | Minutes of that day the strap recorded nothing (taken off, out of reach) |
| `day` | `logs` | `[{ "at": "2026-12-15T15:20", "what": "Coffee" }]`: every log entry on that calendar day, with its tag as the app shows it. `[]` when there was none |
| `workout` | `heart_by_minute` | Average bpm for each minute from `start`, as whole numbers; `0` for a minute without a reading. 90 minutes is 90 numbers |

The existing fields: `day` has `date`, `recovery`, `sleep_score`, `strain`, `asleep_min`, `deep_min`, `rem_min`, `light_min`, `efficiency_pct`, `fell_asleep` and `woke_up` (`HH:mm`), `hrv_ms`, `resting_bpm`, `breathing`, `skin_temp_diff_c`, `spo2_pct`, `steps` and `heart_by_hour` (24 numbers, 0 for none). `workout` has `start`, `sport`, `minutes`, `strain`, `average_bpm`, `highest_bpm`, `distance_m`, `energy_kcal`. `note` has `date`, `yes` and `no` (habit names). `profile` has `person`, `normal` and `strain_target`.

## Approving a sign-in in the app

All with the phone's token. Nothing changes for an app that doesn't use them: the typed code keeps working.

- `GET /api/asks`, and `asks` in `GET /api/state`: sign-ins waiting for an answer, newest first: `{ "id", "name", "host", "kind", "from", "word", "created", "expires" }`. `kind` is `web`, `computer` (the app returns to an address on that computer, like Claude Code) or `app` (an app’s own scheme, like `cursor://`). `from` is the site that describes the app, or null. Show the name, the host and the word, and ask the person to check that the browser shows the same word. They run out after ten minutes.
- `POST /api/asks/{id}` with `{ "approve": true }` or `{ "approve": false }`. 404 when it has run out or was answered. The browser page moves on within three seconds.
- `apps` in `GET /api/state` now also has `host` and `created` next to `id`, `name` and `used` (seconds since 1970).
