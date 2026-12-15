# Noop+ server

Keeps a copy of your Noop+ history on a machine of yours, makes a full backup every day, and lets AI apps read your data if you switch that on.

It's one small container: Node, SQLite, and no other dependencies.

## Start it

```sh
curl -O https://raw.githubusercontent.com/thisistoni/noop-plus/main/server/compose.yaml
docker compose up -d
docker compose logs
```

The log shows a code like `K7QM3-XWPA2`. On your iPhone, open Noop+, then **Settings**, then **Your server**, and enter the server's address and the code. It works once.

**Without Docker**, Node 24 or later is enough: `DATA=./data PORT=8080 npm start` in this folder.

**On Dokploy, Coolify or Portainer**, use this repository as the source, build the `server` folder with its Dockerfile, mount a volume at `/data`, and point a domain at port 8080.

## The address

In your home network, the machine's address is enough, for example `192.168.1.20:8080`. The app accepts plain http only there.

To reach it from anywhere, put it behind something that adds https: Caddy, Traefik, Nginx or a Cloudflare tunnel. Claude and ChatGPT on the web need this too, because they connect from outside.

| Setting | |
|---|---|
| `PUBLIC_URL` | The address from outside, like `https://noop.example.com`. Only needed if the app shows a wrong one under AI access. |
| `PORT` | 8080 unless you change it |
| `DATA` | Where everything is stored, `/data` in the container |

## Let an AI app read your data

1. In Noop+, open **Settings**, **Your server**, and switch on **Let other AI apps read my data**.
2. Copy the address, which ends in `/mcp`, and add it as a custom connector in Claude or ChatGPT. In Claude Code: `claude mcp add --transport http noop https://noop.example.com/mcp`
3. A page opens and asks for a code. In Noop+, tap **Connect an AI app** to see it.

Then ask things like *"How did my sleep change since October?"* or *"Which workouts cost me the most recovery?"*

| Tool | What it reads |
|---|---|
| `get_today` | The newest day, your normal ranges, and the strain that suits today |
| `get_days` | Every reading for single days |
| `get_trend` | Weekly or monthly averages of one reading |
| `get_workouts` | Workouts with sport, length, strain and heart rate |
| `get_heart_rate` | Heart rate by the hour for one day |
| `get_habits` | Recovery with and without alcohol, late coffee and the rest of your journal |

All of them only read. Each connected app is listed in Noop+, where you can revoke it.

## Good to know

- **Backups**: the app sends one a day on Wi-Fi. The two newest stay, and the largest, so a new phone can't push out a long history. Restore them in the app.
- **New phone**: run `docker compose exec noop-plus node server.mjs code` for a new code, link the phone, then restore a backup.
- **Security**: access to your data always needs a token, and only hashes of tokens are stored. AI apps sign in with OAuth 2.1 and PKCE, and need a code from your phone. After ten wrong codes the server waits ten minutes. The data itself isn't encrypted on disk, so treat the volume like any private file.
- **Update**: `docker compose build --pull --no-cache && docker compose up -d`
- **MCP versions**: 2026-07-28, and 2025-03-26 to 2025-11-25 for older clients.

Run the tests with `npm test`.
