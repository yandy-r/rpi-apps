#!/usr/bin/env bash
# shellcheck disable=SC2016 # the stub's $ expressions are meant for the child shell
# Tests for scripts/with-secrets.sh (YAN-2497). A stub `op` on PATH stands in for the
# 1Password CLI, so no real op, account or secret is ever used.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
LOADER="$HERE/with-secrets.sh"
TEMPLATE="$REPO/.env.op"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FAILURES=0

mkdir -p "$TMP/bin-op" "$TMP/bin-none"
# Stub: `op whoami` succeeds unless OP_STUB_SIGNED_OUT=1. `op run --env-file=F -- cmd`
# records its arguments, then runs cmd with STUB_RESOLVED=1 and every NAME=op://
# line of F set to "stub-NAME", as if the references resolved. OP_STUB_EMPTY=NAME
# resolves that one to an empty value; OP_STUB_UNRESOLVED=1 fails like a missing
# item (op exits 1 before running cmd).
cat >"$TMP/bin-op/op" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  whoami) [[ "${OP_STUB_SIGNED_OUT:-0}" != 1 ]] ;;
  run)
    shift
    printf '%s\n' "$@" >"$OP_STUB_LOG"
    [[ "${OP_STUB_UNRESOLVED:-0}" != 1 ]] || {
      echo '[ERROR] "RPI_APPS_SECRETS" isn'"'"'t an item in the "EnvSecrets" vault.' >&2
      exit 1
    }
    file="${1#--env-file=}"
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ "$line" =~ ^([A-Z_][A-Z0-9_]*)=op:// ]] || continue
      name="${BASH_REMATCH[1]}"
      if [[ "$name" == "${OP_STUB_EMPTY:-}" ]]; then export "$name="; else export "$name=stub-$name"; fi
    done <"$file"
    while (($#)) && [[ "$1" != -- ]]; do shift; done
    shift
    STUB_RESOLVED=1 exec "$@"
    ;;
  *) exit 64 ;;
esac
EOF
chmod +x "$TMP/bin-op/op"
# PATH without op: only the tools the loader and the test commands need.
for tool in bash env printf cat dirname head; do
  ln -s "$(command -v "$tool")" "$TMP/bin-none/$tool"
done
export OP_STUB_LOG="$TMP/op.log"

# expect <name> <want-exit> <needle> <PATH> <OP_STUB_SIGNED_OUT> -- loader args...
# OP_STUB_EMPTY / OP_STUB_UNRESOLVED pass through from the caller's environment.
# Every case also fails if the output shows SHOULD-NOT-RUN or a stub value.
expect() {
  local name="$1" want="$2" needle="$3" path="$4" signed_out="$5" out rc=0
  shift 5
  [[ "$1" == -- ]] && shift
  rm -f "$OP_STUB_LOG"
  out="$(PATH="$path" OP_STUB_SIGNED_OUT="$signed_out" "$TMP/bin-none/bash" "$LOADER" "$@" 2>&1)" || rc=$?
  if [[ "$rc" != "$want" ]] || [[ "$out" != *"$needle"* ]] ||
    [[ "$out" == *SHOULD-NOT-RUN* ]] || [[ "$out" == *stub-* && "$needle" != *stub-* ]]; then
    echo "FAIL: $name (exit $rc, want $want, needle '$needle')" >&2
    echo "$out" >&2
    FAILURES=$((FAILURES + 1))
  else
    echo "ok: $name"
  fi
}

WITH_OP="$TMP/bin-op:$TMP/bin-none"
NO_OP="$TMP/bin-none"
SHOW='printf "resolved=%s args=%s\n" "${STUB_RESOLVED:-0}" "$*"'

expect 'refs run through op run' 0 'resolved=1 args=x' "$WITH_OP" 0 -- bash -c "$SHOW" _ x
if [[ "$(head -n1 "$OP_STUB_LOG" 2>/dev/null)" != "--env-file=$TEMPLATE" ]]; then
  echo "FAIL: op run did not get --env-file=$TEMPLATE" >&2
  FAILURES=$((FAILURES + 1))
fi
expect 'command sees the resolved values' 0 'tz=stub-TZ' "$WITH_OP" 0 -- bash -c 'printf "tz=%s\n" "$TZ"'
expect 'command exit code passes through' 7 '' "$WITH_OP" 0 -- bash -c 'exit 7'

expect 'op missing fails fast' 3 'not installed' "$NO_OP" 0 -- bash -c 'echo SHOULD-NOT-RUN'
expect 'op signed out fails fast' 4 'not signed in' "$WITH_OP" 1 -- bash -c 'echo SHOULD-NOT-RUN'
OP_STUB_EMPTY=SCRYPTED_WEBHOOK_UPDATE_AUTHORIZATION \
  expect 'empty field fails, names it, runs nothing' 5 'empty in 1Password: SCRYPTED_WEBHOOK_UPDATE_AUTHORIZATION' \
  "$WITH_OP" 0 -- bash -c 'echo SHOULD-NOT-RUN'
OP_STUB_UNRESOLVED=1 \
  expect 'unresolvable reference runs nothing' 1 'isn'"'"'t an item' "$WITH_OP" 0 -- bash -c 'echo SHOULD-NOT-RUN'

expect '--check resolves every reference' 0 "all $(grep -c '^[A-Z_][A-Z0-9_]*=op://' "$TEMPLATE") references" "$WITH_OP" 0 -- --check
expect '--check signed out' 4 'not signed in' "$WITH_OP" 1 -- --check
OP_STUB_EMPTY=TZ expect '--check empty field' 5 'empty in 1Password: TZ' "$WITH_OP" 0 -- --check
OP_STUB_UNRESOLVED=1 expect '--check unresolvable reference' 5 'could not resolve' "$WITH_OP" 0 -- --check
expect 'no command is a usage error' 2 'Usage:' "$WITH_OP" 0 --

if ((FAILURES > 0)); then
  echo "with-secrets tests: $FAILURES failure(s)" >&2
  exit 1
fi
echo 'with-secrets tests passed.'
