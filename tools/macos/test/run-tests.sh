#!/usr/bin/env bash
# shellcheck disable=SC2016 # the single-quoted programs given to bash -c expand there
# Tests for tools/macos/bezgelor-macos.sh. No test framework: plain bash, run on a Mac with
#
#   tools/macos/test/run-tests.sh
#
# Every test runs in a temporary HOME with made-up downloads; nothing is fetched from the network and the real
# prefix, configuration and applications are never touched. A small C program stands in for Wine (a script
# would not do: macOS drops DYLD_ variables when it starts bash).
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT=$HERE/../bezgelor-macos.sh
WORK=$(mktemp -d "${TMPDIR:-/tmp}/bezgelor-macos-test.XXXXXX")
WORK=$(cd "$WORK" && pwd -P)
trap 'rm -rf "$WORK"' EXIT

PASSED=0
FAILED=0
ok() { PASSED=$((PASSED + 1)); }
bad() { FAILED=$((FAILED + 1)); printf 'FAIL: %s\n' "$1" >&2; }
check() { # name command...
  local name=$1
  shift
  if "$@" >/dev/null 2>&1; then ok; else bad "$name"; fi
}
refuse() { # name command...
  local name=$1
  shift
  if "$@" >/dev/null 2>&1; then bad "$name"; else ok; fi
}

# --- made-up downloads --------------------------------------------------------------------------
mkdir -p "$WORK/engine/wswine.bundle/bin" "$WORK/dl"
cat >"$WORK/wine.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
int main(int argc, char **argv) {
  if (argc > 1 && !strcmp(argv[1], "wineboot")) {
    char p[4096];
    snprintf(p, sizeof p, "%s/drive_c", getenv("WINEPREFIX"));
    mkdir(getenv("WINEPREFIX"), 0755);
    mkdir(p, 0755);
    return 0;
  }
  const char *names[] = {"DYLD_FALLBACK_LIBRARY_PATH", "WINEDLLPATH_PREPEND", "WINEMSYNC", "WINEPREFIX",
                         "DXVK_ASYNC", "WINEDLLOVERRIDES", 0};
  FILE *f = fopen(getenv("FAKE_RECORD"), "a");
  for (int i = 0; names[i]; i++) fprintf(f, "%s=%s\n", names[i], getenv(names[i]) ? getenv(names[i]) : "");
  fprintf(f, "ARG=%s\n", argc > 1 ? argv[1] : "");
  fclose(f);
  const char *once = getenv("FAKE_NODRV_ONCE");
  if (once && access(once, F_OK)) {
    fclose(fopen(once, "w"));
    puts("err:winediag:nodrv_CreateWindow");
    return 0;
  }
  if (getenv("FAKE_SLEEP")) sleep(atoi(getenv("FAKE_SLEEP")));
  return getenv("FAKE_RC") ? atoi(getenv("FAKE_RC")) : 0;
}
C
cc -o "$WORK/engine/wswine.bundle/bin/wine" "$WORK/wine.c" || { echo "cc failed" >&2; exit 1; }
printf '#!/bin/sh\nexit 0\n' >"$WORK/engine/wswine.bundle/bin/wineserver"
chmod 755 "$WORK/engine/wswine.bundle/bin/wineserver"
tar -cJf "$WORK/dl/engine.tar.xz" -C "$WORK/engine" wswine.bundle

T=$WORK/tpl/Template-1.0.31.app/Contents
mkdir -p "$T/Frameworks" "$T/SharedSupport/renderer/dxvk/wine" "$T/SharedSupport/renderer/d3dmetal/wine" \
  "$T/SharedSupport/renderer/d3dmetal/external"
: >"$T/Frameworks/libfake.dylib"
: >"$T/SharedSupport/renderer/d3dmetal/external/libd3dshared.dylib"
ln -s d3dmetal "$T/SharedSupport/renderer/apple_gptk"
tar -cJf "$WORK/dl/template.tar.xz" -C "$WORK/tpl" Template-1.0.31.app

V=$WORK/mvk/Package/Release
mkdir -p "$V/MoltenVK/dynamic/dylib/macOS"
printf 'moltenvk' >"$V/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib"
printf 'licence' >"$V/LICENSE"
tar -cJf "$WORK/dl/moltenvk.tar.xz" -C "$WORK/mvk" Package

export HOME=$WORK/home
mkdir -p "$HOME"
unset XDG_CONFIG_HOME XDG_DATA_HOME WINEDLLOVERRIDES
export BEZGELOR_ENGINE_URL=file://$WORK/dl/engine.tar.xz BEZGELOR_TEMPLATE_URL=file://$WORK/dl/template.tar.xz
BEZGELOR_ENGINE_SHA=$(shasum -a 256 "$WORK/dl/engine.tar.xz" | cut -d ' ' -f 1)
BEZGELOR_TEMPLATE_SHA=$(shasum -a 256 "$WORK/dl/template.tar.xz" | cut -d ' ' -f 1)
export BEZGELOR_ENGINE_SHA BEZGELOR_TEMPLATE_SHA
export BEZGELOR_MVK_URL=file://$WORK/dl/moltenvk.tar.xz
BEZGELOR_MVK_SHA=$(shasum -a 256 "$WORK/dl/moltenvk.tar.xz" | cut -d ' ' -f 1)
export BEZGELOR_MVK_SHA
export FAKE_RECORD=$WORK/record

CLIENT="$WORK/My Client"
mkdir -p "$CLIENT/Client64"
: >"$CLIENT/Client64/WildStar64.exe"
STATE=$HOME/.local/share/bezgelor/macos
CONF=$HOME/.config/bezgelor/macos.conf
APP="$HOME/Applications/WildStar (Bezgelor).app"

has_line() { grep -qxF "$1" "$2"; }
starter_has() { python3 -I -c 'import sys; sys.exit(sys.argv[2].encode("utf-16le") not in open(sys.argv[1],"rb").read())' "$STATE/wildstar-start.exe" "$1"; }

# --- pure functions -----------------------------------------------------------------------------
# shellcheck disable=SC1090,SC2015,SC2034
(
  BEZGELOR_SOURCE_ONLY=1
  . "$SCRIPT"
  set +e
  valid_host bezgelor.com && valid_host 192.168.1.5 && ! valid_host 'a;b' && ! valid_host '-x' &&
    valid_lang fr && ! valid_lang es &&
    client_ok "$CLIENT" && ! client_ok "$WORK"
) && ok || bad "validators"

printf 'data' >"$WORK/blob"
refuse "a download with the wrong checksum is refused" env BEZGELOR_SOURCE_ONLY=1 /bin/bash -c \
  '. "$1"; fetch "file://$2/blob" 0000 "$2/out"' _ "$SCRIPT" "$WORK"
refuse "the refused download is not kept" test -e "$WORK/out"
env BEZGELOR_SOURCE_ONLY=1 /bin/bash -c '. "$1"; curl() { printf "%s " "$@"; return 1; }; fetch u 0 "$2/out"' _ \
  "$SCRIPT" "$WORK" >"$WORK/curl-args" 2>/dev/null
check "downloads and their redirects stay on HTTPS" grep -q -e '--proto =https,file --proto-redir =https ' "$WORK/curl-args"

# --- install ------------------------------------------------------------------------------------
refuse "install refuses a folder without the client" "$SCRIPT" install --client-dir "$WORK"
for option in --renderer --app-dir --hud; do
  refuse "install has no option $option" "$SCRIPT" install --client-dir "$CLIENT" "$option" dxvk
done
refuse "a refused install makes nothing" test -e "$STATE"
mkdir -p "$APP/Contents"
: >"$APP/Contents/Info.plist"
refuse "an application this script did not make is left alone" "$SCRIPT" install --client-dir "$CLIENT"
check "it is still there" test -f "$APP/Contents/Info.plist"
rm -r "$APP"
check "install" "$SCRIPT" install --client-dir "$CLIENT" --lang fr
check "the application is a valid bundle" plutil -lint "$APP/Contents/Info.plist"
check "the application's script parses" /bin/bash -n "$APP/Contents/MacOS/launch"
check "the wine script parses" /bin/bash -n "$STATE/bin/wine"
check "configuration keeps the client folder" has_line "CLIENT_DIR=$CLIENT" "$CONF"
check "configuration keeps the server" has_line "SERVER=bezgelor.com" "$CONF"
check "the DXVK layer is installed" test -d "$STATE/renderer/dxvk/wine"
refuse "Apple's D3DMetal is not unpacked by default" test -e "$STATE/renderer/d3dmetal"
refuse "Apple's GPTK link is not unpacked by default" test -L "$STATE/renderer/apple_gptk"
check "the prefix exists" test -d "$STATE/prefix/drive_c"
refuse "downloads are removed" test -e "$STATE/cache"
check "the tools are copied" test -x "$STATE/tools/macos/bezgelor-macos.sh"

# --- play ---------------------------------------------------------------------------------------
: >"$FAKE_RECORD"
check "play through the application" env BEZGELOR_MIN_RUN=0 "$APP/Contents/MacOS/launch"
check "Wine gets the library path" has_line \
  "DYLD_FALLBACK_LIBRARY_PATH=$STATE/moltenvk:$STATE/lib:$STATE/engine/wswine.bundle/lib:/usr/lib" "$FAKE_RECORD"
check "Wine gets the DXVK layer" has_line "WINEDLLPATH_PREPEND=$STATE/renderer/dxvk/wine" "$FAKE_RECORD"
check "msync is on" has_line "WINEMSYNC=1" "$FAKE_RECORD"
check "DXVK compiles shaders in the background" has_line "DXVK_ASYNC=1" "$FAKE_RECORD"
# Wine loads libMoltenVK.dylib by name: CrossOver's build must be found before the template's (much slower here).
check "CrossOver's MoltenVK is installed" grep -qx moltenvk "$STATE/moltenvk/libMoltenVK.dylib"
check "with its licence" test -f "$STATE/moltenvk/LICENSE"
check "Wine starts the starter program" has_line "ARG=$STATE/wildstar-start.exe" "$FAKE_RECORD"
check "the game's command line starts with /auth and keeps the language" starter_has \
  "/auth bezgelor.com /authNc bezgelor.com /lang fr /patcher bezgelor.com /SettingsKey WildStar"
check "the prefix links to the client" test "$STATE/prefix/drive_c/Program Files (x86)/NCSOFT/WildStar" -ef "$CLIENT"

# The game loads add-on images on a thread that never starts COM: the starter keeps a shared apartment alive.
check "the starter keeps COM's shared apartment alive in the game" \
  grep -qa CoIncrementMTAUsage "$STATE/wildstar-start.exe"
# A crash report with a memory dump freezes the game for many seconds under Wine.
check "the game's crash-dump library is off" has_line "WINEDLLOVERRIDES=dbghelp=d" "$FAKE_RECORD"
: >"$FAKE_RECORD"
check "play with other overrides of the user" env WINEDLLOVERRIDES=foo=n BEZGELOR_MIN_RUN=0 "$SCRIPT" play
check "they are kept" has_line "WINEDLLOVERRIDES=dbghelp=d;foo=n" "$FAKE_RECORD"
: >"$FAKE_RECORD"
printf 'CRASH_DUMPS=1\n' >>"$CONF"
check "play with CRASH_DUMPS=1" env BEZGELOR_MIN_RUN=0 "$SCRIPT" play
check "CRASH_DUMPS=1 keeps the crash-dump library" has_line "WINEDLLOVERRIDES=" "$FAKE_RECORD"
check "installing again" "$SCRIPT" install
check "installing again keeps CRASH_DUMPS" has_line "CRASH_DUMPS=1" "$CONF"
grep -v '^CRASH_DUMPS=' "$CONF" >"$CONF.new" && mv "$CONF.new" "$CONF"

refuse "a game that closes at once is reported" "$SCRIPT" play
check "the log says why" grep -q "closed right after starting" "$STATE/logs/launch.log"
refuse "a Wine failure right at the start is reported" env FAKE_RC=3 "$SCRIPT" play
check "after a session, a Wine status is not a failure" env FAKE_RC=3 BEZGELOR_MIN_RUN=0 "$SCRIPT" play
check "but it is logged" grep -q "Wine ended with status 3" "$STATE/logs/launch.log"

mkdir -p "$WORK/fakebin"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >>"%s/dialog"\ncat >>"%s/dialog"\n' "$WORK" "$WORK" >"$WORK/fakebin/osascript"
chmod 755 "$WORK/fakebin/osascript"
# the game lasts a second: the notice has time to open before the failure closes it
check "a failed start from the application" env FAKE_SLEEP=1 PATH="$WORK/fakebin:$PATH" "$APP/Contents/MacOS/launch"
check "a window first says the game is starting" grep -q "WildStar is starting" "$WORK/dialog"
check "its window says why" grep -q "closed right after starting" "$WORK/dialog"
check "and where the log is" grep -qxF "$STATE/logs/launch.log" "$WORK/dialog"

: >"$FAKE_RECORD"
check "no window at first: one more try" env FAKE_NODRV_ONCE="$WORK/once" BEZGELOR_MIN_RUN=0 "$SCRIPT" play
check "there were two starts" test "$(grep -c '^ARG=' "$FAKE_RECORD")" -eq 2

check "the terminal shows why" bash -c '"$1" play 2>&1 >/dev/null | grep -q "closed right after starting"' _ "$SCRIPT"

: >"$FAKE_RECORD"
refuse "play takes no options" env BEZGELOR_MIN_RUN=0 "$SCRIPT" play --hud
refuse "and does not start the game with them" grep -q '^ARG=' "$FAKE_RECORD"

# --- reinstall ----------------------------------------------------------------------------------
: >"$STATE/prefix/drive_c/keep-me"
mv "$WORK/dl" "$WORK/dl-away"
check "installing again needs no download" "$SCRIPT" install
check "installing again keeps the prefix" test -f "$STATE/prefix/drive_c/keep-me"
mv "$WORK/dl-away" "$WORK/dl"
check "and keeps the language" has_line "LANGUAGE=fr" "$CONF"

# --- uninstall ----------------------------------------------------------------------------------
# uninstall removes the prefix: a client in there would go with it
INSIDE="$STATE/prefix/drive_c/My Client"
mkdir -p "$INSIDE/Client64"
: >"$INSIDE/Client64/WildStar64.exe"
refuse "install refuses a client inside the installation" "$SCRIPT" install --client-dir "$INSIDE"
check "the refused install keeps the configuration" has_line "CLIENT_DIR=$CLIENT" "$CONF"
cp "$CONF" "$WORK/conf"
sed "s|^CLIENT_DIR=.*|CLIENT_DIR=$INSIDE|" "$WORK/conf" >"$CONF"
refuse "uninstall refuses while the client is inside" bash -c 'echo yes | "$1" uninstall' _ "$SCRIPT"
check "that client is still there" test -f "$INSIDE/Client64/WildStar64.exe"
mkdir -p "$STATE"
cp "$WORK/conf" "$CONF"

refuse "uninstall asks first" bash -c 'echo no | "$1" uninstall' _ "$SCRIPT"
refuse "uninstall has no option to skip the question" "$SCRIPT" uninstall --yes
check "nothing was removed" test -d "$STATE/prefix"
: >"$STATE/not-ours"
check "uninstall" bash -c 'echo yes | "$1" uninstall' _ "$SCRIPT"
check "uninstall keeps a file it did not make" test -f "$STATE/not-ours"
refuse "Wine is gone" test -e "$STATE/engine"
refuse "the application is gone" test -e "$APP"
refuse "the prefix is gone" test -e "$STATE/prefix"
refuse "the configuration is gone" test -e "$CONF"
check "the client is still there" test -f "$CLIENT/Client64/WildStar64.exe"

printf '%s passed, %s failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
