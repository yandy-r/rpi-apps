#!/usr/bin/env bash
# shellcheck disable=SC2016 # fixtures hold literal ${{ }} and $vars on purpose
# Secrets policy guard (YAN-2497): local secrets come from 1Password (op://).
# Fails when, in tracked files:
#   1. an env file (.env, .env.*, *.env, *.env.*) is tracked, other than the
#      .env.op template and *.example;
#   2. a .env.op line is anything but a comment, a blank line, or
#      NAME=op://<vault>/<item>/<field> (no literal values, no duplicate names);
#   3. a workflow or action reads a GitHub secret other than GITHUB_TOKEN and
#      OP_SERVICE_ACCOUNT_TOKEN (every other credential comes from 1Password).
# Exits 1 on a policy failure and 2 when the check cannot run.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

usage() {
  cat <<'EOF'
Usage: ./scripts/secrets-policy-check.sh [--selftest]

Checks the tracked files of this repository against the 1Password secrets
policy. See README.md § Secrets. --selftest runs the check against scratch
repositories.
EOF
}

check_tree() (
  local repo="$1" failures=0 hits line lineno name expr use loc
  cd "$repo"
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || {
    echo "error: $repo is not a git work tree" >&2
    exit 2
  }
  fail() {
    echo "FAIL $*"
    failures=$((failures + 1))
  }
  tracked_grep() { # git grep args -> matches; exits 2 on a git error, not "no match"
    local out rc=0
    out="$(git grep "$@")" || rc=$?
    ((rc <= 1)) || {
      echo "error: git grep failed ($rc)" >&2
      exit 2
    }
    printf '%s' "$out"
  }

  # 1. Tracked env files. -z gives raw, NUL-delimited paths, so names are not quoted.
  while IFS= read -r -d '' line; do
    [[ "$line" =~ (^|/)[^/]*\.env(\.[^/]*)?$ ]] || continue
    [[ "$line" == .env.op || "$line" == *.example ]] && continue
    fail "tracked env or key file: $line"
  done < <(git ls-files -z)

  # 2. The reference template holds op:// references only.
  if git ls-files --error-unmatch .env.op >/dev/null 2>&1; then
    declare -A seen=()
    lineno=0
    while IFS= read -r line || [[ -n "$line" ]]; do
      lineno=$((lineno + 1))
      [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && continue
      if [[ "$line" =~ ^([A-Z_][A-Z0-9_]*)=op://[^/[:space:]]+/[^/[:space:]]+/[^[:space:]]+$ ]]; then
        name="${BASH_REMATCH[1]}"
        [[ -z "${seen[$name]:-}" ]] || fail ".env.op:$lineno $name is listed twice"
        seen[$name]=1
      elif [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)= ]]; then
        # Print only the name: the value might be a pasted secret.
        fail ".env.op:$lineno ${BASH_REMATCH[2]} is not a NAME=op://<vault>/<item>/<field> reference"
      else
        fail ".env.op:$lineno is not a NAME=op:// reference (line not shown)"
      fi
    done <.env.op
  fi

  # 3. GitHub secrets: workflows may read only GITHUB_TOKEN and the 1Password
  # service account token. Only ${{ }} expressions and `secrets:` passthrough
  # keys are inspected, and only the secret's name is printed.
  hits="$(tracked_grep -n -o -E '\$\{\{[^}]*\}\}' -- .github/workflows .github/actions)"
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    loc="${line%%:\$\{\{*}"
    expr="${line#"$loc":}"
    while IFS= read -r use; do
      [[ -n "$use" ]] || continue
      use="${use#"${use%%[sS]*}"}"
      case "${use,,}" in
        secrets.github_token | secrets.op_service_account_token) ;;
        *) fail "workflow reads a GitHub secret other than OP_SERVICE_ACCOUNT_TOKEN: $loc $use" ;;
      esac
    done < <(grep -o -i -E '(^|[^.A-Za-z0-9_-])secrets(\.[A-Za-z0-9_]+|\[[^]]*\])?' <<<"$expr" || true)
  done <<<"$hits"
  hits="$(tracked_grep -n -i -E '^[[:space:]]*secrets[[:space:]]*:' -- .github/workflows .github/actions)"
  while IFS= read -r line; do
    [[ -n "$line" ]] && fail "workflow passes GitHub secrets to a called workflow: ${line%%:*}"
  done <<<"$hits"

  if ((failures > 0)); then
    echo "secrets policy: $failures problem(s); see README.md § Secrets"
    exit 1
  fi
  echo "secrets policy: ok"
)

selftest() (
  local scratch out rc fixture
  scratch="$(mktemp -d)" || exit 2
  trap 'rm -rf "$scratch"' EXIT
  die() {
    echo "selftest FAILED: $1" >&2
    exit 1
  }
  fresh() {
    rm -rf "${scratch:?}/repo"
    mkdir -p "$scratch/repo"
    git -C "$scratch/repo" init -q
    printf '# refs only\n\nAPI_TOKEN=op://EnvSecrets/RPI_APPS_SECRETS/API_TOKEN\n' >"$scratch/repo/.env.op"
    printf 'hello\n' >"$scratch/repo/README.md"
  }
  run() {
    git -C "$scratch/repo" add -A
    rc=0
    out="$(check_tree "$scratch/repo" 2>&1)" || rc=$?
  }
  expect_pass() {
    run
    ((rc == 0)) || die "$1 (rejected: $out)"
  }
  expect_fail() {
    run
    ((rc == 1)) || die "$2 (exit $rc, want 1: $out)"
    [[ "$out" == *"$1"* ]] || die "$2 (expected '$1', got: $out)"
  }

  fresh
  expect_pass 'baseline'

  fresh
  rm "$scratch/repo/.env.op"
  expect_pass 'no template'

  fresh
  printf 'X=\n' >"$scratch/repo/.env.example"
  expect_pass '.env.example allowed'

  for fixture in .env .env.local .env.bak .env.keys prod.env config/prod.env.bak config/.env.production; do
    fresh
    mkdir -p "$scratch/repo/$(dirname "$fixture")"
    printf 'X=1\n' >"$scratch/repo/$fixture"
    git -C "$scratch/repo" add -f "$fixture"
    expect_fail "tracked env or key file: $fixture" "tracked env file: $fixture"
  done

  fresh
  mkdir -p "$scratch/repo/scripts" "$scratch/repo/docs"
  printf 'x\n' >"$scratch/repo/scripts/env.sh"
  printf 'x\n' >"$scratch/repo/docs/environment.md"
  printf 'X=\n' >"$scratch/repo/prod.env.example"
  expect_pass 'files that only look like env files'

  fresh
  printf 'API_TOKEN=hunter2-literal\n' >>"$scratch/repo/.env.op"
  expect_fail 'API_TOKEN is not a NAME=op://' 'literal value'
  [[ "$out" != *hunter2* ]] || die 'literal value printed'

  fresh
  printf 'OTHER=op://EnvSecrets/RPI_APPS_SECRETS/OTHER\nOTHER=op://EnvSecrets/RPI_APPS_SECRETS/OTHER\n' >>"$scratch/repo/.env.op"
  expect_fail 'OTHER is listed twice' 'duplicate name'

  fresh
  printf 'export SECRET=op://EnvSecrets/RPI_APPS_SECRETS/SECRET\n' >>"$scratch/repo/.env.op"
  expect_fail 'SECRET is not a NAME=op://' 'export prefix rejected'

  fresh
  printf 'TOKEN=op://Dev/only-two\n' >>"$scratch/repo/.env.op"
  expect_fail 'TOKEN is not a NAME=op://' 'incomplete reference'

  fresh
  printf 'just some words\n' >>"$scratch/repo/.env.op"
  expect_fail 'line not shown' 'free text line'

  fresh
  mkdir -p "$scratch/repo/.github/workflows"
  printf 'env:\n  OP_SERVICE_ACCOUNT_TOKEN: ${{ secrets.OP_SERVICE_ACCOUNT_TOKEN }}\n  T: ${{ secrets.GITHUB_TOKEN }}\n' \
    >"$scratch/repo/.github/workflows/ci.yml"
  expect_pass 'allowed workflow secrets'

  printf 'name: Secrets policy\njobs:\n  secrets-policy:\n    if: ${{ steps.secrets.outputs.ok }}\n' \
    >>"$scratch/repo/.github/workflows/ci.yml"
  expect_pass 'secrets as a plain word or step id'

  for fixture in 'secrets.TS_AUTHKEY' 'toJSON(secrets)' "secrets['X']"; do
    fresh
    mkdir -p "$scratch/repo/.github/workflows"
    printf 'x: ${{ %s }}\n' "$fixture" >"$scratch/repo/.github/workflows/ci.yml"
    expect_fail 'workflow reads a GitHub secret' "workflow secret: $fixture"
  done

  fresh
  mkdir -p "$scratch/repo/.github/workflows"
  printf 'jobs:\n  call:\n    uses: ./.github/workflows/x.yml\n    secrets: inherit\n' \
    >"$scratch/repo/.github/workflows/ci.yml"
  expect_fail 'passes GitHub secrets' 'secrets passthrough'

  rc=0
  out="$(check_tree "$scratch" 2>&1)" || rc=$?
  ((rc == 2)) || die "non-repo should exit 2 (got $rc: $out)"

  echo 'secrets-policy selftest passed.'
)

case "${1:-}" in
  "") check_tree "$REPO_ROOT" ;;
  --selftest) selftest ;;
  -h | --help) usage ;;
  *)
    usage >&2
    exit 2
    ;;
esac
