#!/usr/bin/env bash
# Headless tests of the deploy tools: release-info.sh, bezgelor-release, bezgelor-instance,
# bezgelor-backup and bezgelor-health, run against a scratch directory with stand-ins for
# systemctl, curl, psql and ufw. Nothing is installed and no server is contacted. Needs bash,
# git, jq and tar.
#
#   deploy/test/run.sh
#
# What this cannot show: real systemd units, Postgres, Caddy and a mix release. docs/deploy/README.md
# says what was and was not run.
set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
failures=0
checks=0

ok() { checks=$((checks + 1)); }
fail() {
  checks=$((checks + 1))
  failures=$((failures + 1))
  echo "FAIL: $*"
}
assert_eq() { # name expected actual
  if [ "$2" = "$3" ]; then ok; else fail "$1: expected '$2', got '$3'"; fi
}
assert_contains() { # name text needle
  if printf '%s' "$2" | grep -qF -- "$3"; then ok; else fail "$1: no '$3' in: $2"; fi
}
assert_not_contains() { # name text needle
  if printf '%s' "$2" | grep -qF -- "$3"; then fail "$1: unexpected '$3' in: $2"; else ok; fi
}
assert_fails() { # name command...
  local name="$1"
  shift
  if "$@" >/dev/null 2>&1; then fail "$name: should have failed"; else ok; fi
}
section() { echo "== $*"; }

# --- Stand-ins -------------------------------------------------------------------------------

mkdir -p "$T/bin"
cat >"$T/bin/systemctl" <<'EOF'
#!/bin/sh
echo "systemctl $*" >>"$FAKE_LOG"
case "$1" in
  is-failed) exit 1 ;;
  is-active) [ -f "$FAKE_DIR/active" ] && exit 0 || exit 3 ;;
  show) cat "$FAKE_DIR/activestate" 2>/dev/null || echo active ;;
esac
exit 0
EOF
# The health answer depends on the instance's current release: a release whose id starts with
# "bad" never answers.
cat >"$T/bin/curl" <<'EOF'
#!/bin/sh
case "$*" in
  *"-o /dev/null"*)
    if [ -f "$FAKE_DIR/api_down" ]; then printf '000'; exit 7; fi
    printf '200'
    ;;
  *%{http_code}*)
    if [ -n "$FAKE_CURRENT" ] && [ -L "$FAKE_CURRENT" ]; then
      case "$(basename "$(readlink "$FAKE_CURRENT")")" in
        *bad*) printf '\n000'; exit 7 ;;
      esac
    fi
    if [ -f "$FAKE_DIR/api_down" ]; then printf '\n000'; exit 7; fi
    # The build the node reports (set by the hot-load stand-in); a "sick" build never answers.
    build="$(cat "$FAKE_DIR/build" 2>/dev/null)"
    case "$build" in sick*) printf '\n000'; exit 7 ;; esac
    printf '{"status":"ok","build":"%s"}\n200' "$build"
    ;;
  *) printf '' ;;
esac
EOF
# psql logs its arguments and input. It keeps the databases bezgelor-instance asks about in files:
# $FAKE_DIR/pg_db_<name> holds "<tables> <comment>" (no file: no such database). CREATE DATABASE
# makes an empty one, DROP DATABASE removes it.
cat >"$T/bin/psql" <<'EOF'
#!/bin/sh
echo "psql $*" >>"$FAKE_LOG"
input="$(cat)"
printf '%s\n' "$input" >>"$FAKE_LOG"
db=""
target=""
prev=""
for a in "$@"; do
  [ "$prev" = -d ] && target="$a"
  case "$a" in db=*) db="${a#db=}" ;; esac
  prev="$a"
done
case "$input" in
  *"'exists:'"*)
    f="$FAKE_DIR/pg_db_$db"
    if [ -f "$f" ]; then printf 'exists:%s\n' "$(sed 's/^[0-9]* \{0,1\}//' "$f")"; fi
    ;;
  *pg_namespace*) sed 's/ .*//' "$FAKE_DIR/pg_db_$target" ;;
  *"DROP DATABASE"*) rm -f "$FAKE_DIR/pg_db_$db" ;;
  *"CREATE DATABASE"*) [ -f "$FAKE_DIR/pg_db_$db" ] || echo "0 " >"$FAKE_DIR/pg_db_$db" ;;
esac
exit 0
EOF
cat >"$T/bin/ufw" <<'EOF'
#!/bin/sh
echo "ufw $*" >>"$FAKE_LOG"
EOF
chmod +x "$T"/bin/*
export PATH="$T/bin:$PATH"
export FAKE_DIR="$T/fake" FAKE_LOG="$T/fake/log"
mkdir -p "$FAKE_DIR"
: >"$FAKE_LOG"

# --- release-info.sh -------------------------------------------------------------------------

section "release-info.sh"
R="$T/repo"
mkdir -p "$R/deploy"
cp "$repo/deploy/release-info.sh" "$R/deploy/"
printf 'defmodule X do\n  def project do\n    [\n      version: "1.2.3",\n    ]\n  end\nend\n' >"$R/mix.exs"
(
  cd "$R" || exit 1
  git init -q -b main .
  git config user.email t@example.invalid
  git config user.name t
  for i in 1 2 3 4 5; do
    echo "$i" >"f$i"
    git add .
    git commit -q -m "c$i"
    [ "$i" = 2 ] && git tag v1.0.0
    [ "$i" = 4 ] && git tag v1.1.0
  done
)
head_sha="$(git -C "$R" rev-parse HEAD)"
v110_sha="$(git -C "$R" rev-parse v1.1.0)"
info="$("$R/deploy/release-info.sh" --out -)"
assert_eq "untagged head: tag" null "$(jq -r .tag <<<"$info")"
assert_eq "untagged head: commit" "$head_sha" "$(jq -r .commit <<<"$info")"
assert_eq "previous tag" v1.1.0 "$(jq -r .previous_tag <<<"$info")"
assert_eq "commits since previous tag" 1 "$(jq -r .commits_since_previous_tag <<<"$info")"
assert_eq "version from mix.exs" 1.2.3 "$(jq -r .version <<<"$info")"
assert_eq "whole history listed" 5 "$(jq '.commits | length' <<<"$info")"
assert_eq "not truncated" false "$(jq -r .truncated <<<"$info")"
assert_eq "newest first" "$head_sha" "$(jq -r '.commits[0]' <<<"$info")"
info="$("$R/deploy/release-info.sh" --commit v1.1.0 --out -)"
assert_eq "tagged commit: tag" v1.1.0 "$(jq -r .tag <<<"$info")"
assert_eq "tagged commit: previous tag" v1.0.0 "$(jq -r .previous_tag <<<"$info")"
assert_eq "tagged commit: since" 2 "$(jq -r .commits_since_previous_tag <<<"$info")"
assert_eq "tagged commit: commit" "$v110_sha" "$(jq -r .commit <<<"$info")"
assert_eq "tagged commit: ancestors only" 4 "$(jq '.commits | length' <<<"$info")"
info="$("$R/deploy/release-info.sh" --window 3 --out -)"
assert_eq "window: length" 3 "$(jq '.commits | length' <<<"$info")"
assert_eq "window: truncated" true "$(jq -r .truncated <<<"$info")"
"$R/deploy/release-info.sh" --out "$T/info.json" && assert_eq "writes a file" 1.2.3 "$(jq -r .version "$T/info.json")"
assert_fails "bad window" "$R/deploy/release-info.sh" --window x
# A source archive: no history, so no commit.
mkdir -p "$T/plain/deploy"
cp "$repo/deploy/release-info.sh" "$T/plain/deploy/"
cp "$R/mix.exs" "$T/plain/"
info="$("$T/plain/deploy/release-info.sh" --out -)"
assert_eq "no history: commit null" null "$(jq -r .commit <<<"$info")"
assert_eq "no history: no commits" 0 "$(jq '.commits | length' <<<"$info")"
# The file travels inside the archive deploy.sh sends.
cp "$T/info.json" "$T/release_info.json"
git -C "$R" archive --format=tar --add-file="$T/release_info.json" HEAD >"$T/src.tar"
assert_contains "archive holds release_info.json" "$(tar -tf "$T/src.tar")" release_info.json

# --- bezgelor-release ------------------------------------------------------------------------

section "bezgelor-release"
export INSTALL_ROOT="$T/opt" CONF_DIR="$T/etc" APP_HOME_BASE="$T/var" BUILD_HOME="$T/build"
export APP_USER="$(id -un)" BUILD_USER="$(id -un)" SYSTEMCTL="$T/bin/systemctl" HEALTH_WAIT=2
export FAKE_CURRENT="$INSTALL_ROOT/alpha/current"
mkdir -p "$CONF_DIR" "$APP_HOME_BASE/alpha" "$BUILD_HOME"
cat >"$CONF_DIR/alpha.env" <<'EOF'
DATABASE_URL=ecto://u:p@127.0.0.1:5432/db
SECRET_KEY_BASE=x
CLOAK_KEY=y
PHX_HOST=alpha.example
WORLD_PUBLIC_ADDRESS=192.0.2.1
RESEND_API_KEY=re_test
API_PORT=4999
REALM_NAME="Alpha Realm"
EOF
REL="$repo/deploy/bin/bezgelor-release"

make_tarball() { # id
  local d="$T/tb/$1"
  mkdir -p "$d/bin" "$d/releases/0.1.0"
  printf '#!/bin/sh\necho "%s $*" >>"$FAKE_LOG"\n' "$1" >"$d/bin/bezgelor"
  chmod +x "$d/bin/bezgelor"
  printf '{"tag":"%s","commit":"abcdef1234567890","build_time":"2026-10-23T00:00:00Z"}\n' "$1" >"$d/releases/0.1.0/release_info.json"
  tar -czf "$T/tb/$1.tar.gz" -C "$d" .
}
install_release() { "$REL" --instance alpha receive-tarball "$1" <"$T/tb/$1.tar.gz" >/dev/null; }
link() { basename "$(readlink "$INSTALL_ROOT/alpha/$1" 2>/dev/null)" 2>/dev/null; }

for id in 20260101T000000Z-v1 20260102T000000Z-v2 20260103T000000Z-bad3 20260104T000000Z-v4; do make_tarball "$id"; done
assert_fails "an invalid instance name" "$REL" --instance "Bad Name" status
assert_fails "an invalid release id" "$REL" --instance alpha activate "../x"

install_release 20260101T000000Z-v1
assert_eq "installed" 1 "$([ -x "$INSTALL_ROOT/alpha/releases/20260101T000000Z-v1/bin/bezgelor" ] && echo 1)"
assert_eq "release id recorded" 20260101T000000Z-v1 "$(cat "$INSTALL_ROOT/alpha/releases/20260101T000000Z-v1/BEZGELOR_RELEASE_ID")"
assert_fails "installing an id twice" "$REL" --instance alpha receive-tarball 20260101T000000Z-v1 </dev/null

out="$("$REL" --instance alpha --dry-run activate 20260101T000000Z-v1 2>&1)"
assert_contains "dry run prints the link" "$out" "[dry-run] $INSTALL_ROOT/alpha/current -> releases/20260101T000000Z-v1"
assert_contains "dry run prints the restart" "$out" "[dry-run] $T/bin/systemctl restart bezgelor@alpha"
assert_eq "dry run changes no link" "" "$(link current)"

: >"$FAKE_LOG"
out="$("$REL" --instance alpha activate 20260101T000000Z-v1 2>&1)" && ok || fail "first activate: $out"
assert_eq "first activate: current" 20260101T000000Z-v1 "$(link current)"
assert_contains "migrations ran with the new release" "$(cat "$FAKE_LOG")" "20260101T000000Z-v1 eval BezgelorDb.Release.migrate()"
assert_contains "seed ran" "$(cat "$FAKE_LOG")" "BezgelorDb.Release.seed()"
assert_contains "the unit was restarted" "$(cat "$FAKE_LOG")" "systemctl restart bezgelor@alpha"

install_release 20260102T000000Z-v2
"$REL" --instance alpha activate 20260102T000000Z-v2 >/dev/null 2>&1 && ok || fail "second activate"
assert_eq "second activate: current" 20260102T000000Z-v2 "$(link current)"
assert_eq "second activate: previous" 20260101T000000Z-v1 "$(link previous)"

install_release 20260103T000000Z-bad3
out="$("$REL" --instance alpha activate 20260103T000000Z-bad3 2>&1)"
status=$?
assert_eq "an unhealthy release fails the command" 1 "$status"
assert_contains "says it rolled back" "$out" "rolled back"
assert_eq "rolled back: current" 20260102T000000Z-v2 "$(link current)"
assert_eq "rolled back: previous" 20260101T000000Z-v1 "$(link previous)"

out="$("$REL" --instance alpha status 2>&1)"
assert_contains "status marks the current release" "$out" "* 20260102T000000Z-v2"
assert_contains "status shows the release's tag" "$out" "abcdef1234 built 2026-10-23"

"$REL" --instance alpha rollback >/dev/null 2>&1 && ok || fail "rollback"
assert_eq "rollback: current" 20260101T000000Z-v1 "$(link current)"
assert_eq "rollback: previous" 20260102T000000Z-v2 "$(link previous)"

install_release 20260104T000000Z-v4
"$REL" --instance alpha prune 1 >/dev/null 2>&1
assert_eq "prune keeps the current release" 1 "$([ -d "$INSTALL_ROOT/alpha/releases/20260101T000000Z-v1" ] && echo 1)"
assert_eq "prune keeps the previous release" 1 "$([ -d "$INSTALL_ROOT/alpha/releases/20260102T000000Z-v2" ] && echo 1)"
assert_eq "prune keeps the newest" 1 "$([ -d "$INSTALL_ROOT/alpha/releases/20260104T000000Z-v4" ] && echo 1)"
assert_eq "prune deletes the rest" "" "$([ -d "$INSTALL_ROOT/alpha/releases/20260103T000000Z-bad3" ] && echo 1)"

# A first release that is unhealthy has nothing to go back to.
mkdir -p "$APP_HOME_BASE/beta"
sed 's/alpha/beta/g' "$CONF_DIR/alpha.env" >"$CONF_DIR/beta.env"
export FAKE_CURRENT="$INSTALL_ROOT/beta/current"
"$REL" --instance beta receive-tarball 20260103T000000Z-bad3 <"$T/tb/20260103T000000Z-bad3.tar.gz" >/dev/null
out="$("$REL" --instance beta activate 20260103T000000Z-bad3 2>&1)"
assert_contains "no earlier release" "$out" "no earlier release to go back to"
assert_eq "instances are separate" 20260101T000000Z-v1 "$(link current)"
sed -i 's/^RESEND_API_KEY=.*/RESEND_API_KEY=REPLACE_ME/' "$CONF_DIR/beta.env"
assert_fails "a REPLACE_ME setting stops activate" "$REL" --instance beta activate 20260103T000000Z-bad3

# mark-disposable: only a disposable instance, with the release named (or the current one); a
# refusal by the release fails the command.
assert_fails "mark-disposable refuses an instance that is not disposable" "$REL" --instance alpha mark-disposable 20260101T000000Z-v1
mkdir -p "$APP_HOME_BASE/delta"
sed 's/alpha/delta/g' "$CONF_DIR/alpha.env" >"$CONF_DIR/delta.env"
printf 'INSTANCE_DISPOSABLE=1\nREALM_HANDOFF_SECRET=REPLACE_ME\n' >>"$CONF_DIR/delta.env"
"$REL" --instance delta receive-tarball 20260101T000000Z-v1 <"$T/tb/20260101T000000Z-v1.tar.gz" >/dev/null
assert_fails "mark-disposable without a current release needs the id" "$REL" --instance delta mark-disposable
: >"$FAKE_LOG"
out="$("$REL" --instance delta mark-disposable 20260101T000000Z-v1 2>&1)" && ok || fail "mark-disposable: $out"
assert_contains "mark-disposable runs mark_disposable in the release" "$(cat "$FAKE_LOG")" \
  "20260101T000000Z-v1 eval case BezgelorDb.Release.mark_disposable() do :ok -> :ok; _refused -> System.halt(1) end"
out="$("$REL" --instance delta --dry-run mark-disposable 20260101T000000Z-v1 2>&1)"
assert_contains "mark-disposable dry run prints the eval" "$out" "[dry-run] run_release $INSTALL_ROOT/delta/releases/20260101T000000Z-v1 eval"
refuse_id=20260107T000000Z-refuse
d="$T/tb/$refuse_id"
mkdir -p "$d/bin" "$d/releases/0.1.0"
printf '#!/bin/sh\necho "refused: this database already has tables"\nexit 1\n' >"$d/bin/bezgelor"
chmod +x "$d/bin/bezgelor"
tar -czf "$T/tb/$refuse_id.tar.gz" -C "$d" .
"$REL" --instance delta receive-tarball "$refuse_id" <"$T/tb/$refuse_id.tar.gz" >/dev/null
assert_fails "mark-disposable fails when the release refuses" "$REL" --instance delta mark-disposable "$refuse_id"
out="$("$REL" --instance delta activate 20260101T000000Z-v1 2>&1)"
assert_contains "a REPLACE_ME handoff secret stops activate" "$out" "REALM_HANDOFF_SECRET in $CONF_DIR/delta.env is still REPLACE_ME"
assert_eq "refused activate: no current release" "" "$(basename "$(readlink "$INSTALL_ROOT/delta/current" 2>/dev/null)" 2>/dev/null)"

# A release's files are readable by the service's user whatever mode the tarball gives them: a
# release_info.json at 0600 (the mode mktemp gives) would leave the server without its build id.
perm_id=20260106T000000Z-perm
d="$T/tb/$perm_id"
mkdir -p "$d/bin" "$d/releases/0.1.0"
printf '#!/bin/sh\nexit 0\n' >"$d/bin/bezgelor"
chmod +x "$d/bin/bezgelor"
printf '{"commit":"abcdef1234567890"}\n' >"$d/releases/0.1.0/release_info.json"
chmod 600 "$d/releases/0.1.0/release_info.json"
tar -czf "$T/tb/$perm_id.tar.gz" -C "$d" .
"$REL" --instance alpha receive-tarball "$perm_id" <"$T/tb/$perm_id.tar.gz" >/dev/null 2>&1 && ok || fail "receive a release with a 0600 file"
perm_mode="$(stat -c %a "$INSTALL_ROOT/alpha/releases/$perm_id/releases/0.1.0/release_info.json" 2>/dev/null)"
if [ $(((0${perm_mode:-0}) & 4)) -ne 0 ]; then ok; else fail "installed release_info.json is not readable by others (mode ${perm_mode:-none})"; fi

# --- bezgelor-release hot ----------------------------------------------------------------------

section "bezgelor-release hot"
mkdir -p "$APP_HOME_BASE/gamma"
sed 's/alpha/gamma/g' "$CONF_DIR/alpha.env" >"$CONF_DIR/gamma.env"
export FAKE_CURRENT="$INSTALL_ROOT/gamma/current" HOT_SETTLE=0 HOT_HEALTH_WAIT=2
touch "$FAKE_DIR/active"

# A release with umbrella and dependency modules. Its bin/bezgelor stands in for the node: an
# `rpc ... rpc_release("DIR", ...)` makes the build the node reports the commit of DIR's
# release_info.json, unless $FAKE_DIR/rpc_fail exists.
make_hot_release() { # id commit [file content]...
  local id="$1" commit="$2" d="$T/hot/$1"
  shift 2
  mkdir -p "$d/bin" "$d/releases/0.1.0" "$d/lib/bezgelor_world-0.1.0/ebin" "$d/lib/bezgelor_world-0.1.0/priv" \
    "$d/lib/bezgelor_data-0.1.0/priv/data" "$d/lib/phoenix-1.8.15/ebin"
  # The same file in every release (it is part of the compared tree): the id comes from its path.
  cat >"$d/bin/bezgelor" <<'EOF'
#!/bin/sh
echo "$(basename "$(dirname "$(dirname "$0")")") $*" >>"$FAKE_LOG"
if [ "$1" = rpc ]; then
  [ -f "$FAKE_DIR/rpc_fail" ] && exit 1
  dir="$(printf '%s' "$2" | sed -n 's/.*rpc_release("\([^"]*\)".*/\1/p')"
  if [ -f "$FAKE_DIR/build_full" ]; then
    jq -r '.commit' "$dir/releases/0.1.0/release_info.json" >"$FAKE_DIR/build"
  else
    jq -r '.commit[0:10]' "$dir/releases/0.1.0/release_info.json" >"$FAKE_DIR/build"
  fi
fi
EOF
  chmod +x "$d/bin/bezgelor"
  printf '{"tag":null,"commit":"%s","build_time":"2026-10-26T00:00:00Z"}\n' "$commit" >"$d/releases/0.1.0/release_info.json"
  echo "[]." >"$d/releases/0.1.0/sys.config"
  echo "cookie" >"$d/releases/COOKIE"
  echo "world" >"$d/lib/bezgelor_world-0.1.0/ebin/Elixir.BezgelorWorld.Zone.beam"
  echo "notes" >"$d/lib/bezgelor_world-0.1.0/priv/release_notes.json"
  echo "[]" >"$d/lib/bezgelor_data-0.1.0/priv/data/quests.json"
  echo "phoenix" >"$d/lib/phoenix-1.8.15/ebin/Elixir.Phoenix.beam"
  while [ $# -gt 1 ]; do
    mkdir -p "$(dirname "$d/$1")"
    echo "$2" >"$d/$1"
    shift 2
  done
  tar -czf "$T/hot/$id.tar.gz" -C "$d" .
  "$REL" --instance gamma receive-tarball "$id" <"$T/hot/$id.tar.gz" >/dev/null
}
glink() { basename "$(readlink "$INSTALL_ROOT/gamma/$1" 2>/dev/null)" 2>/dev/null; }

make_hot_release 20261026T000000Z-h1 1111111111aaaaaaaaaa
"$REL" --instance gamma activate 20261026T000000Z-h1 >/dev/null 2>&1 && ok || fail "hot: first activate"
echo 1111111111 >"$FAKE_DIR/build"
assert_eq "commit prints the current release's commit" 1111111111aaaaaaaaaa "$("$REL" --instance gamma commit)"

make_hot_release 20261026T010000Z-h2 2222222222bbbbbbbbbb \
  lib/bezgelor_world-0.1.0/ebin/Elixir.BezgelorWorld.Zone.beam "world v2" \
  lib/bezgelor_world-0.1.0/ebin/Elixir.BezgelorWorld.New.beam "new" \
  lib/bezgelor_world-0.1.0/priv/release_notes.json "notes v2"
out="$("$REL" --instance gamma --dry-run hot 20261026T010000Z-h2 2>&1)"
assert_contains "hot dry run prints the load" "$out" "rpc_release(\"$INSTALL_ROOT/gamma/releases/20261026T010000Z-h2\""
assert_contains "hot dry run prints the link" "$out" "[dry-run] $INSTALL_ROOT/gamma/current -> releases/20261026T010000Z-h2"
assert_eq "hot dry run changes no link" 20261026T000000Z-h1 "$(glink current)"

: >"$FAKE_LOG"
out="$("$REL" --instance gamma hot 20261026T010000Z-h2 2>&1)" && ok || fail "hot load: $out"
assert_contains "hot: the running release loads the new one's modules" "$(cat "$FAKE_LOG")" \
  "20261026T000000Z-h1 rpc BezgelorWorld.HotDeploy.rpc_release(\"$INSTALL_ROOT/gamma/releases/20261026T010000Z-h2\", purge_wait_ms: 10000)"
assert_not_contains "hot: no restart" "$(cat "$FAKE_LOG")" "systemctl restart"
assert_not_contains "hot: no migration" "$(cat "$FAKE_LOG")" "migrate"
assert_eq "hot: current" 20261026T010000Z-h2 "$(glink current)"
assert_eq "hot: previous" 20261026T000000Z-h1 "$(glink previous)"
assert_contains "hot: the build is checked" "$out" "build 2222222222"

make_hot_release 20261026T020000Z-h3 3333333333cccccccccc lib/phoenix-1.8.15/ebin/Elixir.Phoenix.beam "phoenix v2"
out="$("$REL" --instance gamma hot 20261026T020000Z-h3 2>&1)"
assert_eq "hot: a changed dependency exits 3" 3 "$?"
assert_contains "hot: names the dependency" "$out" "lib/phoenix-1.8.15/ebin/Elixir.Phoenix.beam: outside the bezgelor_* applications"
make_hot_release 20261026T030000Z-h4 4444444444dddddddddd lib/bezgelor_data-0.1.0/priv/data/quests.json '[{"id":1}]' \
  releases/0.1.0/sys.config '[{a,1}].'
out="$("$REL" --instance gamma hot 20261026T030000Z-h4 2>&1)"
assert_contains "hot: static data needs a restart" "$out" "quests.json: static game data"
assert_contains "hot: configuration needs a restart" "$out" "releases/0.1.0/sys.config: outside"
assert_eq "hot: refused, current unchanged" 20261026T010000Z-h2 "$(glink current)"

touch "$FAKE_DIR/rpc_fail"
make_hot_release 20261026T040000Z-h5 5555555555eeeeeeeeee lib/bezgelor_world-0.1.0/ebin/Elixir.BezgelorWorld.Zone.beam "world v5"
out="$("$REL" --instance gamma hot 20261026T040000Z-h5 2>&1)"
assert_eq "hot: a refused load fails the command" 1 "$?"
assert_contains "hot: says the old release still runs" "$out" "20261026T010000Z-h2 is still running"
assert_eq "hot: refused load, current unchanged" 20261026T010000Z-h2 "$(glink current)"
rm -f "$FAKE_DIR/rpc_fail"

: >"$FAKE_LOG"
make_hot_release 20261026T050000Z-h6 sick666666ffffffffff lib/bezgelor_world-0.1.0/ebin/Elixir.BezgelorWorld.Zone.beam "world v6"
out="$("$REL" --instance gamma hot 20261026T050000Z-h6 2>&1)"
assert_eq "hot: an unhealthy load fails the command" 1 "$?"
assert_contains "hot: the current release's modules are loaded again" "$(cat "$FAKE_LOG")" \
  "rpc_release(\"$INSTALL_ROOT/gamma/releases/20261026T010000Z-h2\""
assert_contains "hot: says so" "$out" "were loaded again, without a restart"
assert_not_contains "hot: no restart needed" "$(cat "$FAKE_LOG")" "systemctl restart"
assert_eq "hot: unhealthy, current unchanged" 20261026T010000Z-h2 "$(glink current)"
assert_eq "hot: the node reports the old build again" 2222222222 "$(cat "$FAKE_DIR/build")"

# The node reports the full commit: the check compares the commit it names, not only the ten
# characters. Before, the expected ten characters never equalled the full commit: the load was
# rolled back.
make_hot_release 20261026T060000Z-h7 7777777777ffffffffffffffffffffffffffffff
touch "$FAKE_DIR/build_full"
out="$("$REL" --instance gamma hot 20261026T060000Z-h7 2>&1)" && ok || fail "hot: a full commit reported: $out"
rm -f "$FAKE_DIR/build_full"
assert_eq "hot: a full commit reported is accepted: current" 20261026T060000Z-h7 "$(glink current)"
assert_eq "hot: the node reports the full commit" 7777777777ffffffffffffffffffffffffffffff "$(cat "$FAKE_DIR/build")"
rm -f "$FAKE_DIR/active" "$FAKE_DIR/build"

# --- bezgelor-deploy-hot -----------------------------------------------------------------------

section "bezgelor-deploy-hot"
# ssh stands in for the testing server: it answers /health with the build in $FAKE_DIR/build and
# logs everything else. Only the dry run and the restart path are run: they change nothing on the
# server and nothing in the repository. The commits are examples from this repository's history.
cat >"$T/bin/ssh" <<'EOF'
#!/bin/sh
case "$*" in
  *"/health"*) printf '{"status":"ok","build":"%s"}' "$(cat "$FAKE_DIR/build" 2>/dev/null)" ;;
  *) echo "ssh $*" >>"$FAKE_LOG"; cat >/dev/null ;;
esac
EOF
chmod +x "$T/bin/ssh"
HOT="$repo/deploy/bin/bezgelor-deploy-hot"
if git -C "$repo" rev-parse --verify --quiet b3095e60f^{commit} >/dev/null &&
  git -C "$repo" rev-parse --verify --quiet 2611e35c6^{commit} >/dev/null; then
  : >"$FAKE_LOG"
  git -C "$repo" rev-parse --short=10 b3095e60f~1 >"$FAKE_DIR/build"
  out="$("$HOT" --host tester@server.example --dry-run b3095e60f 2>&1)" && ok || fail "deploy-hot dry run: $out"
  assert_contains "deploy-hot: the running build is read from /health" "$out" "server runs $(cat "$FAKE_DIR/build")"
  assert_contains "deploy-hot: the cone fix classifies as HOT" "$out" "HOT"
  assert_contains "deploy-hot: names the module" "$out" "modules: BezgelorWorld.Spell.Caster"
  assert_contains "deploy-hot: dry run prints the load" "$out" "BezgelorWorld.HotDeploy.rpc_dev("
  assert_eq "deploy-hot: dry run sends nothing" "" "$(cat "$FAKE_LOG")"

  git -C "$repo" rev-parse --short=10 2611e35c6~1 >"$FAKE_DIR/build"
  out="$("$HOT" --host tester@server.example 2611e35c6 2>&1)"
  assert_eq "deploy-hot: a data change exits 3" 3 "$?"
  assert_contains "deploy-hot: says why" "$out" "guess_index.json: static game data"
  assert_eq "deploy-hot: the restart path sends nothing" "" "$(cat "$FAKE_LOG")"
  out="$("$HOT" --host tester@server.example --fallback "echo restart-deploy" 2611e35c6 2>&1)"
  assert_contains "deploy-hot: runs the fallback with the commit" "$out" "restart-deploy 2611e35c6"
  out="$("$HOT" --host tester@server.example --hot-only --fallback "echo restart-deploy" 2611e35c6 2>&1)"
  assert_not_contains "deploy-hot: --hot-only never falls back" "$out" "restart-deploy 2611e35c6"
  assert_contains "deploy-hot: --hot-only says so" "$out" "stopped (--hot-only)"

  git -C "$repo" rev-parse --short=10 b3095e60f >"$FAKE_DIR/build"
  out="$("$HOT" --host tester@server.example b3095e60f 2>&1)" && ok || fail "deploy-hot: same commit"
  assert_contains "deploy-hot: nothing to do on the running commit" "$out" "nothing to do"
  echo unknown >"$FAKE_DIR/build"
  out="$("$HOT" --host tester@server.example b3095e60f 2>&1)"
  assert_eq "deploy-hot: an unknown running build exits 3" 3 "$?"
  rm -f "$FAKE_DIR/build"
else
  echo "(skipped: the example commits are not in this checkout)"
fi

# The whole hot path against stand-ins for the server: a docs-only HOT change, where `mix compile`
# is killed once (exit 137, the kernel's out-of-memory kill: the 18:31 failure of f659947ef on the
# testing server) or the load fails once. It must still load without a restart; a step that fails
# twice must name itself and only then fall back. The repository is a scratch one.
section "bezgelor-deploy-hot, server stand-ins"
HR="$T/hotrepo"
HH="$T/hothome"
mkdir -p "$HR/docs/community" "$HR/tools/deploy" "$HH/bezgelor" "$HH/.config/bezgelor" "$T/hotbin"
cp "$repo/tools/deploy/hot_check.py" "$HR/tools/deploy/"
echo RELEASE_COOKIE=abc >"$HH/.config/bezgelor/node.env"
hg() { git -C "$HR" -c user.name=t -c user.email=t@example.org "$@"; }
hg init -q
printf 'one\n' >"$HR/docs/community/why-elixir.md"
hg add -A >/dev/null && hg commit -q -m base
printf 'two\n' >"$HR/docs/community/why-elixir.md"
hg commit -q -am "docs only"
HBASE="$(hg rev-parse --short=10 HEAD~1)"
HNEW="$(hg rev-parse HEAD)"
cat >"$T/hotbin/ssh" <<'EOF'
#!/bin/sh
# The health read and the checkout answer like the server; the compile-and-load script runs here.
last=""
for a; do last="$a"; done
case "$last" in
  *"/health"*) printf '{"status":"ok","build":"%s"}' "$(cat "$FAKE_DIR/build")" ;;
  *"node.env"*) HOME="$FAKE_HOME" exec bash -c "$last" ;;
  *) echo "ssh $last" >>"$FAKE_LOG"; cat >/dev/null ;;
esac
EOF
printf '#!/bin/sh\nexit 0\n' >"$T/hotbin/scp"
# Fails the first $FAKE_DIR/mix_fail runs with the given status, then succeeds.
cat >"$T/hotbin/mix" <<'EOF'
#!/bin/sh
n=$(cat "$FAKE_DIR/mix_fail" 2>/dev/null || echo 0)
echo "mix $*" >>"$FAKE_LOG"
if [ "$n" -gt 0 ]; then echo $((n - 1)) >"$FAKE_DIR/mix_fail"; exit "${FAKE_MIX_STATUS:-137}"; fi
echo "Generated bezgelor_portal app"
EOF
# The node's rpc_dev: fails the first $FAKE_DIR/rpc_fail calls, then moves the build.
cat >"$T/hotbin/elixir" <<'EOF'
#!/bin/sh
n=$(cat "$FAKE_DIR/rpc_fail" 2>/dev/null || echo 0)
echo "elixir rpc" >>"$FAKE_LOG"
if [ "$n" -gt 0 ]; then echo $((n - 1)) >"$FAKE_DIR/rpc_fail"; echo "still running old code (not loaded)"; exit 1; fi
for a; do case "$a" in *rpc_dev*) sha="$(printf '%s' "$a" | sed 's/.*rpc_dev("\([0-9a-f]*\)".*/\1/')" ;; esac; done
printf '%s' "$sha" | cut -c1-10 >"$FAKE_DIR/build"
echo "loaded: Fake"
EOF
cat >"$T/hotbin/curl" <<'EOF'
#!/bin/sh
printf '{"status":"ok","build":"%s"}' "$(cat "$FAKE_DIR/build")"
EOF
chmod +x "$T"/hotbin/*
export FAKE_HOME="$HH" BEZGELOR_HOT_RETRY_WAIT=0
hot_run() { # extra options...: the deploy of HNEW, build reset to the base
  : >"$FAKE_LOG"
  printf '%s' "$HBASE" >"$FAKE_DIR/build"
  PATH="$T/hotbin:$PATH" TMPDIR="$T" "$HOT" --repo "$HR" --host tester@server.example "$@" "$HNEW" 2>&1
}

rm -f "$FAKE_DIR/mix_fail" "$FAKE_DIR/rpc_fail"
out="$(hot_run --fallback "echo restart-deploy")" && ok || fail "hot path, nothing failing: $out"
assert_contains "hot path: loads" "$out" "hot loaded ${HNEW:0:10}"
assert_not_contains "hot path: no restart" "$out" "restart-deploy"

echo 1 >"$FAKE_DIR/mix_fail"
out="$(hot_run --fallback "echo restart-deploy")" && ok || fail "compile killed once: $out"
assert_contains "compile killed once: says which step" "$out" "step compile: mix compile exited 137 (killed: out of memory?)"
assert_contains "compile killed once: loads without a restart" "$out" "hot loaded ${HNEW:0:10}"
assert_not_contains "compile killed once: no fallback" "$out" "restart-deploy"
assert_eq "compile killed once: compiled twice" 2 "$(grep -c '^mix compile' "$FAKE_LOG")"

echo 1 >"$FAKE_DIR/rpc_fail"
out="$(hot_run --fallback "echo restart-deploy")" && ok || fail "load refused once: $out"
assert_contains "load refused once: says which step" "$out" "step load: the node refused or failed the load"
assert_contains "load refused once: loads without a restart" "$out" "hot loaded ${HNEW:0:10}"
assert_not_contains "load refused once: no fallback" "$out" "restart-deploy"

echo 5 >"$FAKE_DIR/mix_fail"
out="$(hot_run --hot-only)"
assert_eq "compile failing twice: exit 4" 4 "$?"
assert_contains "compile failing twice: names the step" "$out" "step compile: mix compile failed twice (exit 137)"
out="$(hot_run --fallback "echo restart-deploy")"
assert_contains "compile failing twice: only then the fallback" "$out" "restart-deploy ${HNEW}"
rm -f "$FAKE_DIR/mix_fail"

echo 5 >"$FAKE_DIR/rpc_fail"
out="$(hot_run --hot-only)"
assert_eq "load failing twice: exit 4" 4 "$?"
assert_contains "load failing twice: names the step" "$out" "step load: the node did not load the modules twice"
rm -f "$FAKE_DIR/rpc_fail" "$FAKE_DIR/build"
rm -f "$T/bin/ssh"

# --- bezgelor-instance -----------------------------------------------------------------------

section "bezgelor-instance"
INST="$repo/deploy/bin/bezgelor-instance"
export TEMPLATE_DIR="$repo/deploy" CADDY_SITES_DIR="$T/caddy" SYSTEMD_DIR="$T/systemd" SET_OWNERS=0
export PSQL_CMD="$T/bin/psql"
rm -rf "$CONF_DIR" "$INSTALL_ROOT" "$APP_HOME_BASE"
mkdir -p "$CONF_DIR"
: >"$FAKE_LOG"

out="$("$INST" add production --host prod.example --www --auth --public-address 192.0.2.10 --dry-run 2>&1)"
assert_contains "dry run names the env file" "$out" "write $CONF_DIR/production.env"
assert_contains "dry run names the caddy site" "$out" "$CADDY_SITES_DIR/production.caddy"
assert_contains "dry run enables the unit" "$out" "enable bezgelor@production.service"
assert_contains "dry run opens the ports" "$out" "ufw allow 24000/tcp"
assert_eq "dry run creates nothing" "" "$(ls "$CONF_DIR" 2>/dev/null)$(ls "$T/caddy" 2>/dev/null)"

out="$("$INST" add production --host prod.example --www --auth --public-address 192.0.2.10 2>&1)" && ok || fail "add production: $out"
P="$CONF_DIR/production.env"
for line in PHX_HOST=prod.example PORT=4000 API_PORT=4002 METRICS_PORT=9568 WORLD_PORT=24000 REALM_ID=1 START_AUTH=on START_REALM=on \
  WORLD_PUBLIC_ADDRESS=192.0.2.10 RELEASE_NODE=bezgelor_production 'REALM_NAME="Bezgelor"'; do
  assert_contains "production env: $line" "$(cat "$P")" "$line"
done
assert_eq "no placeholder is left in the env file" "" "$(grep -E '@[A-Z_]+@' "$P")"
assert_eq "env file is private" 640 "$(stat -c %a "$P")"
assert_contains "database url names the instance's database" "$(cat "$P")" "/bezgelor_production"
assert_contains "caddy proxies the portal" "$(cat "$T/caddy/production.caddy")" "reverse_proxy 127.0.0.1:4000"
assert_contains "caddy redirects www" "$(cat "$T/caddy/production.caddy")" "www.prod.example"
# The game client's crash reports come over plain HTTP and are lost on a redirect (GitHub #2499).
plain="$(sed -n '/^http:\/\/prod.example {$/,/^}$/p' "$T/caddy/production.caddy")"
assert_contains "plain http: crash reports by POST only" "$plain" "method POST"
assert_contains "plain http: crash reports on their path only" "$plain" "path /errors.php"
assert_contains "plain http: crash reports reach the portal" "$plain" "reverse_proxy 127.0.0.1:4000 {"
assert_contains "plain http: the portal does not redirect them" "$plain" "header_up X-Forwarded-Proto https"
assert_contains "plain http: the rest goes to https" "$plain" "redir https://prod.example{uri} 308"
assert_eq "plain http: one way to the portal" 1 "$(printf '%s\n' "$plain" | grep -c reverse_proxy)"
assert_contains "the role and database were created" "$(cat "$FAKE_LOG")" "CREATE DATABASE"
assert_contains "timers enabled" "$(cat "$FAKE_LOG")" "enable --now bezgelor-backup@production.timer bezgelor-health@production.timer"
secret1="$(sed -n 's/^SECRET_KEY_BASE=//p' "$P")"

out="$("$INST" add testing --host test.example --public-address 192.0.2.10 --cpu-weight 300 --memory-max 3G 2>&1)" && ok || fail "add testing: $out"
TST="$CONF_DIR/testing.env"
for line in PORT=4010 API_PORT=4012 METRICS_PORT=9569 WORLD_PORT=24001 REALM_ID=2 START_AUTH=off START_REALM=off RELEASE_NODE=bezgelor_testing 'REALM_NAME="Bezgelor testing"'; do
  assert_contains "testing env: $line" "$(cat "$TST")" "$line"
done
assert_not_contains "secrets are per instance" "$(cat "$TST")" "$secret1"
assert_not_contains "no www for testing" "$(cat "$T/caddy/testing.caddy")" "www."
assert_contains "limits drop-in" "$(cat "$SYSTEMD_DIR/bezgelor@testing.service.d/limits.conf")" "MemoryMax=3G"
assert_fails "a second login server on the same ports" "$INST" add other --host o.example --auth --public-address 192.0.2.10
assert_fails "a missing host" "$INST" add nohost --public-address 192.0.2.10
assert_fails "a bad instance name" "$INST" add "Bad_Name" --host x.example
assert_fails "a port in use" "$INST" add dup --host d.example --world-port 24000 --public-address 192.0.2.10
assert_fails "a metrics port in use" "$INST" add dup --host d.example --metrics-port 9568 --public-address 192.0.2.10
assert_not_contains "the metrics port is never opened in the firewall" "$(cat "$FAKE_LOG")" "ufw allow 956"
before="$(cat "$P")"
"$INST" add production --host prod.example --www --auth --public-address 192.0.2.10 >/dev/null 2>&1 && ok || fail "add again"
assert_eq "an existing env file is kept" "$before" "$(cat "$P")"
assert_contains "list shows both" "$("$INST" list 2>&1)" "testing"

# Grafana in the admin area: a route only when the settings file names GRAFANA_UPSTREAM.
section "bezgelor-instance: Grafana behind the portal's sign-in"
site="$T/caddy/production.caddy"
assert_not_contains "no Grafana route by default" "$(cat "$site")" "grafana"
assert_eq "the default site is the template without its optional blocks" \
  "$(sed -e '/^# \(BEGIN\|END\) www$/d' -e '/^# BEGIN grafana$/,/^# END grafana$/d' -e 's|@INSTANCE@|production|g' \
    -e 's|@HOST@|prod.example|g' -e 's|@PORTAL_PORT@|4000|g' "$repo/deploy/caddy-site.tmpl")" "$(cat "$site")"
printf 'GRAFANA_UPSTREAM=192.0.2.20:3000\n' >>"$P"
out="$("$INST" add production --host prod.example --www --auth --public-address 192.0.2.10 --dry-run 2>&1)"
assert_contains "dry run names the Grafana route" "$out" "/admin/grafana/ -> 192.0.2.20:3000"
"$INST" add production --host prod.example --www --auth --public-address 192.0.2.10 >/dev/null 2>&1 && ok || fail "add with Grafana"
g="$(cat "$site")"
assert_contains "grafana: the paths" "$g" "@grafana path /admin/grafana /admin/grafana/*"
assert_contains "grafana: asks the portal" "$g" "forward_auth 127.0.0.1:4000 {"
assert_contains "grafana: the check" "$g" "uri /admin/grafana-auth"
assert_contains "grafana: copies the answer's headers" "$g" "copy_headers X-Webauth-User X-Webauth-Email X-Webauth-Name X-Webauth-Role"
for h in User Email Name Role; do
  assert_contains "grafana: drops the visitor's X-Webauth-$h" "$g" "request_header -X-Webauth-$h"
done
assert_contains "grafana: proxies to the upstream" "$g" "reverse_proxy 192.0.2.20:3000"
assert_contains "grafana: the portal is still proxied" "$g" "reverse_proxy 127.0.0.1:4000"
assert_eq "grafana: the headers are dropped before the check" 1 \
  "$(printf '%s\n' "$g" | awk '/request_header -X-Webauth-Role/{r=NR} /forward_auth/{f=NR} END{print (r && f && r < f) ? 1 : 0}')"
assert_eq "grafana: the Grafana route comes before the portal's" 1 \
  "$(printf '%s\n' "$g" | awk '/handle @grafana/{h=NR} /reverse_proxy 127.0.0.1:4000/{p=NR} END{print (h && p && h < p) ? 1 : 0}')"
assert_eq "grafana: no placeholder or marker is left" "" "$(printf '%s\n' "$g" | grep -E '@[A-Z_]+@|^# (BEGIN|END) ')"
if caddy version >/dev/null 2>&1; then
  if caddy adapt --adapter caddyfile --config "$site" >/dev/null 2>&1; then ok; else fail "caddy adapt the site with Grafana"; fi
fi
printf 'GRAFANA_UPSTREAM=grafana host:3000/x\n' >>"$P"
assert_fails "a GRAFANA_UPSTREAM that is not host:port" "$INST" add production --host prod.example --www --auth --public-address 192.0.2.10
sed -i '/^GRAFANA_UPSTREAM=/d' "$P"
"$INST" add production --host prod.example --www --auth --public-address 192.0.2.10 >/dev/null 2>&1 && ok || fail "add without Grafana again"
assert_not_contains "the Grafana route goes with the setting" "$(cat "$site")" "grafana"

# A disposable test world (Arboria): its settings, its units, no backups.
section "bezgelor-instance: a disposable test world"
assert_fails "--disposable with --auth" "$INST" add bad --host b.example --disposable --auth --auth-port 6601 --realm-port 23116 --public-address 192.0.2.10
assert_fails "--disposable named production" "$INST" add production --host p.example --disposable --public-address 192.0.2.10
: >"$FAKE_LOG"
out="$("$INST" add arboria --host arboria.example --public-address 192.0.2.10 --realm-name Arboria --disposable --no-website --memory-max 3G --cpu-weight 50 --dry-run 2>&1)"
assert_contains "disposable dry run: the handoff settings" "$out" "INSTANCE_DISPOSABLE=1 REALM_HANDOFF_SECRET=REPLACE_ME"
assert_contains "disposable dry run: the drop-in" "$out" "disposable.conf (OOMScoreAdjust=800"
assert_contains "disposable dry run: no website" "$out" "PHX_SERVER off"
assert_eq "disposable dry run creates nothing" "" "$(ls "$CONF_DIR/arboria.env" "$SYSTEMD_DIR/bezgelor@arboria.service.d" 2>/dev/null)"
out="$("$INST" add arboria --host arboria.example --public-address 192.0.2.10 --realm-name Arboria --disposable --no-website --memory-max 3G --cpu-weight 50 2>&1)" && ok || fail "add arboria: $out"
A="$CONF_DIR/arboria.env"
for line in INSTANCE_NAME=arboria INSTANCE_DISPOSABLE=1 REALM_HANDOFF_SECRET=REPLACE_ME HANDOFF_URL=http://127.0.0.1:4003 \
  START_AUTH=off START_REALM=off REALM_ID=3 WORLD_PORT=24002 'REALM_NAME="Arboria"' RELEASE_NODE=bezgelor_arboria; do
  assert_contains "arboria env: $line" "$(cat "$A")" "$line"
done
assert_eq "no website: no PHX_SERVER line" 0 "$(grep -c '^PHX_SERVER=' "$A")"
assert_eq "no website: no Caddy site" "" "$(ls "$T/caddy/arboria.caddy" 2>/dev/null)"
assert_contains "arboria: OOM victim first" "$(cat "$SYSTEMD_DIR/bezgelor@arboria.service.d/disposable.conf")" "OOMScoreAdjust=800"
assert_contains "arboria: memory cap" "$(cat "$SYSTEMD_DIR/bezgelor@arboria.service.d/limits.conf")" "MemoryMax=3G"
assert_contains "arboria: health timer" "$(cat "$FAKE_LOG")" "enable --now bezgelor-health@arboria.timer"
assert_not_contains "arboria: no backup timers" "$(cat "$FAKE_LOG")" "bezgelor-backup@arboria.timer"
assert_eq "arboria: a new, empty database" "0 " "$(cat "$FAKE_DIR/pg_db_bezgelor_arboria")"

# wipe: refusals, each before anything changes.
section "bezgelor-instance wipe"
cat >"$T/bin/fake-release" <<'EOF'
#!/bin/sh
# bezgelor-release: mark-disposable marks the database $FAKE_MARK_DB (unset: marks nothing, as
# when mark_disposable refuses).
echo "release $*" >>"$FAKE_LOG"
case "$*" in
  *mark-disposable*)
    [ -z "${FAKE_MARK_FAIL:-}" ] || exit 1
    if [ -n "${FAKE_MARK_DB:-}" ]; then echo "0 bezgelor:disposable" >"$FAKE_DIR/pg_db_$FAKE_MARK_DB"; fi
    ;;
esac
EOF
chmod +x "$T/bin/fake-release"
export RELEASE_CMD="$T/bin/fake-release"
unchanged() { # name: nothing was stopped, dropped, created, marked or activated
  local log_text
  log_text="$(cat "$FAKE_LOG")"
  assert_not_contains "$1: nothing stopped" "$log_text" "systemctl stop"
  assert_not_contains "$1: nothing dropped" "$log_text" "DROP DATABASE"
  assert_not_contains "$1: nothing created" "$log_text" "CREATE DATABASE"
  assert_not_contains "$1: no release run" "$log_text" "release --instance"
}
mkdir -p "$INSTALL_ROOT/arboria/releases/r1/bin"
printf '#!/bin/sh\nexit 0\n' >"$INSTALL_ROOT/arboria/releases/r1/bin/bezgelor"
chmod +x "$INSTALL_ROOT/arboria/releases/r1/bin/bezgelor"

: >"$FAKE_LOG"
out="$("$INST" wipe testing --release r1 --yes 2>&1)"
assert_contains "wipe refuses an instance not marked disposable" "$out" "testing is not disposable"
echo INSTANCE_DISPOSABLE=1 >>"$P"
out="$("$INST" wipe production --release r1 --yes 2>&1)"
assert_contains "wipe refuses the instance with the login servers" "$out" "runs the login servers"
sed -i '/^INSTANCE_DISPOSABLE=1$/d' "$P"
out="$("$INST" wipe arboria --release r1 --yes 2>&1)"
assert_contains "wipe refuses a REPLACE_ME setting" "$out" "RESEND_API_KEY in $A is still REPLACE_ME"
sed -i 's/^RESEND_API_KEY=.*/RESEND_API_KEY=re_unused/' "$A"
out="$("$INST" wipe arboria --release r1 --yes 2>&1)"
assert_contains "wipe refuses a REPLACE_ME secret" "$out" "REALM_HANDOFF_SECRET in $A is still REPLACE_ME"
sed -i "s/^REALM_HANDOFF_SECRET=.*/REALM_HANDOFF_SECRET=$(printf 'x%.0s' $(seq 32))/" "$A" # a stand-in, 32 characters
out="$("$INST" wipe arboria --yes 2>&1)"
assert_contains "wipe without a current release wants --release" "$out" "has no current release"
assert_fails "wipe wants --yes" "$INST" wipe arboria --release r1
assert_fails "wipe refuses a release that is not installed" "$INST" wipe arboria --release r9 --yes
# The review's R1 case: a settings file copied from live names live's database.
cp "$A" "$A.bak"
live_url="$(grep '^DATABASE_URL=' "$P")"
sed -i "s|^DATABASE_URL=.*|$live_url|" "$A"
echo "250 " >"$FAKE_DIR/pg_db_bezgelor_production"
out="$("$INST" wipe arboria --release r1 --yes 2>&1)"
assert_contains "wipe refuses live's database named in the test world's settings" "$out" "also named by $P"
mv "$A.bak" "$A"
cp "$A" "$A.bak"
sed -i 's|@127.0.0.1:5432/|@db.example:5432/|' "$A"
out="$("$INST" wipe arboria --release r1 --yes 2>&1)"
assert_contains "wipe refuses a database on another host" "$out" "names the database host db.example"
mv "$A.bak" "$A"
# A database in use that is not marked (live's, under another name, or one restored by hand).
echo "42 " >"$FAKE_DIR/pg_db_bezgelor_arboria"
out="$("$INST" wipe arboria --release r1 --yes 2>&1)"
assert_contains "wipe refuses a database with tables and no marker" "$out" "has 42 tables and no disposable marker"
unchanged "refusals"
assert_eq "the refused database is still there" "42 " "$(cat "$FAKE_DIR/pg_db_bezgelor_arboria")"
assert_eq "live's database is still there" "250 " "$(cat "$FAKE_DIR/pg_db_bezgelor_production")"

# The first start of a new test world: the empty database add made, an installed release.
echo "0 " >"$FAKE_DIR/pg_db_bezgelor_arboria"
: >"$FAKE_LOG"
out="$("$INST" --dry-run wipe arboria --release r1 2>&1)" && ok || fail "wipe dry run: $out"
assert_contains "wipe dry run: drop" "$out" "[dry-run] drop database bezgelor_arboria"
assert_contains "wipe dry run: create" "$out" "[dry-run] create database bezgelor_arboria (owner bezgelor_arboria)"
assert_contains "wipe dry run: mark" "$out" "[dry-run] $RELEASE_CMD --instance arboria mark-disposable r1"
assert_contains "wipe dry run: activate" "$out" "[dry-run] $RELEASE_CMD --instance arboria activate r1"
unchanged "wipe dry run"

: >"$FAKE_LOG"
out="$(FAKE_MARK_DB=bezgelor_arboria "$INST" wipe arboria --release r1 --yes 2>&1)" && ok || fail "wipe first start: $out"
line_of() { grep -n -F -- "$1" "$FAKE_LOG" | head -n1 | cut -d: -f1; }
l_stop="$(line_of "systemctl stop bezgelor@arboria.service")"
l_drop="$(line_of "DROP DATABASE IF EXISTS %I WITH (FORCE)")"
l_create="$(line_of "CREATE DATABASE %I OWNER %I")"
l_mark="$(line_of "release --instance arboria mark-disposable r1")"
l_activate="$(line_of "release --instance arboria activate r1")"
if [ -n "$l_stop" ] && [ -n "$l_activate" ] && [ "$l_stop" -lt "$l_drop" ] && [ "$l_drop" -lt "$l_create" ] &&
  [ "$l_create" -lt "$l_mark" ] && [ "$l_mark" -lt "$l_activate" ]; then ok; else
  fail "wipe order: stop $l_stop, drop $l_drop, create $l_create, mark $l_mark, activate (migrate) $l_activate"
fi
assert_eq "wipe: the new database is marked" "0 bezgelor:disposable" "$(cat "$FAKE_DIR/pg_db_bezgelor_arboria")"
assert_not_contains "wipe leaves the other instances alone" "$(cat "$FAKE_LOG")" "production"

# mark_disposable refused (nothing marked): no migration on the unmarked database.
: >"$FAKE_LOG"
out="$("$INST" wipe arboria --release r1 --yes 2>&1)"
assert_contains "wipe stops when the database is not marked" "$out" "is not marked disposable after mark-disposable"
assert_not_contains "no activate on an unmarked database" "$(cat "$FAKE_LOG")" "activate r1"
: >"$FAKE_LOG"
out="$(FAKE_MARK_FAIL=1 "$INST" wipe arboria --release r1 --yes 2>&1)"
assert_contains "wipe stops when mark-disposable refuses" "$out" "mark-disposable refused (above)"
assert_not_contains "no activate after a refused mark" "$(cat "$FAKE_LOG")" "activate r1"

# A wipe of a running test world: its marked database in use, the current release.
echo "120 bezgelor:disposable" >"$FAKE_DIR/pg_db_bezgelor_arboria"
ln -sfn releases/r1 "$INSTALL_ROOT/arboria/current"
: >"$FAKE_LOG"
out="$(FAKE_MARK_DB=bezgelor_arboria "$INST" wipe arboria --yes 2>&1)" && ok || fail "wipe a running test world: $out"
assert_contains "wipe: the current release again" "$(cat "$FAKE_LOG")" "release --instance arboria activate r1"
assert_eq "wipe: an empty marked database" "0 bezgelor:disposable" "$(cat "$FAKE_DIR/pg_db_bezgelor_arboria")"

# remove: the same refusals; then everything of the instance goes, nothing else.
section "bezgelor-instance remove"
: >"$FAKE_LOG"
assert_fails "remove refuses an instance not marked disposable" "$INST" remove testing --yes
assert_fails "remove wants --yes" "$INST" remove arboria
out="$("$INST" remove arboria --dry-run 2>&1)" && ok || fail "remove dry run: $out"
assert_contains "remove dry run: drop" "$out" "drop database bezgelor_arboria and role bezgelor_arboria"
assert_eq "remove dry run keeps the settings" 1 "$([ -f "$A" ] && echo 1)"
assert_not_contains "remove dry run drops nothing" "$(cat "$FAKE_LOG")" "DROP"
out="$("$INST" remove arboria --yes 2>&1)" && ok || fail "remove: $out"
log_text="$(cat "$FAKE_LOG")"
assert_contains "remove stops and disables the unit" "$log_text" "disable --now bezgelor@arboria.service bezgelor-health@arboria.timer"
assert_contains "remove drops the role" "$log_text" "DROP ROLE IF EXISTS %I"
assert_contains "remove closes the world port" "$log_text" "ufw delete allow 24002/tcp"
assert_eq "remove deletes the settings, releases and drop-ins" "" \
  "$(ls "$A" "$INSTALL_ROOT/arboria" "$SYSTEMD_DIR/bezgelor@arboria.service.d" 2>/dev/null)"
assert_not_contains "remove leaves the other instances alone" "$log_text" "production"
assert_eq "remove leaves live's database" "250 " "$(cat "$FAKE_DIR/pg_db_bezgelor_production")"
unset RELEASE_CMD

# The marker the shell checks is the one the server writes.
section "the disposable marker"
m_shell="$(sed -n 's/^DISPOSABLE_MARKER="\(.*\)"$/\1/p' "$INST")"
m_elixir="$(sed -n 's/^  @marker "\(.*\)"$/\1/p' "$repo/apps/bezgelor_db/lib/bezgelor_db/database_identity.ex")"
assert_eq "bezgelor-instance and BezgelorDb.DatabaseIdentity agree on the marker" "$m_elixir" "$m_shell"

# --- bezgelor-backup -------------------------------------------------------------------------

section "bezgelor-backup"
BK="$repo/deploy/bin/bezgelor-backup"
mkdir -p "$T/backups"
printf 'BACKUP_DIR=%s\nBACKUP_KEEP_DAYS=7\nBACKUP_KEEP_MIN=3\n' "$T/backups" >"$CONF_DIR/backup.env"
mkdir -p "$T/backups/testing"
for d in 40 35 30 25 20; do
  f="$T/backups/testing/testing-2026090${d%?}T000000Z-$d.dump"
  : >"$f"
  touch -d "$d days ago" "$f"
done
out="$("$BK" --instance testing --dry-run dump 2>&1)"
assert_contains "dumps the instance's database" "$out" "pg_dump --format=custom --compress=6"
assert_contains "database name from DATABASE_URL" "$out" "bezgelor_testing"
assert_contains "dump goes under the instance" "$out" "$T/backups/testing/testing-"
assert_contains "retention deletes the oldest" "$out" "rm -f $T/backups/testing/testing-2026090"
assert_eq "keeps the newest three (two old ones are deleted)" 2 "$(grep -c 'retention: deleting' <<<"$out")"
assert_contains "warns that the copy is local" "$out" "BACKUP_COPY_COMMAND is not set"
assert_fails "an unknown instance" "$BK" --instance nope --dry-run dump
dump20="$(ls "$T"/backups/testing/*-20.dump)"
out="$("$BK" --instance testing --dry-run restore "$dump20" --yes 2>&1)"
assert_contains "restore replaces the instance's database" "$out" "createdb --owner=bezgelor_testing --encoding=UTF8 --template=template0 bezgelor_testing"
out="$("$BK" --instance testing --dry-run verify "$dump20" 2>&1)"
assert_contains "verify uses a scratch database" "$out" "bezgelor_testing_restore_check"

# --- bezgelor-offsite ------------------------------------------------------------------------

section "bezgelor-offsite"
OS="$repo/deploy/bin/bezgelor-offsite"
OSDIR="$T/offsite"
mkdir -p "$OSDIR/conf" "$OSDIR/bin"
cat >"$OSDIR/bin/restic" <<'EOF2'
#!/bin/sh
echo "restic $* repo=$RESTIC_REPOSITORY" >>"$FAKE_LOG"
case "$1" in
  cat) [ -f "$FAKE_DIR/restic-initialized" ] && exit 0 || exit 1 ;;
  init) touch "$FAKE_DIR/restic-initialized" ;;
  restore)
    target=""
    while [ $# -gt 0 ]; do
      [ "$1" = --target ] && target="$2"
      shift
    done
    mkdir -p "$target$OFFSITE_DUMP_DIR"
    cp "$OFFSITE_DUMP_SRC" "$target$OFFSITE_DUMP_DIR/$OFFSITE_DUMP_NAME"
    ;;
esac
exit 0
EOF2
cat >"$OSDIR/bin/bezgelor-backup" <<'EOF2'
#!/bin/sh
echo "bezgelor-backup $*" >>"$FAKE_LOG"
EOF2
chmod +x "$OSDIR/bin/restic" "$OSDIR/bin/bezgelor-backup"
cat >"$OSDIR/conf/offsite.env" <<'EOF2'
OFFSITE_S3_ENDPOINT=https://s3.example.invalid
OFFSITE_S3_BUCKET=bezgelor-backups
AWS_ACCESS_KEY_ID=AKIAEXAMPLE
AWS_SECRET_ACCESS_KEY=secret
EOF2
echo "pw" >"$OSDIR/conf/restic.pass"
echo "dump" >"$OSDIR/dump-src"
export CONF_DIR="$OSDIR/conf" RESTIC="$OSDIR/bin/restic" BEZGELOR_BACKUP="$OSDIR/bin/bezgelor-backup"
export OFFSITE_DUMP_DIR=/var/backups/bezgelor/production OFFSITE_DUMP_NAME=production-20261019T033012Z.dump OFFSITE_DUMP_SRC="$OSDIR/dump-src"
: >"$FAKE_LOG"
dump="$OSDIR/production-20261019T033012Z.dump"
cp "$OSDIR/dump-src" "$dump"

out="$("$OS" put "$dump" 2>&1)"
assert_contains "put copies the dump" "$out" "copied production-20261019T033012Z.dump"
assert_contains "put uses the S3 repository" "$(cat "$FAKE_LOG")" "repo=s3:https://s3.example.invalid/bezgelor-backups/bezgelor"
assert_contains "put tags the instance" "$(cat "$FAKE_LOG")" "--tag instance-production"
assert_fails "put refuses a file that is not a dump" "$OS" put "$OSDIR/notes.txt"
assert_fails "put refuses a dump of an unknown name" "$OS" put "$OSDIR/x.dump"

out="$("$OS" prune 2>&1)"
assert_contains "prune keeps 7 daily and 4 weekly" "$(cat "$FAKE_LOG")" "--keep-daily 7 --keep-weekly 4 --prune"
assert_contains "prune groups by host and tags" "$(cat "$FAKE_LOG")" "--group-by host,tags"

: >"$FAKE_LOG"
rm -f "$FAKE_DIR/restic-initialized"
"$OS" init >/dev/null 2>&1
"$OS" init >/dev/null 2>&1
assert_contains "init creates the repository once" "$(grep -c '^restic init' "$FAKE_LOG")" "1"

: >"$FAKE_LOG"
out="$("$OS" verify production 2>&1)"
assert_contains "verify restores the newest snapshot of the instance" "$(cat "$FAKE_LOG")" "restore latest --tag instance-production"
assert_contains "verify runs the dump check" "$(cat "$FAKE_LOG")" "bezgelor-backup --instance production verify"
assert_contains "verify names the fetched dump" "$out" "fetched production-20261019T033012Z.dump"
assert_fails "verify refuses a bad instance name" "$OS" verify "No Good"
: >"$FAKE_LOG"
out="$("$OS" put "$dump" 2>&1)"
assert_contains "put applies the retention after the copy" "$(cat "$FAKE_LOG")" "forget --group-by host,tags --keep-daily 7"
restore_dir="$OSDIR/restore"
out="$("$OS" fetch production "$restore_dir" 2>&1)"
assert_eq "fetch prints the dump path" "$restore_dir$OFFSITE_DUMP_DIR/$OFFSITE_DUMP_NAME" "$out"
assert_fails "fetch needs a directory" "$OS" fetch production

# Settings: every required value, an https endpoint, a valid bucket, and a readable password file.
for missing in OFFSITE_S3_ENDPOINT OFFSITE_S3_BUCKET AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY; do
  cp "$OSDIR/conf/offsite.env" "$OSDIR/conf/offsite.env.bak"
  grep -v "^$missing=" "$OSDIR/conf/offsite.env.bak" >"$OSDIR/conf/offsite.env"
  assert_fails "a missing $missing is refused" "$OS" put "$dump"
  mv "$OSDIR/conf/offsite.env.bak" "$OSDIR/conf/offsite.env"
done
sed -i 's|^OFFSITE_S3_ENDPOINT=.*|OFFSITE_S3_ENDPOINT=s3.example.invalid|' "$OSDIR/conf/offsite.env"
assert_fails "an endpoint without a scheme is refused" "$OS" put "$dump"
sed -i 's|^OFFSITE_S3_ENDPOINT=.*|OFFSITE_S3_ENDPOINT=https://s3.example.invalid|; s|^OFFSITE_S3_BUCKET=.*|OFFSITE_S3_BUCKET=Bad_Bucket|' "$OSDIR/conf/offsite.env"
assert_fails "a bad bucket name is refused" "$OS" put "$dump"
sed -i 's|^OFFSITE_S3_BUCKET=.*|OFFSITE_S3_BUCKET=bezgelor-backups|' "$OSDIR/conf/offsite.env"
rm -f "$OSDIR/conf/restic.pass"
assert_fails "a missing repository password file is refused" "$OS" put "$dump"
echo "pw" >"$OSDIR/conf/restic.pass"
assert_fails "an unknown command" "$OS" frobnicate

# --- verify-dns.sh --------------------------------------------------------------------------

section "verify-dns.sh"
VD="$repo/deploy/production/verify-dns.sh"
DNSDIR="$T/dns"
mkdir -p "$DNSDIR/bin" "$DNSDIR/zone"
# A dig stand-in: the answer for "NAME TYPE" is the file zone/NAME TYPE (absent: no answer).
cat >"$DNSDIR/bin/dig" <<'EOF2'
#!/bin/sh
name=""; type=""
for a in "$@"; do
  case "$a" in
    @*|+*) ;;
    *) if [ -z "$name" ]; then name="$a"; else type="$a"; fi ;;
  esac
done
f="$DNSDIR_ZONE/$name $type"
[ -f "$f" ] && cat "$f"
exit 0
EOF2
chmod +x "$DNSDIR/bin/dig"
export DNSDIR_ZONE="$DNSDIR/zone"
printf '203.0.113.7\n' >"$DNSDIR/zone/example.test A"
printf '203.0.113.7\n' >"$DNSDIR/zone/www.example.test A"
out="$(PATH="$DNSDIR/bin:$PATH" "$VD" --ipv4 203.0.113.7 --domain example.test 2>&1)"
assert_contains "apex and www pass" "$out" "ok    www.example.test A 203.0.113.7"
assert_contains "no AAAA passes" "$out" "example.test has no AAAA record"
assert_contains "apex A passes" "$out" "ok    example.test A 203.0.113.7"
assert_fails "a wrong address fails the check" \
  env PATH="$DNSDIR/bin:$PATH" "$VD" --ipv4 198.51.100.1 --domain example.test
printf '2001:db8::66\n' >"$DNSDIR/zone/example.test AAAA"
out="$(PATH="$DNSDIR/bin:$PATH" "$VD" --ipv4 203.0.113.7 --domain example.test 2>&1)"
assert_contains "a stale AAAA is reported" "$out" "still has AAAA"
out="$(PATH="$DNSDIR/bin:$PATH" "$VD" --ipv4 203.0.113.7 --ipv6 2001:db8::66 --domain example.test 2>&1)"
assert_contains "a matching AAAA passes" "$out" "ok    example.test AAAA 2001:db8::66"
printf 'v=spf1 include:amazonses.example ~all\n' >"$DNSDIR/zone/send.example.test TXT"
printf '10 feedback.example.test.\n' >"$DNSDIR/zone/send.example.test MX"
out="$(PATH="$DNSDIR/bin:$PATH" "$VD" --ipv4 203.0.113.7 --domain example.test --return-path send.example.test --dkim resend._domainkey.example.test 2>&1)"
assert_contains "return path TXT and MX pass" "$out" "ok    send.example.test MX present"
assert_contains "a missing DKIM record fails" "$out" "resend._domainkey.example.test has no TXT record"
assert_fails "an address that is not IPv4 is refused" "$VD" --ipv4 bezgelor.com
assert_fails "--ipv4 is required" "$VD"

# --- bezgelor-health -------------------------------------------------------------------------

section "bezgelor-health"
HL="$repo/deploy/bin/bezgelor-health"
export STATE_DIRECTORY="$T/hstate"
sed -i 's/^API_PORT=.*/API_PORT=4012/' "$TST"
export FAKE_CURRENT=""
out="$("$HL" --instance testing 2>&1)"
assert_contains "ok on first run" "$out" "bezgelor health (testing): ok"
touch "$FAKE_DIR/api_down"
out="$("$HL" --instance testing 2>&1)"
assert_contains "one failure is not yet down" "$out" "confirming on the next run"
out="$("$HL" --instance testing 2>&1)"
assert_contains "two failures are down" "$out" "down"
rm -f "$FAKE_DIR/api_down"
echo inactive >"$FAKE_DIR/activestate"
out="$("$HL" --instance testing 2>&1)"
assert_contains "a stopped instance is not reported" "$out" "stopped or stopping"
assert_fails "an invalid instance" "$HL" --instance "No Good"

# --- bezgelor-notify -------------------------------------------------------------------------

section "bezgelor-notify"
NT="$repo/deploy/bin/bezgelor-notify"
export NOTIFY_ENV_FILE="$T/notify.env"
rm -f "$NOTIFY_ENV_FILE"
out="$("$NT" down ok "unreachable" 2>&1)" && ok || fail "notify without a destination exits 0: $out"
assert_contains "notify without a destination only logs" "$out" "down (was ok): unreachable"
assert_fails "notify needs three arguments" "$NT" down
printf 'NOTIFY_NTFY_URL=https://ntfy.example.com/alerts\nNOTIFY_PREFIX=test\n' >"$NOTIFY_ENV_FILE"
: >"$FAKE_LOG"
"$NT" degraded ok "queue lag" >/dev/null 2>&1
unset NOTIFY_ENV_FILE

# --- provision.sh --dry-run --------------------------------------------------------------------

# --- verify and restore as the database user -------------------------------------------------
# The database user (postgres) cannot reach a root-only directory such as the mktemp scratch
# directory (mode 0700). The stand-ins model that: runuser runs the command as "other", and
# pg_restore given a file name needs that file and every directory above it readable and
# searchable by other, as a real postgres process does. Reading the dump on stdin needs no such
# access, so the dump stays root-only.

section "bezgelor-offsite verify and bezgelor-backup restore, as the database user"
chmod 0755 "$T" # the stand-ins below run as "other"; the scratch directories are 0700 on purpose
V="$T/pg"
mkdir -p "$V/bin" "$V/conf" "$V/tmp" "$V/out" "$V/fake"
REAL_ID="$(command -v id)"
REAL_INSTALL="$(command -v install)"
cat >"$V/bin/id" <<EOF
#!/bin/sh
# The backup tool refuses to run unless root; the stand-in says it is.
if [ "\$*" = -u ]; then echo 0; else exec "$REAL_ID" "\$@"; fi
EOF
cat >"$V/bin/install" <<EOF
#!/bin/sh
for a in "\$@"; do last="\$a"; done
case " \$* " in *" -d "*) mkdir -p "\$last" ;; *) exec "$REAL_INSTALL" "\$@" ;; esac
EOF
cat >"$V/bin/runuser" <<'EOF'
#!/bin/sh
# runuser -u postgres -- COMMAND: the command is logged and runs as this user, which the
# permission checks in pg_restore treat as "other".
echo "runuser $*" >>"$FAKE_LOG"
shift 2
[ "$1" = -- ] && shift
exec "$@"
EOF
cat >"$V/bin/pg_restore" <<'EOF'
#!/bin/sh
echo "pg_restore $*" >>"$FAKE_LOG"
file=""
for a in "$@"; do
  case "$a" in --*) ;; *) file="$a" ;; esac
done
if [ -n "$file" ]; then
  # A named file: every directory above it must be searchable by other, and the file readable.
  p="$file"
  while [ "$p" != / ]; do
    o=$(($(stat -c %a "$p") % 10))
    want=1
    [ "$p" = "$file" ] && want=4
    if [ $((o & want)) -eq 0 ]; then
      echo "pg_restore: error: could not open input file \"$file\": Permission denied" >&2
      exit 1
    fi
    p="$(dirname "$p")"
  done
  cat "$file" >"$PG_OUT/restored"
else
  cat >"$PG_OUT/restored"
fi
if [ "${FAKE_PG_RESTORE_FAIL:-0}" = 1 ]; then
  echo "pg_restore: error: simulated failure" >&2
  exit 1
fi
EOF
cat >"$V/bin/createdb" <<'EOF'
#!/bin/sh
echo "createdb $*" >>"$FAKE_LOG"
EOF
cat >"$V/bin/dropdb" <<'EOF'
#!/bin/sh
echo "dropdb $*" >>"$FAKE_LOG"
EOF
cat >"$V/bin/pg_dump" <<'EOF'
#!/bin/sh
echo "pg_dump $*" >>"$FAKE_LOG"
for a in "$@"; do
  case "$a" in --file=*) printf 'PGDMP fake\n' >"${a#--file=}" ;; esac
done
EOF
cat >"$V/bin/restic" <<'EOF'
#!/bin/sh
echo "restic $*" >>"$FAKE_LOG"
if [ "$1" = restore ]; then
  target=""
  while [ $# -gt 0 ]; do
    [ "$1" = --target ] && target="$2"
    shift
  done
  # The snapshot holds the dump at its original path, with the mode a postgres dump has (0644).
  mkdir -p "$target$FAKE_DUMP_DIR"
  cp "$FAKE_DUMP_SRC" "$target$FAKE_DUMP_DIR/$FAKE_DUMP_NAME"
  chmod 0644 "$target$FAKE_DUMP_DIR/$FAKE_DUMP_NAME"
fi
EOF
chmod +x "$V"/bin/*
printf 'PGDMP source dump\n' >"$V/src.dump"
cat >"$V/conf/offsite.env" <<'EOF'
OFFSITE_S3_ENDPOINT=https://s3.example.invalid
OFFSITE_S3_BUCKET=bezgelor-backups
AWS_ACCESS_KEY_ID=AKIAEXAMPLE
AWS_SECRET_ACCESS_KEY=secret
EOF
echo "pw" >"$V/conf/restic.pass"
printf 'DATABASE_URL=ecto://bezgelor_production:pw@127.0.0.1:5432/bezgelor_production\n' >"$V/conf/production.env"
printf 'BACKUP_DIR=%s\n' "$V/backups" >"$V/conf/backup.env"
pg_env() { # the offsite and backup tools with the stand-ins first; PG_FAIL=1 makes pg_restore fail
  env PATH="$V/bin:$PATH" CONF_DIR="$V/conf" RESTIC="$V/bin/restic" BEZGELOR_BACKUP="$BK" \
    TMPDIR="$V/tmp" FAKE_LOG="$V/log" PG_OUT="$V/out" SYSTEMCTL=false \
    FAKE_PG_RESTORE_FAIL="${PG_FAIL:-0}" FAKE_DUMP_SRC="$V/src.dump" \
    FAKE_DUMP_DIR=/var/backups/bezgelor/production FAKE_DUMP_NAME=production-20261028T053114Z.dump "$@"
}

: >"$V/log"
out="$(pg_env "$OS" verify production </dev/null 2>&1)"
rc=$?
assert_eq "verify exits 0 when the dump is restorable" 0 "$rc"
assert_contains "verify reports ok" "$out" "verify ok"
assert_eq "pg_restore is given the dump the snapshot holds" "$(cat "$V/src.dump")" "$(cat "$V/out/restored" 2>/dev/null)"
assert_eq "the scratch directory is removed after a good verify" "" "$(ls -A "$V/tmp")"

: >"$V/log"
rm -f "$V/out/restored"
out="$(PG_FAIL=1 pg_env "$OS" verify production </dev/null 2>&1)"
rc=$?
if [ "$rc" -ne 0 ]; then ok; else fail "failing pg_restore: verify should exit non-zero"; fi
assert_contains "a failing pg_restore is named" "$out" "pg_restore could not restore"
assert_not_contains "no unbound variable on the error path" "$out" "unbound variable"
assert_eq "the scratch database is dropped on the error path too" 2 \
  "$(grep -c '^dropdb --if-exists bezgelor_production_restore_check$' "$V/log")"
assert_eq "the scratch directory is removed on the error path too" "" "$(ls -A "$V/tmp")"

# restore: a dump in a root-only directory, as "bezgelor-offsite fetch production /root/restore"
# leaves it.
: >"$V/log"
rm -rf "$V/fetched" "$V/out/restored"
mkdir -m 0700 "$V/fetched"
cp "$V/src.dump" "$V/fetched/production-20261028T053114Z.dump"
out="$(pg_env "$BK" --instance production restore "$V/fetched/production-20261028T053114Z.dump" --yes 2>&1)"
rc=$?
assert_eq "restore exits 0 with the dump in a root-only directory" 0 "$rc"
assert_contains "restore reports success" "$out" "restored. Start the instance"
assert_eq "restore loads the dump it was given" "$(cat "$V/src.dump")" "$(cat "$V/out/restored" 2>/dev/null)"

section "provision.sh --dry-run"
out="$(env -i PATH="$PATH" HOME="$T" bash "$repo/deploy/provision.sh" --dry-run 2>&1)" && ok || fail "provision dry run: $out"
assert_contains "provision dry run says so" "$out" "DRY RUN"
assert_contains "provision dry run lists ufw" "$out" "ufw allow 443/tcp"
assert_contains "provision dry run installs the notifier" "$out" "/usr/local/sbin/bezgelor-notify"
assert_contains "provision dry run previews the instance" "$out" "ufw allow 23115/tcp"
assert_not_contains "provision dry run changes nothing" "$out" "provision: run as root"
assert_fails "provision rejects unknown arguments" bash "$repo/deploy/provision.sh" --bogus

section "deploy.sh build --dry-run"
out="$("$repo/deploy/deploy.sh" --host server.example --instance arboria --dry-run build HEAD 2>&1)" && ok || fail "deploy.sh build dry run: $out"
assert_contains "build: builds on the server" "$out" "bezgelor-release --instance arboria build "
assert_contains "build: says it is not activated" "$out" "not activated"
assert_not_contains "build: no activate" "$out" "--instance arboria activate"
assert_not_contains "build: no prune" "$out" "--instance arboria prune"

section "build-release.sh compiles the game data before mix release"
# The release ships priv/compiled only when the compile step runs before mix copies priv/ into it.
build_sh="$repo/deploy/build-release.sh"
step_line="$(grep -n 'mix bezgelor_data.compile' "$build_sh" | head -n1 | cut -d: -f1)"
release_line="$(grep -n '^mix release bezgelor' "$build_sh" | head -n1 | cut -d: -f1)"
if [ -n "$step_line" ] && [ -n "$release_line" ] && [ "$step_line" -lt "$release_line" ]; then ok; else
  fail "compile step (line '$step_line') must come before mix release (line '$release_line')"
fi
assert_eq "the compile step runs in the data app" 1 "$(grep -c '^(cd apps/bezgelor_data && mix bezgelor_data.compile)$' "$build_sh")"
[ -f "$repo/apps/bezgelor_data/lib/mix/tasks/bezgelor_data.compile.ex" ] && ok || fail "the bezgelor_data.compile task is missing"

echo
if [ "$failures" -eq 0 ]; then
  echo "deploy tests: $checks checks, all passed"
else
  echo "deploy tests: $failures of $checks checks FAILED"
  exit 1
fi
