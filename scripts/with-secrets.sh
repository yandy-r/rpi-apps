#!/usr/bin/env bash
# shellcheck disable=SC2016 # $VERIFY is expanded by the child bash, not here
# Run a command with the rpi-apps secrets from 1Password (YAN-2497, YAN-2507).
#
# Runs the command under `op run --env-file=.env.op`, which resolves the template's
# op:// references into the command's environment only. Nothing runs when op is
# missing (exit 3), signed out (exit 4), cannot resolve a reference (op's error),
# or resolves one to an empty value (exit 5).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMPLATE="$REPO_ROOT/.env.op"

usage() {
  cat <<'EOF'
Usage: ./scripts/with-secrets.sh [--] COMMAND [ARGS...]
       ./scripts/with-secrets.sh --check

Runs COMMAND with the op:// references in .env.op resolved by `op run`.

  op missing       exit 3, nothing runs
  op signed out    exit 4, nothing runs (unlock the 1Password app integration,
                   or set OP_SERVICE_ACCOUNT_TOKEN for unattended use, then retry)
  field empty      exit 5, nothing runs; the empty names are listed, never values
  ref unresolvable op's own error (missing vault, item or field), nothing runs

--check resolves every reference without running a command: exit 0 when all
resolve to non-empty values, 4 when signed out, 5 otherwise. Values are never
printed.
EOF
}

die() {
  local code="$1"
  shift
  echo "with-secrets: $*" >&2
  exit "$code"
}

check_only=0
case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
  --check)
    check_only=1
    shift
    ;;
  --)
    shift
    ;;
esac

((check_only || $# > 0)) || {
  usage >&2
  exit 2
}

[[ -r "$TEMPLATE" ]] || die 2 "cannot read $TEMPLATE"
command -v op >/dev/null 2>&1 ||
  die 3 "$TEMPLATE needs the 1Password CLI (op), which is not installed; see README.md § Secrets"
op whoami >/dev/null 2>&1 ||
  die 4 "op is not signed in; unlock the 1Password app (CLI integration) or set OP_SERVICE_ACCOUNT_TOKEN, then retry"

# The template's names, so the child can check each one resolved to a value.
names=()
while IFS= read -r line || [[ -n "$line" ]]; do
  [[ "$line" =~ ^([A-Z_][A-Z0-9_]*)=op:// ]] && names+=("${BASH_REMATCH[1]}")
done <"$TEMPLATE"

# Runs inside `op run`: $1 is the name count, then the names, then COMMAND.
# Refuses empty values (printing names only), then execs COMMAND, or with no
# COMMAND (--check) reports success.
VERIFY='n=$1; shift; missing=()
for ((i = 0; i < n; i++)); do [[ -n "${!1:-}" ]] || missing+=("$1"); shift; done
if ((${#missing[@]})); then
  echo "with-secrets: empty in 1Password: ${missing[*]}; set the field(s), then retry" >&2
  exit 5
fi
(($#)) || { echo "with-secrets: all $n references in .env.op resolve"; exit 0; }
exec "$@"'

if ((check_only)); then
  rc=0
  op run --env-file="$TEMPLATE" -- bash -c "$VERIFY" with-secrets "${#names[@]}" "${names[@]}" || rc=$?
  ((rc == 0 || rc == 5)) ||
    die 5 "could not resolve $TEMPLATE (missing vault, item or field? see op's error above)"
  exit "$rc"
fi
exec op run --env-file="$TEMPLATE" -- bash -c "$VERIFY" with-secrets "${#names[@]}" "${names[@]}" "$@"
