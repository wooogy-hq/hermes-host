# hermes-host

English · [한국어](README.ko.md)

A small wrapper for running [Hermes Agent](https://github.com/NousResearch/hermes-agent) on a home server, **one container per instance** (one per purpose: personal, business, …). It carries over what [openclaw-host](https://github.com/wooogy-hq/openclaw-host) learned in production — a reproducible run script and NAS + off-site backups — onto the official Hermes image.

- Image: `nousresearch/hermes-agent:v0.23.5`, pinned by digest (`IMAGE` at the top of [bin/hermes-host](bin/hermes-host))
- Data: `~/hermes/<instance>/` → `/opt/data` in the container (the Hermes home: config, `.env`, memory, skills, session DBs)
- Container name: `hermes-<instance>`

## Why a container per instance

Hermes has profiles, but every profile in one Hermes home **shares the ChatGPT/Codex and Anthropic OAuth logins** (one `auth.json`), and the agent can read the whole home. An agent whose accounts, bot and secrets must not mix with another's — a business agent, say — needs its own home, and that is one container. If one instance dies or an upgrade breaks it, the others keep running.

Helper agents that may share an account (an analytics-only bot for the same company) can still be Hermes profiles inside that instance.

## First run (example: `business`)

On the server:

```bash
git clone https://github.com/wooogy-hq/hermes-host.git ~/hermes-host
~/hermes-host/bin/hermes-host up business
```

The gateway idles until configured. Then the interactive setup (needs a TTY):

```bash
ssh -t <server> '~/hermes-host/bin/hermes-host setup business'
```

In `setup`:

1. **Model**: `ChatGPT / Codex Subscription` (`openai-codex`) runs on a subscription, no API key. Or separately:
   ```bash
   ssh -t <server> '~/hermes-host/bin/hermes-host hermes business auth add openai-codex --type oauth --no-browser'
   ```
2. **Discord**: create a new bot for this instance only. Never reuse another instance's token. Enter it at a hidden prompt:
   ```bash
   ssh -t <server> '~/hermes-host/bin/hermes-host env business DISCORD_BOT_TOKEN'
   ```
3. **Allowed users**: Discord user IDs in `DISCORD_ALLOWED_USERS`. Left empty, everyone is denied (safe default).

Values live in `~/hermes/business/.env` and `config.yaml`. After changing them:

```bash
~/hermes-host/bin/hermes-host restart business
~/hermes-host/bin/hermes-host logs business -f
```

### Recommended safety settings (`~/hermes/business/config.yaml`)

```yaml
approvals:
  mode: smart        # an auxiliary model rates risk; unclear cases go to a human
  approvers: []      # only the requester and admins may approve, not anyone in the channel
platforms:
  discord:
    unauthorized_dm_behavior: ignore   # no pairing codes to strangers
```

Shell commands run inside this container. Only `~/hermes/<instance>` is mounted from the host and there is no docker socket, so the container is the sandbox boundary.

## Commands

```
hermes-host up <name>          create/start
hermes-host setup <name>       hermes setup (interactive)
hermes-host hermes <name> …    any hermes command (doctor, auth add …, profile list)
hermes-host env <name> KEY     set a .env value at a hidden prompt (bot tokens)
hermes-host restart <name>
hermes-host logs <name> [-f]
hermes-host down <name>        remove the container, keep the data
hermes-host upgrade <name>     recreate after changing IMAGE
hermes-host ls
```

Environment: `HERMES_ROOT` (default `~/hermes`), `HERMES_MEMORY` (default `4g`), `HERMES_IMAGE`.

## Upgrading

Pick a `vX.Y.Z` tag (not canary or rc) from [Docker Hub](https://hub.docker.com/r/nousresearch/hermes-agent/tags), set it with its digest as `IMAGE` in `bin/hermes-host`, commit, then:

```bash
~/hermes-host/bin/hermes-host upgrade business
```

Hermes releases often. Run a backup before upgrading.

## Backups

[bin/backup.sh](bin/backup.sh) snapshots every instance onto a NAS share as hard-linked snapshots (only changed files take new space) and re-takes each SQLite DB (`state.db`, …) through the online backup API so it is consistent. If `~/.config/restic/hermes.env` exists, it also pushes the snapshot encrypted to S3 with restic, and alerts on Telegram when anything fails.

```cron
45 19 * * * $HOME/hermes-host/bin/backup.sh >> $HOME/hermes-backup.log 2>&1
```

The restic env file holds `RESTIC_REPOSITORY`, `RESTIC_PASSWORD_FILE`, `AWS_*`, and optionally `TELEGRAM_BOT_TOKEN` / `ALERT_CHAT_ID`. Snapshots include each instance's `.env` and `auth.json`: keep the NAS share private, and give the backup IAM user append-only access to its own prefix.

## Don't

- `docker run --init` / `--user`: the image's s6 `/init` must be PID 1 (it reaps zombies and supervises the gateways). The uid is mapped with `HERMES_UID/GID`. `bin/hermes-host` does both.
- Mount one instance dir into two containers: the memory DBs get corrupted.
- Expose the dashboard or API server on `0.0.0.0`: they hold API keys. Use `ssh -L` if you need them.

## License

MIT
