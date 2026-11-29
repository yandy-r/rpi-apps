#!/usr/bin/env bash
# Pull images and start the stack with secrets from 1Password (.env.op).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

./scripts/with-secrets.sh -- docker compose pull
./scripts/with-secrets.sh -- docker compose up -d --remove-orphans
