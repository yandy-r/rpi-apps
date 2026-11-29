# Raspberry Pi Home Automation Stack

A Docker Compose-based home automation infrastructure for Raspberry Pi, featuring Home Assistant, Homebridge, and Zigbee2MQTT.

## Features

- **Home Assistant**: Complete home automation platform with GPIO support
- **Homebridge**: Apple HomeKit integration for non-HomeKit devices
- **Zigbee2MQTT**: Direct Zigbee device control without proprietary hubs
- **Mosquitto**: Reliable MQTT message broker
- **Scrypted**: Advanced video integration and NVR capabilities
- **1Password Secrets**: Environment values resolved at run time from 1Password (`op://` references); nothing secret is committed

## Prerequisites

### Hardware

- Raspberry Pi (tested on Pi 4/5)
- Zigbee USB adapter (connected as /dev/ttyACM0)
- (Optional) USB cameras or network cameras for video features

### Software

- Docker and Docker Compose v2+
- [1Password CLI](https://developer.1password.com/docs/cli/get-started/) (`op`) for secrets
- [direnv](https://direnv.net/) (optional, for automatic environment loading)

## Quick Start

### 1. Install Dependencies

```bash
# Install Docker
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker $USER

# Install the 1Password CLI (op): see
# https://developer.1password.com/docs/cli/get-started/
op --version

# Install direnv (optional but recommended)
sudo apt install direnv
echo 'eval "$(direnv hook bash)"' >> ~/.bashrc
```

### 2. Clone and Configure

```bash
git clone <repository-url>
cd rpi-apps

# Allow direnv to load environment
direnv allow
```

### 3. Set Up Secrets (1Password)

All values `docker-compose.yml` interpolates live in 1Password. The tracked
[`.env.op`](.env.op) holds only `NAME=op://<vault>/<item>/<field>` references,
by default `op://EnvSecrets/RPI_APPS_SECRETS/<NAME>`. To rotate a value, change
it in 1Password; the next `start-apps.sh` (or any loader command) picks it up.

| Field | Used by | Notes |
| --- | --- | --- |
| `DOCKER_DIR` | all services | Base directory for service config |
| `DATA_DIR` | scrypted | Base directory for data (`nvr`) |
| `PUID`, `PGID` | all services | `id -u` / `id -g` of the owning user |
| `TZ` | all services | For example `Etc/UTC` |
| `DOCKERLOGGING_MAXFILE`, `DOCKERLOGGING_MAXSIZE` | logging | For example `3` and `10m` |
| `SCRYPTED_WEBHOOK_UPDATE` | scrypted | Host only; compose adds `http://` and `:10444/v1/update` |
| `SCRYPTED_WEBHOOK_UPDATE_AUTHORIZATION` | scrypted | Secret. Token only; compose adds `Bearer ` |

1. Create the item `RPI_APPS_SECRETS` in the `EnvSecrets` vault with one
   field per row above. Enter values in the 1Password app, or create the
   non-secret fields with the CLI and add the token in the app, so it never
   lands in shell history:

   ```bash
   op item create --vault EnvSecrets --category "Secure Note" --title RPI_APPS_SECRETS \
     "DOCKER_DIR[text]=/path/to/docker" "DATA_DIR[text]=/path/to/data" \
     "PUID[text]=$(id -u)" "PGID[text]=$(id -g)" "TZ[text]=Etc/UTC" \
     "DOCKERLOGGING_MAXFILE[text]=3" "DOCKERLOGGING_MAXSIZE[text]=10m" \
     "SCRYPTED_WEBHOOK_UPDATE[text]=<host>"
   # then add SCRYPTED_WEBHOOK_UPDATE_AUTHORIZATION as a password field in the app
   ```

   To use another vault or item, edit the references in `.env.op`.
2. Sign `op` in on the host: turn on the 1Password app's CLI integration, or,
   for unattended use, export `OP_SERVICE_ACCOUNT_TOKEN` for a service account
   that can read the vault.
3. Check it: `./scripts/with-secrets.sh --check`. It resolves every reference
   and prints only names and status, never values.

`scripts/with-secrets.sh` runs a command under
`op run --env-file=.env.op`, so values exist only in that command's
environment. Nothing runs if `op` is missing (exit 3), signed out (exit 4),
cannot resolve a reference (op's error; exit 5 with `--check`), or a field is
empty (exit 5, the empty names are listed).

To add a variable: add a field to the item, then a line to `.env.op`:
`NEW_KEY=op://EnvSecrets/RPI_APPS_SECRETS/NEW_KEY`.

**Important**: Never commit env files with values. `.gitignore` ignores
`.env`, `.env.*`, `*.env` and `*.env.*` (so `.env.local`, `.env.bak`,
`.env.keys`, ...), except `.env.op` and `*.example`, and CI runs
`scripts/secrets-policy-check.sh`.

### 4. Create Configuration Directories

`DOCKER_DIR` and `DATA_DIR` come from 1Password, so run this under the loader
(single quotes: the variables expand inside the child shell, not yours):

```bash
# Create directories for service configurations
./scripts/with-secrets.sh bash -c '
  mkdir -p "$DOCKER_DIR"/{homeassistant,homebridge,mosquitto,zigbee2mqtt,scrypted}
  mkdir -p "$DOCKER_DIR"/mosquitto/{config,log,data}
  mkdir -p "$DATA_DIR"/nvr
'
```

### 5. Start Services

```bash
# Pull images and start all services (secrets from 1Password)
./start-apps.sh

# Stop all services
./stop-apps.sh

# Any other compose command that interpolates the file
./scripts/with-secrets.sh docker compose ps
./scripts/with-secrets.sh docker compose logs -f
```

To use plain `docker compose` in an interactive shell, set
`RPI_APPS_DIRENV_SECRETS=1` before `direnv allow`; `.envrc` then exports the
resolved values into that shell through the same loader.

Commands below that use `$DOCKER_DIR` or `$DATA_DIR` (such as the backups)
need those values too: run them under the loader with `bash -c '...'`, as in
step 4, or use the direnv opt-in.

## Secrets

See [Set Up Secrets](#3-set-up-secrets-1password). Run the loader and policy
tests locally with:

```bash
bash scripts/with-secrets-test.sh
bash scripts/secrets-policy-check.sh --selftest
bash scripts/secrets-policy-check.sh
```

## Service Access

### Local Access

- **Home Assistant**: <http://raspberry-pi-ip:8123>
- **Homebridge**: <http://raspberry-pi-ip:8581>
- **Zigbee2MQTT**: <http://raspberry-pi-ip:8080>
- **Scrypted**: <https://raspberry-pi-ip:10443>

## Configuration

### Service-Specific Configuration

Each service stores its configuration in `$DOCKER_DIR/<service-name>/`:

- **homeassistant**: Edit `configuration.yaml` for automations, integrations
- **homebridge**: Configure via web UI or edit `config.json`
- **zigbee2mqtt**: Edit `configuration.yaml` for Zigbee devices
- **mosquitto**: Edit `mosquitto.conf` for MQTT broker settings

### Adding/Removing Services

Edit `docker-compose.yml` to add or comment out services:

```bash
# Edit the compose file
vim docker-compose.yml

# Recreate containers
./scripts/with-secrets.sh docker compose up -d
```

## Common Operations

### Update All Services

```bash
# Pull latest images
./scripts/with-secrets.sh docker compose pull

# Recreate containers with new images
./scripts/with-secrets.sh docker compose up -d --force-recreate
```

### Restart a Service

```bash
# Restart single service
./scripts/with-secrets.sh docker compose restart homeassistant

# View service logs
./scripts/with-secrets.sh docker compose logs -f homeassistant
```

### Backup Configuration

```bash
# Backup all service configurations
tar -czf backup-$(date +%Y%m%d).tar.gz $DOCKER_DIR

# Backup including data
tar -czf full-backup-$(date +%Y%m%d).tar.gz $DOCKER_DIR $DATA_DIR
```

### View Service Logs

```bash
# All services
./scripts/with-secrets.sh docker compose logs -f

# Specific service
./scripts/with-secrets.sh docker compose logs -f homeassistant

# Last 100 lines
./scripts/with-secrets.sh docker compose logs --tail=100 homeassistant
```

## Troubleshooting

### Service Won't Start

```bash
# Check logs for errors
./scripts/with-secrets.sh docker compose logs <service-name>

# Verify 1Password is reachable and every reference resolves
./scripts/with-secrets.sh --check

# If using the direnv opt-in, reload
direnv allow
```

### Zigbee Coordinator Not Found

```bash
# List USB devices
ls -la /dev/ttyACM*

# Check device permissions
sudo usermod -aG dialout $USER

# Update device path in docker-compose.yml if needed
```

### Permission Issues

```bash
# Check PUID/PGID match your user
id

# Update the PUID / PGID fields of the 1Password item if needed
op item edit RPI_APPS_SECRETS --vault EnvSecrets "PUID=$(id -u)" "PGID=$(id -g)"
```

## Project Structure

```
rpi-apps/
├── docker-compose.yml    # Service definitions
├── .env.op              # 1Password op:// references (no values)
├── .envrc               # Direnv configuration
├── start-apps.sh        # Pull + up, with secrets
├── stop-apps.sh         # Down, with secrets
├── scripts/
│   ├── with-secrets.sh          # 1Password loader (op run)
│   ├── with-secrets-test.sh     # Loader tests (stub op)
│   └── secrets-policy-check.sh  # CI policy check (--selftest for its tests)
└── CLAUDE.md            # AI assistant documentation
```

## Security Considerations

- Secrets live in 1Password and are resolved per command with `op run`
- Services run with specified PUID/PGID for file permissions
- Env files other than `.env.op` / `*.example` are gitignored, and CI fails on tracked env files, literal values in `.env.op`, or GitHub secrets other than the two allowed

## Hardware Notes

- This project is designed for Raspberry Pi ARM architecture
- Some services require specific hardware device access (GPIO, USB, video)
- Video encoding/decoding capabilities depend on Pi model
- USB device paths may change between reboots - verify before troubleshooting

## Contributing

When adding new services:

1. Use standard environment variables (TZ, PUID, PGID)
2. Add logging configuration for consistency
3. Document hardware requirements if applicable
4. Choose appropriate network mode (host vs bridge)

## License

[Specify your license here]

## Acknowledgments

- [Home Assistant](https://www.home-assistant.io/)
- [Homebridge](https://homebridge.io/)
- [Zigbee2MQTT](https://www.zigbee2mqtt.io/)
- [Scrypted](https://www.scrypted.app/)
- [1Password CLI](https://developer.1password.com/docs/cli/)
