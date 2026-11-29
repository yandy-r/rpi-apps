# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is a Raspberry Pi home automation infrastructure project that manages multiple containerized services using Docker Compose. The stack includes Home Assistant, Homebridge, Zigbee2MQTT, Mosquitto MQTT broker, and Scrypted video integration.

## Architecture

### Service Organization

The project uses a single `docker-compose.yml` file to orchestrate multiple home automation services:

- **homeassistant**: Core home automation platform (host network mode, requires GPIO access)
- **homebridge**: HomeKit bridge (host network mode, requires video device access)
- **mosquitto**: MQTT message broker (host network mode)
- **zigbee2mqtt**: Zigbee device coordinator (bridge network, requires /dev/ttyACM0)
- **scrypted**: Video integration platform (host network mode, requires multiple video devices)

### Network Architecture

Services use two networking approaches:

- **Host network mode**: homeassistant, homebridge, mosquitto, scrypted (for device discovery and mDNS)
- **Bridge network (apps)**: zigbee2mqtt (for isolation)

### Device Access

Multiple services require hardware device access:

- GPIO: homeassistant (/dev/gpiomem)
- Serial: zigbee2mqtt (/dev/ttyACM0 for Zigbee coordinator)
- Video: homebridge and scrypted (multiple /dev/videoN devices for camera streaming)

## Environment Management

### Secrets (1Password)

Secrets come from **1Password** via `op://` references:

- `.env.op` (tracked) holds only `NAME=op://<vault>/<item>/<field>` lines, by default `op://EnvSecrets/RPI_APPS_SECRETS/<NAME>`. Never put literal values in it.
- `scripts/with-secrets.sh` runs a command under `op run --env-file=.env.op`. `op` missing: exit 3. Signed out: exit 4. A field empty: exit 5 (names listed, never values). A reference that does not resolve: op's error. Nothing runs on failure. `--check` resolves every reference without running a command (exit 0, 4 or 5).
- Rotating a secret means changing its 1Password value only. Field list and setup: README.md § Set Up Secrets.
- `start-apps.sh` / `stop-apps.sh` call the loader. `.envrc` adds `scripts/` to PATH and, only when `RPI_APPS_DIRENV_SECRETS=1`, exports the resolved values via `direnv_load ./scripts/with-secrets.sh -- direnv dump`.
- `.gitignore` ignores `.env`, `.env.*`, `*.env`, `*.env.*` except `.env.op` / `*.example`.
- `scripts/secrets-policy-check.sh` (CI: `.github/workflows/secrets-policy.yml`) fails on tracked env files (same patterns) other than `.env.op` / `*.example`, non-reference lines in `.env.op`, and workflow secrets other than `GITHUB_TOKEN` / `OP_SERVICE_ACCOUNT_TOKEN`.
- Agents: never run `op signin`, read secret values, or run compose on the host.

### Key Environment Variables

- `DOCKER_DIR`: Base directory for service configuration
- `DATA_DIR`: Base directory for persistent data
- `PUID/PGID`: User/group IDs for container file permissions
- `TZ`: Timezone setting
- `DOCKERLOGGING_MAXFILE/MAXSIZE`: Docker logging configuration
- `SCRYPTED_WEBHOOK_UPDATE` / `SCRYPTED_WEBHOOK_UPDATE_AUTHORIZATION`: Scrypted update webhook host and bearer token

## Common Operations

### Starting Services

```bash
# Start all services (pull + up, secrets from 1Password)
./start-apps.sh

# Start specific service
./scripts/with-secrets.sh docker compose up -d homeassistant

# View logs
./scripts/with-secrets.sh docker compose logs -f homeassistant
```

### Stopping Services

```bash
# Stop all services
./stop-apps.sh

# Stop specific service
./scripts/with-secrets.sh docker compose stop homeassistant
```

### Updating Services

```bash
# Pull latest images
./scripts/with-secrets.sh docker compose pull

# Recreate containers with new images
./scripts/with-secrets.sh docker compose up -d --force-recreate
```

### Managing Environment Variables

```bash
# Check every .env.op reference resolves (names and status only)
./scripts/with-secrets.sh --check

# Add a variable: add a field to the 1Password item, then a line to .env.op
#   NEW_KEY=op://EnvSecrets/RPI_APPS_SECRETS/NEW_KEY

# Tests and policy
bash scripts/with-secrets-test.sh
bash scripts/secrets-policy-check.sh --selftest
bash scripts/secrets-policy-check.sh
```

### Service Configuration

Service-specific configuration is stored in subdirectories under `$DOCKER_DIR/`:

- `$DOCKER_DIR/homeassistant/` - Home Assistant config
- `$DOCKER_DIR/homebridge/` - Homebridge config
- `$DOCKER_DIR/mosquitto/` - Mosquitto broker config
- `$DOCKER_DIR/zigbee2mqtt/` - Zigbee2MQTT config
- `$DOCKER_DIR/scrypted/` - Scrypted config

## Development Notes

### Adding New Services

When adding new services:

1. Add service definition to `docker-compose.yml`
2. Include standard environment variables: `TZ`, `PUID`, `PGID` (new variables go in 1Password plus a `.env.op` reference)
3. Add logging configuration using `${DOCKERLOGGING_MAXFILE}` and `${DOCKERLOGGING_MAXSIZE}`
4. Choose appropriate network mode (host vs bridge)
5. Map required devices if hardware access needed
6. Create volume mounts under `${DOCKER_DIR}/service-name`

### Hardware Considerations

This is deployed on Raspberry Pi hardware:

- Services may require ARM-compatible images
- Hardware video encoding/decoding may be limited
- GPIO and video device access requires privileged container settings
- USB device paths (like /dev/ttyACM0) may change on reboot

### Security Considerations

- Never commit env files with values; only `.env.op` (references) is tracked
- All secrets live in 1Password and load per command via `scripts/with-secrets.sh`
- Services using host network mode have full network access
- CAP_ALL is granted to some services for hardware access

## Troubleshooting

### Service Won't Start

Check logs: `./scripts/with-secrets.sh docker compose logs -f <service-name>`

Common issues:

- Device not found (USB Zigbee dongle unplugged or path changed)
- Port conflict (another service using same port)
- Permission issues (PUID/PGID mismatch with mounted volumes)
- Secrets not loaded (run `./scripts/with-secrets.sh --check`; unlock 1Password)

### Video Device Issues

- List available video devices: `ls -la /dev/video*`
- Verify device permissions allow container access
- Check that video devices are mapped correctly in docker-compose.yml
