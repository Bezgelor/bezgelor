#!/usr/bin/env bash
#
# Run every app's test suite in dependency order with the right flags and print a
# summary table (tests, failures, time, and the failing test names).
#
#   scripts/test_all.sh                    # everything available on this machine
#   scripts/test_all.sh --no-db            # skip the :database tests
#   scripts/test_all.sh --no-oracle        # skip :client_oracle tests (no WildStar client)
#   scripts/test_all.sh --no-client-data   # run as if the extracted client tables were absent
#   scripts/test_all.sh --only protocol,world
#   scripts/test_all.sh --slowest 10       # list each suite's 10 slowest tests. ExUnit then
#                                          # runs in trace mode, i.e. serially: much slower
#                                          # overall, so use it for profiling only
#   scripts/test_all.sh -- --seed 0        # everything after -- goes to `mix test`
#
# What it does:
#   * runs with MIX_ENV=test; if PostgreSQL answers on POSTGRES_HOST:POSTGRES_PORT
#     (default localhost:5433) the :database tests run. The apps that use the database
#     create and migrate the test database themselves (bezgelor_test; a git worktree
#     under worktrees/agent-<id> gets bezgelor_test_<id>, see config/test.exs)
#   * detects the client oracle (BezgelorProtocol.ClientOracle): the WildStar client
#     binary and the reverse-engineering workspace. Tests tagged :client_oracle run when
#     it is present and are skipped by the suites themselves when it is not. --no-oracle
#     forces them off.
#   * detects the extracted client data (BezgelorData.DataDir): without it only the
#     :no_client_data tests run and the rest are skipped. --no-client-data forces that
#     (it sets BEZGELOR_NO_CLIENT_DATA=1).
#   * keeps going after a failing suite; exits 1 if any suite failed or did not run.
#
# Full logs: $TEST_LOG_DIR (default _build/test_logs/<app>.log).
# Needs `mix` on the PATH (e.g. `eval "$(mise env -s bash)"` first).

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2
# A full suite is a heavy job: take the machine-wide lock shared with other
# sessions on this host (scripts/limited.sh; LIMIT_LOCK_PREFIX says where the
# lock lives).
export LIMIT_HEAVY="${LIMIT_HEAVY:-1}"

# Dependency order; the server modules (the module API, the registry and the official modules) run before the
# world suite, which is last because it is by far the slowest. `--only module_api,modules,mod_xp_rates,...` runs them alone.
ALL_APPS=(core crypto data db protocol realm auth api bots portal dev module_api modules mod_xp_rates mod_account_achievements mod_dungeon_scaling mod_rune_broker mod_auction_bot mod_rulesets world)

use_db=auto
use_oracle=auto
use_client_data=auto
only=""
slowest=0
mix_args=()

while [ $# -gt 0 ]; do
  case "$1" in
    --no-db) use_db=no ;;
    --db) use_db=yes ;;
    --no-oracle) use_oracle=no ;;
    --no-client-data) use_client_data=no ;;
    --only) only="$2"; shift ;;
    --slowest) slowest="$2"; shift ;;
    --) shift; mix_args=("$@"); break ;;
    -h|--help) sed -n '2,/^set -u/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
  esac
  shift
done

if ! command -v mix >/dev/null 2>&1; then
  echo "mix not found on PATH (try: eval \"\$(mise env -s bash)\")" >&2
  exit 2
fi

export MIX_ENV=test
LOG_DIR="${TEST_LOG_DIR:-$ROOT/_build/test_logs}"
mkdir -p "$LOG_DIR"

# --- PostgreSQL -------------------------------------------------------------------
db_host="${POSTGRES_HOST:-localhost}"
db_port="${POSTGRES_PORT:-5433}"
db_name="the test database"

db_reachable() { (exec 3<>"/dev/tcp/$db_host/$db_port") 2>/dev/null; }

db_status="skipped (--no-db)"
if [ "$use_db" != "no" ]; then
  if db_reachable; then
    # Each app that uses the database creates and migrates this checkout's test database
    # itself (the `test` alias in its mix.exs; a git worktree gets bezgelor_test_<id>).
    use_db=yes
    db_status="yes ($db_name on $db_host:$db_port)"
  elif [ "$use_db" = "yes" ]; then
    echo "PostgreSQL is not reachable on $db_host:$db_port (needed by --db)" >&2
    exit 2
  else
    use_db=no
    db_status="NO - PostgreSQL not reachable on $db_host:$db_port; :database tests are NOT run"
  fi
fi

# --- client oracle ----------------------------------------------------------------
# Same files BezgelorProtocol.ClientOracle.available?/0 looks for.
oracle_exe="${WILDSTAR_CLIENT_EXE:-${XDG_DATA_HOME:-$HOME/.local/share}/bezgelor/client/Client64/WildStar64.exe}"
oracle_dir="${WILDSTAR_ORACLE_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/bezgelor/re/ghidra}"
oracle_status="NO - client or oracle workspace not found; :client_oracle tests are skipped"
if [ "$use_oracle" = "no" ]; then
  export WILDSTAR_ORACLE_DIR=/nonexistent-oracle-dir
  oracle_status="skipped (--no-oracle)"
elif [ -f "$oracle_exe" ] && [ -x "$oracle_dir/venv/bin/python" ] && [ -f "$oracle_dir/message_table.csv" ]; then
  oracle_status="yes ($oracle_exe)"
fi

# --- client data ------------------------------------------------------------------
# The core files BezgelorData.DataDir.available?/0 checks, looked up in the extracted
# directory and then in the app's committed priv/data (resolve/1's overlay).
client_data_dir="${BEZGELOR_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/bezgelor/data}"
designed_data_dir="$ROOT/apps/bezgelor_data/priv/data"
has_core_files() { [ -f "$1/creatures.json" ] && [ -f "$1/quests.json" ] && [ -f "$1/Spell4Effects.json" ]; }

client_data_status="NO - no extracted client tables in $client_data_dir; only :no_client_data tests run"
if [ "$use_client_data" = "no" ]; then
  export BEZGELOR_NO_CLIENT_DATA=1
  client_data_status="skipped (--no-client-data)"
elif [ -n "${BEZGELOR_NO_CLIENT_DATA:-}" ] && [ "${BEZGELOR_NO_CLIENT_DATA}" != "0" ]; then
  client_data_status="NO - BEZGELOR_NO_CLIENT_DATA is set; only :no_client_data tests run"
elif has_core_files "$client_data_dir"; then
  client_data_status="yes ($client_data_dir)"
elif has_core_files "$designed_data_dir"; then
  client_data_status="yes ($designed_data_dir)"
fi

echo "database tests:  $db_status"
echo "client oracle:   $oracle_status"
echo "client data:     $client_data_status"
echo

test_flags=()
[ "$use_db" = "no" ] && test_flags+=(--exclude database)
[ "$slowest" -gt 0 ] && test_flags+=(--slowest "$slowest")

# --- run the suites ---------------------------------------------------------------
if [ -n "$only" ]; then
  IFS=',' read -r -a apps <<<"$only"
else
  apps=("${ALL_APPS[@]}")
fi

declare -a r_app r_tests r_fail r_extra r_time r_status
failed_any=0

# The publish tool is not in the public repository; where it is, no client table may be missing from its
# drop list (tools/publish/README.md, "The data guard").
if [ -z "$only" ] && [ -f tools/publish/publish.py ]; then
  printf '==> publish check-data ... '
  if python3 -I tools/publish/publish.py check-data >"$LOG_DIR/publish-check-data.log" 2>&1; then
    echo ok
  else
    echo FAIL
    cat "$LOG_DIR/publish-check-data.log"
    failed_any=1
  fi
fi

# The same tool's forbidden-pattern gate, on this working tree: a vendor name, private address or internal
# wording in a file that ships fails here, not first at the publish build.
if [ -z "$only" ] && [ -f tools/publish/publish.py ]; then
  printf '==> publish check-forbidden ... '
  if python3 -I tools/publish/publish.py check-forbidden >"$LOG_DIR/publish-check-forbidden.log" 2>&1; then
    echo ok
  else
    echo FAIL
    cat "$LOG_DIR/publish-check-forbidden.log"
    failed_any=1
  fi
fi

for app in "${apps[@]}"; do
  app="${app#bezgelor_}"
  dir="apps/bezgelor_$app"
  log="$LOG_DIR/$app.log"
  if [ ! -d "$dir" ]; then
    echo "no such app: $app" >&2
    exit 2
  fi
  printf '==> bezgelor_%s ... ' "$app"
  start=$(date +%s.%N)
  (cd "$dir" && "$ROOT/scripts/limited.sh" mix test "${test_flags[@]}" "${mix_args[@]}") >"$log" 2>&1
  code=$?
  end=$(date +%s.%N)
  secs=$(awk -v a="$start" -v b="$end" 'BEGIN { printf "%.1f", b - a }')

  # ExUnit's last count line, e.g. "1 doctest, 10 properties, 325 tests, 17 failures (5 excluded)"
  line=$(grep -E '[0-9]+ tests?, [0-9]+ failures?' "$log" | tail -1)
  tests=$(sed -nE 's/(^|.* )([0-9]+) tests?, .*/\2/p' <<<"$line")
  fails=$(sed -nE 's/.*[ ,]([0-9]+) failures?.*/\1/p' <<<"$line")
  extra=$(sed -nE 's/.*failures?(.*)$/\1/p' <<<"$line" | sed 's/^, *//')

  if [ -z "$line" ]; then
    status="NO RESULT"
    tests="-"; fails="-"
    failed_any=1
  elif [ "${fails:-1}" != "0" ] || [ "$code" -ne 0 ]; then
    status="FAIL"
    failed_any=1
  else
    status="ok"
  fi
  echo "$status (${secs}s)"

  r_app+=("bezgelor_$app"); r_tests+=("$tests"); r_fail+=("$fails")
  r_extra+=("$extra"); r_time+=("$secs"); r_status+=("$status")
done

# --- summary ----------------------------------------------------------------------
echo
printf '%-18s %8s %9s %9s  %-10s %s\n' SUITE TESTS FAILURES TIME RESULT NOTES
printf '%-18s %8s %9s %9s  %-10s %s\n' ------------------ -------- --------- --------- ---------- -----
total_t=0; total_f=0; total_s=0
for i in "${!r_app[@]}"; do
  printf '%-18s %8s %9s %8ss  %-10s %s\n' \
    "${r_app[$i]}" "${r_tests[$i]}" "${r_fail[$i]}" "${r_time[$i]}" "${r_status[$i]}" "${r_extra[$i]}"
  [[ "${r_tests[$i]}" =~ ^[0-9]+$ ]] && total_t=$((total_t + r_tests[$i]))
  [[ "${r_fail[$i]}" =~ ^[0-9]+$ ]] && total_f=$((total_f + r_fail[$i]))
  total_s=$(awk -v a="$total_s" -v b="${r_time[$i]}" 'BEGIN { printf "%.1f", a + b }')
done
printf '%-18s %8s %9s %8ss\n' TOTAL "$total_t" "$total_f" "$total_s"
echo
echo "database tests: $db_status"
echo "client oracle:  $oracle_status"
echo "client data:    $client_data_status"

# Failing test names, then the slowest tests of each suite.
for i in "${!r_app[@]}"; do
  app="${r_app[$i]#bezgelor_}"
  log="$LOG_DIR/$app.log"
  if [ "${r_status[$i]}" != "ok" ]; then
    echo
    echo "--- ${r_app[$i]}: failures (full log: $log)"
    grep -E '^ +[0-9]+\) (test|property|doctest)' "$log" | sed 's/^ */  /' | head -60
  fi
done

if [ "$slowest" -gt 0 ]; then
  for i in "${!r_app[@]}"; do
    app="${r_app[$i]#bezgelor_}"
    log="$LOG_DIR/$app.log"
    if grep -q 'Top .* slowest' "$log"; then
      echo
      echo "--- ${r_app[$i]}: slowest tests"
      sed -n '/Top .* slowest/,/^$/p' "$log" | grep -E '^ +\* ' | sed 's/^ */  /' | head -"$slowest"
    fi
  done
fi

exit "$failed_any"
