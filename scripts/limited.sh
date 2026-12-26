#!/usr/bin/env bash
# Run a command (usually `mix test ...`) as a good citizen on a shared machine:
# in a systemd user scope with a memory ceiling and CPU quota, at low CPU and IO
# priority, with fewer Erlang schedulers. scripts/test_all.sh uses it.
#
#   scripts/limited.sh mix test test/foo_test.exs
#
# Tunables (environment):
#   LIMIT_MEM      memory ceiling for the whole run (default 6G; swap is capped too)
#   LIMIT_CPU      CPU quota (default 400% = 4 cores)
#   LIMIT_SCHED    Erlang schedulers (default 4)
#   ORACLE_WORKERS client-oracle batch workers (default 1, ~0.2 GB each)
#   LIMIT_HEAVY=1  a heavy job (full suite, e2e batch, soak): first take a
#                  heavy-job slot shared with other sessions on this host.
#                  Slot 1 is <LIMIT_LOCK_PREFIX>.lock (other sessions may `flock` it
#                  directly, so ours try it last); slots 2..LIMIT_SLOTS are <LIMIT_LOCK_PREFIX>.lock.N and
#                  are only taken while the machine has room: at least
#                  LIMIT_RESERVE plus LIMIT_EXPECT of memory available, and a
#                  1-minute load under LIMIT_MAX_LOAD. Waiting jobs retry every
#                  LIMIT_POLL seconds and print which slot they got.
#   LIMIT_SLOTS    heavy-job slots (default 3)
#   LIMIT_LOCK_PREFIX  where the slot locks live: <prefix>.lock, <prefix>.lock.N and
#                  <prefix>.waiting/ (default ${XDG_STATE_HOME:-~/.local/state}/bezgelor/heavy).
#                  Point it at a common path to share the slots with other tools or
#                  checkouts on the same machine.
#   LIMIT_RESERVE  memory to leave free for everyone else (default 8, GB)
#   LIMIT_EXPECT   memory a heavy job really uses (default 3, GB; LIMIT_MEM is
#                  only its ceiling)
#   LIMIT_MAX_LOAD extra slots open only below this load (default 12)
#   LIMIT_POLL     seconds between attempts while waiting (default 15)
#   LIMIT_OURS_PREFIX  path prefix of the working directories that count as this
#                  repo's jobs (default: the repository root, shared by its worktrees)
#   LIMIT_OURS_MAX at most this many slots held by this repo's jobs at once
#                  (default LIMIT_SLOTS - 1), so other sessions always have one;
#                  exceeded only while no other session's job waits and there is room
#   LIMIT_LIGHT_WAIT a light job waits at most this long (default 1800 s) for
#                  LIMIT_RESERVE + 2 GB to be available before it starts
#   LIMIT_TIMEOUT  heavy jobs are killed after this long (default 60m), so an
#                  orphaned run (its caller gone) can't hold a slot forever
#
#   scripts/limited.sh --status   shows who holds each slot and who is waiting
# The whole script is one function, read in full before it runs: editing this file
# while a job is waiting inside it (bash reads scripts as it goes) can no longer
# make that job read the new text at the wrong place.
main() {
set -euo pipefail

lock_prefix="${LIMIT_LOCK_PREFIX:-${XDG_STATE_HOME:-${HOME}/.local/state}/bezgelor/heavy}"
lock_tag="${lock_prefix##*/}"
mkdir -p "${lock_prefix%/*}"
if [ -n "${LIMIT_OURS_PREFIX:-}" ]; then
  ours_prefix="$LIMIT_OURS_PREFIX"
else
  # The repository root: the parent of the common repository dir, so worktrees share it.
  ours_prefix="$(git -C "$(dirname "$0")" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  ours_prefix="${ours_prefix%/.git}"
  [ -n "$ours_prefix" ] || ours_prefix="$(cd "$(dirname "$0")/.." && pwd)"
fi

slot_file() { if [ "$1" = 1 ]; then echo "${lock_prefix}.lock"; else echo "${lock_prefix}.lock.$1"; fi; }

if [ "${1:-}" = "--status" ]; then
  for n in $(seq 1 "${LIMIT_SLOTS:-3}"); do
    f="$(slot_file "$n")"
    echo "slot $n ($f):"
    lslocks -n -o PID,BLOCKER,PATH 2>/dev/null | awk -v f="$f" '$NF == f {print $1, (NF == 3 ? "waiting" : "holds")}' | sort -u -k1,1 |
      while read -r pid state; do
        echo "  $state  pid $pid  up $(ps -o etime= -p "$pid" | tr -d ' ')  $(readlink "/proc/$pid/cwd" 2>/dev/null)"
      done
  done
  for f in "${lock_prefix}".waiting/*; do
    [ -e "$f" ] || continue
    pid="${f##*/}"
    if kill -0 "$pid" 2>/dev/null; then
      echo "polling for a slot: pid $pid  up $(ps -o etime= -p "$pid" | tr -d ' ')  $(readlink "/proc/$pid/cwd" 2>/dev/null)"
    else
      rm -f "$f"
    fi
  done
  echo "memory available: $(awk '/MemAvailable/ {printf "%d GB", $2/1048576}' /proc/meminfo); load: $(cut -d' ' -f1 /proc/loadavg)"
  exit 0
fi

# A timeout spec (60m, 2h, 7200s, 7200) in minutes.
limit_minutes() {
  case "$1" in
    *h) echo $(( ${1%h} * 60 )) ;;
    *m) echo "${1%m}" ;;
    *s) echo $(( ${1%s} / 60 )) ;;
    *) echo $(( $1 / 60 )) ;;
  esac
}

# Room for one more heavy job beside the ones already running?
room() {
  local avail_kb load
  avail_kb=$(awk '/MemAvailable/ {print $2}' /proc/meminfo)
  load=$(cut -d' ' -f1 /proc/loadavg)
  [ "$avail_kb" -ge $(( (${LIMIT_RESERVE:-8} + ${LIMIT_EXPECT:-3}) * 1048576 )) ] &&
    awk -v l="$load" -v m="${LIMIT_MAX_LOAD:-12}" 'BEGIN { exit !(l < m) }'
}

if [ "${LIMIT_HEAVY:-0}" = "1" ] && [ -z "${LIMIT_SLOT_HELD:-}" ]; then
  # Mark this job as waiting (slot pollers hold no lock, so lslocks can't see them).
  mkdir -p "${lock_prefix}.waiting"
  waiting_mark="${lock_prefix}.waiting/$$"
  : > "$waiting_mark"
  trap 'rm -f "$waiting_mark"' EXIT
  waited=0
  # How many slots our own jobs (this repo and its worktrees) hold right now.
  ours_holding() {
    lslocks -n -o PID,BLOCKER,PATH 2>/dev/null | awk -v tag="$lock_tag" 'NF == 2 && $2 ~ tag {print $1}' | sort -u |
      while read -r pid; do readlink "/proc/$pid/cwd" 2>/dev/null; done | grep -c "^${ours_prefix}" || true
  }
  # How many jobs of other sessions wait for a slot right now: flock waiters on a
  # slot (lslocks shows them with a blocker) and pollers marked in <prefix>.waiting.
  others_waiting() {
    {
      lslocks -n -o PID,BLOCKER,PATH 2>/dev/null | awk -v tag="$lock_tag" 'NF == 3 && $3 ~ tag {print $1}'
      ls "${lock_prefix}.waiting" 2>/dev/null
    } | sort -u | while read -r pid; do
      [ -d "/proc/$pid" ] || continue
      readlink "/proc/$pid/cwd" 2>/dev/null
    done | grep -vc "^${ours_prefix}" || true
  }
  while :; do
    # Leave at least one slot to the other sessions on this host: ours hold at
    # most LIMIT_OURS_MAX (default: slots - 1) at a time, unless no other session
    # is waiting and the machine has room, so a free slot doesn't sit idle while
    # our jobs queue (the room check below still applies).
    if [ "$(ours_holding)" -ge "${LIMIT_OURS_MAX:-$(( ${LIMIT_SLOTS:-3} - 1 ))}" ] &&
       { [ "$(others_waiting)" -gt 0 ] || ! room; }; then
      [ "$waited" = 0 ] && echo "[limited.sh] our jobs already hold their share of slots; waiting" >&2
      sleep "${LIMIT_POLL:-15}"; waited=$((waited + ${LIMIT_POLL:-15})); continue
    fi
    # Order: slot 2 first; then slot 1, which other sessions flock directly;
    # then slot 3, which another build on this machine may use exclusively, so it
    # is ours only as a last resort.
    for n in 2 $(seq 4 "${LIMIT_SLOTS:-3}") 1 3; do
      [ "$n" -le "${LIMIT_SLOTS:-3}" ] || continue
      # A long job (timeout over 90 minutes) doesn't take slot 1 while another
      # session's job waits: other sessions queue there, and a multi-hour run would
      # block them for hours. With nobody waiting, an idle slot 1 may be used.
      [ "$n" = 1 ] && [ "$(limit_minutes "${LIMIT_TIMEOUT:-60m}")" -gt 90 ] && [ "$(others_waiting)" -gt 0 ] && continue
      [ "$n" = 1 ] || room || continue
      exec {slot_fd}>>"$(slot_file "$n")"
      if flock -n "$slot_fd"; then
        # The lock stays held by this fd, inherited through exec by the job.
        export LIMIT_SLOT_HELD="$n"
        rm -f "$waiting_mark"
        echo "[limited.sh] heavy slot $n taken after ${waited}s" >&2
        exec timeout --kill-after=60s "${LIMIT_TIMEOUT:-60m}" "$0" "$@"
      fi
      exec {slot_fd}>&-
    done
    [ "$waited" = 0 ] && echo "[limited.sh] waiting for a heavy slot (scripts/limited.sh --status)" >&2
    sleep "${LIMIT_POLL:-15}"
    waited=$((waited + ${LIMIT_POLL:-15}))
  done
fi

# A light job (not LIMIT_HEAVY) takes no slot, but with the client oracle it still
# uses 2-3 GB (beam plus an oracle worker). While the machine is short of memory
# it waits, up to LIMIT_LIGHT_WAIT seconds (default 1800), until LIMIT_RESERVE
# plus 2 GB is available, so several light runs can't push the machine under the reserve.
if [ "${LIMIT_HEAVY:-0}" != "1" ] && [ -z "${LIMIT_SLOT_HELD:-}" ] && [ -z "${LIMIT_LIGHT_ADMITTED:-}" ]; then
  export LIMIT_LIGHT_ADMITTED=1
  need_kb=$(( (${LIMIT_RESERVE:-8} + 2) * 1048576 ))
  light_waited=0
  while [ "$(awk '/MemAvailable/ {print $2}' /proc/meminfo)" -lt "$need_kb" ] && [ "$light_waited" -lt "${LIMIT_LIGHT_WAIT:-1800}" ]; do
    [ "$light_waited" = 0 ] && echo "[limited.sh] memory is short; this light job waits (scripts/limited.sh --status)" >&2
    sleep 15
    light_waited=$((light_waited + 15))
  done
  [ "$light_waited" -gt 0 ] && echo "[limited.sh] light job starting after ${light_waited}s" >&2
fi

mem="${LIMIT_MEM:-6G}"
cpu="${LIMIT_CPU:-400%}"
sched="${LIMIT_SCHED:-4}"
export ORACLE_WORKERS="${ORACLE_WORKERS:-1}"
export ELIXIR_ERL_OPTIONS="${ELIXIR_ERL_OPTIONS:-} +S ${sched}:${sched} +SDcpu 2:2 +SDio 2"

if command -v systemd-run >/dev/null 2>&1 && systemctl --user is-system-running >/dev/null 2>&1 || [ "$(systemctl --user is-system-running 2>/dev/null)" = "degraded" ]; then
  exec systemd-run --user --scope --quiet --collect \
    -p MemoryMax="$mem" -p MemorySwapMax=1G -p CPUQuota="$cpu" \
    nice -n 10 ionice -c 3 "$@"
else
  exec nice -n 10 ionice -c 3 "$@"
fi
}

main "$@"
