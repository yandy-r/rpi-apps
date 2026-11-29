#!/usr/bin/env bash
# Stop the stack. Compose still interpolates the file, so secrets load here too.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

./scripts/with-secrets.sh -- docker compose down --remove-orphans
