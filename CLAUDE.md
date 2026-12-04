# CLAUDE.md

Agent rules and gotchas for this repository. For setup, the 1Password field
list, service URLs, everyday commands, backups and troubleshooting, see
[README.md](README.md); this file does not repeat them.

## Project Overview

Docker Compose stack for a Raspberry Pi: Home Assistant, Homebridge,
Zigbee2MQTT, Mosquitto and Scrypted, all in one `docker-compose.yml`.

## Secrets (1Password)

Secrets come from **1Password** via `op://` references:

- `.env.op` (tracked) holds only `NAME=op://<vault>/<item>/<field>` lines, by default `op://EnvSecrets/RPI_APPS_SECRETS/<NAME>`. Never put literal values in it.
- `scripts/with-secrets.sh` runs a command under `op run --env-file=.env.op`. Nothing runs if `op` is missing or signed out, or a reference does not resolve or is empty; empty names are listed, never values. `--check` resolves every reference without running a command. Exit codes: `./scripts/with-secrets.sh --help`.
- Rotating a secret means changing its 1Password value only. Field list and setup: README.md § Set Up Secrets.
- `start-apps.sh` / `stop-apps.sh` call the loader. Run every other compose command as `./scripts/with-secrets.sh docker compose ...`.
- Anything else that reads `$DOCKER_DIR` / `$DATA_DIR` (directory setup, backups) also runs under the loader, in single quotes so the child shell expands them: `./scripts/with-secrets.sh bash -c '...'`. Outside the loader those variables are empty.
- `.gitignore` ignores `.env`, `.env.*`, `*.env`, `*.env.*` except `.env.op` / `*.example`.
- `scripts/secrets-policy-check.sh` (CI: `.github/workflows/secrets-policy.yml`) fails on tracked env files (same patterns) other than `.env.op` / `*.example`, non-reference lines in `.env.op`, and workflow secrets other than `GITHUB_TOKEN` / `OP_SERVICE_ACCOUNT_TOKEN`.
- Agents: never run `op signin`, read secret values, or run compose on the host.

Tests and policy (CI runs these plus shellcheck):

```bash
bash scripts/with-secrets-test.sh
bash scripts/secrets-policy-check.sh --selftest
bash scripts/secrets-policy-check.sh
```

## Compose Gotchas

- **Networking**: homeassistant, homebridge, mosquitto and scrypted use `network_mode: host` (device discovery, mDNS). zigbee2mqtt alone is on the `apps` bridge network and publishes `8080`.
- **Capabilities, not privileged**: every service sets `cap_add: [ALL]`. None uses `privileged: true`, so hardware is reachable only through explicit `devices:` entries. When a service needs a new device, map it there; do not switch to `privileged`.
- **Devices**: homeassistant maps `/dev/gpiomem`; zigbee2mqtt maps `/dev/ttyACM0` (the path can change on reboot or replug); homebridge and scrypted share the `x-video-devices` anchor (`/dev/videoN`).
- **Shared anchors**: logging comes from `x-logging` (`${DOCKERLOGGING_MAXFILE}` / `${DOCKERLOGGING_MAXSIZE}`); reuse it and `x-video-devices` instead of copying blocks.
- **ARM**: images must have an arm64 build.

## Adding New Services

1. Add the service to `docker-compose.yml`.
2. Include `TZ`, `PUID`, `PGID`. A new variable needs a 1Password field plus a `.env.op` reference, and a row in the README field table.
3. Use `logging: *logging`.
4. Choose host vs bridge network (see above).
5. Map required devices under `devices:`.
6. Mount config under `${DOCKER_DIR}/<service-name>`.
