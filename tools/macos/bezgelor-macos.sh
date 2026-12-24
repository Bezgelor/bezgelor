#!/usr/bin/env bash
# bezgelor-macos.sh: install and start the WildStar client on a Mac against a Bezgelor server, with a
# CrossOver-based Wine (the Sikarugir project's build) and DXVK, and make an application to start it from.
#
#   tools/macos/bezgelor-macos.sh install     download Wine, make the prefix and the application
#   tools/macos/bezgelor-macos.sh play        start the game
#   tools/macos/bezgelor-macos.sh doctor      check the setup
#   tools/macos/bezgelor-macos.sh uninstall   remove what install created (never the client)
#
# install options:
#   --client-dir DIR   the folder that holds Client64/ (asked in a window when left out)
#   --server HOST      default bezgelor.com
#   --lang en|de|fr    game language; default: the system language if the client has it, else en
#
# In the configuration file (~/.config/bezgelor/macos.conf), CRASH_DUMPS=1 keeps the call stack and the memory dump
# in the client's error reports. Both are off by default: under Wine writing them froze the game for 15 to 20 seconds.
#
# The client files are not part of this project and are not downloaded: use your own copy.
# Works with the bash and python3 that macOS ships.
set -euo pipefail

ENGINE_NAME=WS12WineCX24.0.7_5
ENGINE_URL=${BEZGELOR_ENGINE_URL:-https://github.com/Sikarugir-App/Engines/releases/download/v1.0/$ENGINE_NAME.tar.xz}
ENGINE_SHA=${BEZGELOR_ENGINE_SHA:-c5f51096bed8295814c9d9269f067d1b19c648d8417972bc1f1985c587d07ac5}
TEMPLATE_NAME=Template-1.0.31
TEMPLATE_URL=${BEZGELOR_TEMPLATE_URL:-https://github.com/Sikarugir-App/Wrapper/releases/download/v1.0/$TEMPLATE_NAME.tar.xz}
TEMPLATE_SHA=${BEZGELOR_TEMPLATE_SHA:-39f8d3ee1bfbb6f106cddef7a6106159b49d4ac5427e7f138f1284e7091a81f5}
# MoltenVK with CrossOver's changes. The MoltenVK in the template draws the login screen about 5 times slower.
MVK_NAME=macos-1.2.10-cxp20241028-UE4hack-zeroinit
MVK_URL=${BEZGELOR_MVK_URL:-https://github.com/Sikarugir-App/MoltenVK/releases/download/v1.2.10/$MVK_NAME.tar.xz}
MVK_SHA=${BEZGELOR_MVK_SHA:-11792e957d8d0906cfad8b471f088f823ba49cd562dd1d9d98b57040a5f06f15}

APP_TITLE="WildStar (Bezgelor)"
MIN_RUN=${BEZGELOR_MIN_RUN:-20} # a game that ends sooner than this, in seconds, did not start
BUNDLE_ID=com.bezgelor.macos-app
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

say() { printf '%s\n' "$*"; }
die() {
  printf 'Error: %s\n' "$*" >&2
  [ -z "${TO_TERMINAL:-}" ] || printf 'Error: %s\n' "$*" >&3
  exit 1
}

init_paths() {
  CONF_FILE=${BEZGELOR_MACOS_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/bezgelor/macos.conf}
  HOME_DIR=${BEZGELOR_MACOS_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/bezgelor/macos}
  LOG_FILE=$HOME_DIR/logs/launch.log
  PREFIX=$HOME_DIR/prefix
  SHIM=$HOME_DIR/bin/wine
  APP=$HOME/Applications/$APP_TITLE.app
}

usage() { sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'; }

# --- configuration: KEY=value lines, read as text, never run -------------------------------------

config_get() { [ -r "$CONF_FILE" ] && sed -n "s/^$1=//p" "$CONF_FILE" | tail -n 1; return 0; }

config_write() {
  mkdir -p "$(dirname "$CONF_FILE")"
  printf 'SERVER=%s\nCLIENT_DIR=%s\nLANGUAGE=%s\nCRASH_DUMPS=%s\n' "$@" >"$CONF_FILE"
}

valid_host() { [[ $1 =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]]; }
valid_lang() { case $1 in en | de | fr) return 0 ;; *) return 1 ;; esac; }
client_ok() { [ -n "$1" ] && [ -f "$1/Client64/WildStar64.exe" ]; }

# Is this folder the installation or in it? Compares the folders themselves: a Mac's disk ignores upper and lower case.
inside_install() { # dir
  local dir
  dir=$(cd "$1" 2>/dev/null && pwd -P) || return 1
  while [ "$dir" != / ]; do
    if [ "$dir" -ef "$HOME_DIR" ]; then return 0; fi
    dir=$(dirname "$dir")
  done
  return 1
}

# The first system language, when the client has its text; English otherwise.
default_lang() { # client-dir
  local sys=""
  sys=$(defaults read -g AppleLanguages 2>/dev/null | sed -n 's/^[[:space:]]*"\{0,1\}\([a-z][a-z]\).*/\1/p' | head -n 1) || true
  case $sys in
    de) [ -f "$1/Patch/ClientDataDE.archive" ] && { echo de; return; } ;;
    fr) [ -f "$1/Patch/ClientDataFR.archive" ] && { echo fr; return; } ;;
  esac
  echo en
}

# --- downloads ----------------------------------------------------------------------------------

sha_of() { shasum -a 256 "$1" | cut -d ' ' -f 1; }

fetch() { # url sha256 file
  if [ -f "$3" ] && [ "$(sha_of "$3")" = "$2" ]; then return 0; fi
  say "Downloading $(basename "$3")"
  # file: is for the tests' made-up downloads
  curl -fL --proto '=https,file' --proto-redir '=https' --retry 3 --progress-bar -o "$3.part" "$1" || die "download failed: $1"
  [ "$(sha_of "$3.part")" = "$2" ] || { rm -f "$3.part"; die "checksum mismatch for $1: the file is not the one this script was written for"; }
  mv "$3.part" "$3"
}

# Unpack Wine, its libraries and DXVK. Apple's D3DMetal, which is closed source, is left in the archive.
install_wine() {
  local cache tmp
  if [ "$(cat "$HOME_DIR/versions" 2>/dev/null)" = "$ENGINE_NAME $TEMPLATE_NAME" ]; then
    say "Wine is already installed ($ENGINE_NAME)."
    return 0
  fi
  cache=$HOME_DIR/cache
  tmp=$cache/unpack
  mkdir -p "$cache"
  fetch "$ENGINE_URL" "$ENGINE_SHA" "$cache/$ENGINE_NAME.tar.xz"
  fetch "$TEMPLATE_URL" "$TEMPLATE_SHA" "$cache/$TEMPLATE_NAME.tar.xz"
  say "Unpacking"
  rm -rf "$tmp" "${HOME_DIR:?}/engine" "${HOME_DIR:?}/lib" "${HOME_DIR:?}/renderer" "${HOME_DIR:?}/versions"
  mkdir -p "$tmp" "$HOME_DIR/engine"
  tar -xf "$cache/$ENGINE_NAME.tar.xz" -C "$HOME_DIR/engine"
  tar -xf "$cache/$TEMPLATE_NAME.tar.xz" -C "$tmp" --exclude '*/renderer/d3dmetal*' --exclude '*/renderer/apple_gptk*'
  mv "$tmp/$TEMPLATE_NAME.app/Contents/Frameworks" "$HOME_DIR/lib"
  mv "$tmp/$TEMPLATE_NAME.app/Contents/SharedSupport/renderer" "$HOME_DIR/renderer"
  rm -rf "$cache"
  printf '%s %s\n' "$ENGINE_NAME" "$TEMPLATE_NAME" >"$HOME_DIR/versions"
}

install_moltenvk() {
  local cache=$HOME_DIR/cache from
  if [ "$(cat "$HOME_DIR/moltenvk/version" 2>/dev/null)" = "$MVK_NAME" ]; then return 0; fi
  mkdir -p "$cache/moltenvk" "${HOME_DIR:?}/moltenvk"
  fetch "$MVK_URL" "$MVK_SHA" "$cache/$MVK_NAME.tar.xz"
  tar -xf "$cache/$MVK_NAME.tar.xz" -C "$cache/moltenvk"
  from=$cache/moltenvk/Package/Release
  cp "$from/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib" "$from/LICENSE" "$HOME_DIR/moltenvk/"
  rm -rf "$cache"
  printf '%s\n' "$MVK_NAME" >"$HOME_DIR/moltenvk/version"
}

# The Wine of this install with its environment. macOS drops DYLD_ variables when a system program such as
# bash starts, so they are set here, in the last script before Wine.
write_shim() {
  mkdir -p "$(dirname "$SHIM")"
  {
    printf '#!/bin/bash\n# Written by bezgelor-macos.sh.\nH=%q\n' "$HOME_DIR"
    cat <<'EOF'
export WINEPREFIX="${WINEPREFIX:-$H/prefix}"
export WINEMSYNC=1
export WINEDEBUG="${WINEDEBUG:-fixme-all}"
export DXVK_LOG_PATH="$H/logs"
# compile new shaders in the background: fewer stutters, an object may appear a moment late
export DXVK_ASYNC=1
export MVK_CONFIG_LOG_LEVEL="${MVK_CONFIG_LOG_LEVEL:-1}" # errors only
export DYLD_FALLBACK_LIBRARY_PATH="$H/moltenvk:$H/lib:$H/engine/wswine.bundle/lib:/usr/lib"
export WINEDLLPATH_PREPEND="$H/renderer/dxvk/wine"
exec "$H/engine/wswine.bundle/bin/wine" "$@"
EOF
  } >"$SHIM"
  chmod 755 "$SHIM"
}

wineserver_run() {
  WINEPREFIX=$PREFIX WINEMSYNC=1 DYLD_FALLBACK_LIBRARY_PATH="$HOME_DIR/lib:/usr/lib" \
    "$HOME_DIR/engine/wswine.bundle/bin/wineserver" "$@"
}

make_prefix() {
  if [ -d "$PREFIX/drive_c" ]; then return 0; fi
  say "Creating the Wine prefix (about a minute)"
  mkdir -p "$HOME_DIR/logs"
  WINEPREFIX=$PREFIX WINEDLLOVERRIDES='mscoree,mshtml=' "$SHIM" wineboot -i >"$HOME_DIR/logs/wineboot.log" 2>&1 ||
    die "the Wine prefix could not be created; see $HOME_DIR/logs/wineboot.log"
  wineserver_run -w || true
  [ -d "$PREFIX/drive_c" ] || die "no drive_c in $PREFIX; see $HOME_DIR/logs/wineboot.log"
}

# The installed copy, so the application keeps working when the clone moves or goes.
copy_tools() {
  local from_macos=$HERE from_linux=$HERE/../linux
  [ "$HERE" = "$HOME_DIR/tools/macos" ] && return 0
  mkdir -p "$HOME_DIR/tools/macos" "$HOME_DIR/tools/linux"
  cp "$from_macos/bezgelor-macos.sh" "$from_macos/wildstar-wine.sh" "$HOME_DIR/tools/macos/"
  cp "$from_linux/mkstart.py" "$HOME_DIR/tools/linux/"
  chmod 755 "$HOME_DIR/tools/macos/bezgelor-macos.sh" "$HOME_DIR/tools/macos/wildstar-wine.sh"
}

# --- the application ----------------------------------------------------------------------------

# The icon comes from the client's own program file; it stays on this Mac.
make_icon() { # exe app
  local work
  work=$(mktemp -d "${TMPDIR:-/tmp}/bezgelor-icon.XXXXXX")
  if python3 -I - "$1" "$work/icon.png" <<'EOF'
import struct, sys
data = open(sys.argv[1], 'rb').read()
pe = struct.unpack_from('<I', data, 0x3c)[0]
count = struct.unpack_from('<H', data, pe + 6)[0]
table = pe + 24 + struct.unpack_from('<H', data, pe + 20)[0]
for i in range(count):
    name, _, va, _, raw = struct.unpack_from('<8sIIII', data, table + 40 * i)
    if name.rstrip(b'\0') == b'.rsrc':
        break
else:
    sys.exit(1)

def entries(off):
    named, ids = struct.unpack_from('<HH', data, raw + off + 12)
    for k in range(named + ids):
        yield struct.unpack_from('<II', data, raw + off + 16 + 8 * k)

best = b''
for kind, types in entries(0):
    if kind != 3:  # RT_ICON
        continue
    for _, langs in entries(types & 0x7fffffff):
        for _, leaf in entries(langs & 0x7fffffff):
            rva, size = struct.unpack_from('<II', data, raw + leaf)
            blob = data[raw + rva - va:raw + rva - va + size]
            if blob[:8] == b'\x89PNG\r\n\x1a\n' and len(blob) > len(best):
                best = blob
if not best:
    sys.exit(1)
open(sys.argv[2], 'wb').write(best)
EOF
  then
    mkdir "$work/i.iconset"
    local s
    for s in 16 32 128 256; do
      sips -z "$s" "$s" "$work/icon.png" --out "$work/i.iconset/icon_${s}x${s}.png" >/dev/null 2>&1 || true
    done
    sips -z 32 32 "$work/icon.png" --out "$work/i.iconset/icon_16x16@2x.png" >/dev/null 2>&1 || true
    sips -z 64 64 "$work/icon.png" --out "$work/i.iconset/icon_32x32@2x.png" >/dev/null 2>&1 || true
    sips -z 256 256 "$work/icon.png" --out "$work/i.iconset/icon_128x128@2x.png" >/dev/null 2>&1 || true
    iconutil -c icns "$work/i.iconset" -o "$2/Contents/Resources/AppIcon.icns" 2>/dev/null || true
  fi
  rm -rf "$work"
}

is_our_app() { [ -f "$1/Contents/Info.plist" ] && grep -q "<string>$BUNDLE_ID</string>" "$1/Contents/Info.plist"; }

make_app() { # app client-dir
  local app=$1
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cat >"$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_TITLE</string>
  <key>CFBundleDisplayName</key><string>$APP_TITLE</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleExecutable</key><string>launch</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
  <key>LSArchitecturePriority</key><array><string>arm64</string><string>x86_64</string></array>
</dict>
</plist>
EOF
  {
    printf '#!/bin/bash\n# Written by bezgelor-macos.sh.\n'
    printf 'export BEZGELOR_MACOS_HOME=%q\nexport BEZGELOR_MACOS_CONF=%q\n' "$HOME_DIR" "$CONF_FILE"
    cat <<'EOF'
log=$BEZGELOR_MACOS_HOME/logs/launch.log
# The game window takes a while: a panel says so until it is there. It never takes the focus, or closing it
# would hand the focus back to the previous application and leave the game behind it.
osascript -l JavaScript - >/dev/null 2>&1 <<'JXA' &
ObjC.import('Cocoa')
ObjC.import('CoreGraphics')
function gameWindow() {
  const list = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo($.kCGWindowListOptionOnScreenOnly, $.kCGNullWindowID)))
  return list.find(w => /wildstar.*\.exe$/i.test(w.kCGWindowOwnerName || '') && w.kCGWindowBounds.Width >= 640)
}
function run() {
  $.NSApplication.sharedApplication.setActivationPolicy($.NSApplicationActivationPolicyAccessory)
  const panel = $.NSPanel.alloc.initWithContentRectStyleMaskBackingDefer($.NSMakeRect(0, 0, 420, 100),
    $.NSWindowStyleMaskTitled | $.NSWindowStyleMaskNonactivatingPanel, $.NSBackingStoreBuffered, false)
  panel.title = 'WildStar (Bezgelor)'
  panel.level = $.NSFloatingWindowLevel
  panel.hidesOnDeactivate = false
  const label = $.NSTextField.labelWithString('WildStar is starting…\nThe game window opens in about 30 seconds.')
  label.frame = $.NSMakeRect(20, 40, 380, 40)
  const bar = $.NSProgressIndicator.alloc.initWithFrame($.NSMakeRect(20, 14, 380, 16))
  bar.indeterminate = true
  bar.startAnimation(null)
  panel.contentView.addSubview(label)
  panel.contentView.addSubview(bar)
  panel.center
  panel.orderFrontRegardless
  const wait = seconds => $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(seconds))
  let game
  for (let i = 0; i < 180 && !(game = gameWindow()); i++) wait(0.5)
  if (game) {
    // the game does not come to the front by itself after such a wait
    wait(1)
    const app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(game.kCGWindowOwnerPID)
    app.activateWithOptions($.NSApplicationActivateAllWindows | $.NSApplicationActivateIgnoringOtherApps)
  }
}
JXA
notice=$!
if ! "$BEZGELOR_MACOS_HOME/tools/macos/bezgelor-macos.sh" play; then
  kill "$notice" 2>/dev/null
  why=$(sed -n 's/^Error: //p' "$log" 2>/dev/null | tail -n 1)
  osascript - "$why" "$log" <<'APPLESCRIPT'
on run argv
  display dialog "WildStar did not start." & return & (item 1 of argv) & return & return & "Details: " & (item 2 of argv) buttons {"OK"} default button 1 with icon caution with title "WildStar (Bezgelor)"
end run
APPLESCRIPT
fi
kill "$notice" 2>/dev/null || true
EOF
  } >"$app/Contents/MacOS/launch"
  chmod 755 "$app/Contents/MacOS/launch"
  make_icon "$2/Client64/WildStar64.exe" "$app"
  touch "$app"
}

# --- commands -----------------------------------------------------------------------------------

check_system() {
  [ "$(uname -s)" = Darwin ] || die "this script is for macOS"
  if [ "$(uname -m)" = arm64 ] && ! arch -x86_64 /usr/bin/true 2>/dev/null; then
    die "Rosetta 2 is needed. Install it with: softwareupdate --install-rosetta   then run this again"
  fi
  xcode-select -p >/dev/null 2>&1 || die "the command line tools are needed (python3). Run: xcode-select --install"
}

cmd_install() {
  local server="" client="" lang=""
  while [ $# -gt 0 ]; do
    case $1 in
      --server) server=${2:?--server needs a host}; shift 2 ;;
      --client-dir) client=${2:?--client-dir needs a folder}; shift 2 ;;
      --lang) lang=${2:?--lang needs en, de or fr}; shift 2 ;;
      -h | --help) usage; return 0 ;;
      *) die "unknown option: $1" ;;
    esac
  done
  check_system
  server=${server:-$(config_get SERVER)}
  server=${server:-bezgelor.com}
  valid_host "$server" || die "'$server' is not a valid server address"
  client=${client:-$(config_get CLIENT_DIR)}
  if [ -z "$client" ]; then
    client=$(osascript -e 'POSIX path of (choose folder with prompt "Choose your WildStar folder (the one that contains Client64)")' 2>/dev/null) ||
      die "no client folder. Pass --client-dir DIR"
  fi
  client_ok "$client" || die "Client64/WildStar64.exe is not in $client"
  client=$(cd "$client" && pwd -P)
  if inside_install "$client"; then die "$client is inside $HOME_DIR, which uninstall removes; move the client to a folder of its own"; fi
  lang=${lang:-$(config_get LANGUAGE)}
  lang=${lang:-$(default_lang "$client")}
  valid_lang "$lang" || die "--lang is en, de or fr"
  if [ -e "$APP" ] && ! is_our_app "$APP"; then die "$APP exists and was not made by this script; move it, then run this again"; fi

  mkdir -p "$HOME_DIR"
  install_wine
  install_moltenvk
  write_shim
  make_prefix
  copy_tools
  local dumps
  dumps=$(config_get CRASH_DUMPS)
  mkdir -p "$(dirname "$APP")"
  make_app "$APP" "$client"
  config_write "$server" "$client" "$lang" "${dumps:-0}"
  say "Installed. Start the game from: $APP"
}

# Which Windows-side starter runs: tools/macos/wildstar-wine.sh, with this install's Wine.
run_game() {
  WILDSTAR_WINE=$SHIM WILDSTAR_WINE_ARGS="" WILDSTAR_PREFIX=$PREFIX WILDSTAR_CLIENT_DIR=$1 \
    WILDSTAR_STATE_DIR=$HOME_DIR WILDSTAR_LANG=$2 "$HERE/wildstar-wine.sh" "$3"
}

cmd_play() {
  [ $# -eq 0 ] || die "play takes no options"
  local server client lang
  server=$(config_get SERVER)
  client=$(config_get CLIENT_DIR)
  lang=$(config_get LANGUAGE)
  [ -x "$SHIM" ] || die "not installed. Run: tools/macos/bezgelor-macos.sh install"
  mkdir -p "$HOME_DIR/logs"
  [ ! -f "$LOG_FILE" ] || mv "$LOG_FILE" "${LOG_FILE%.log}.previous.log"
  say "Log: $LOG_FILE"
  exec 3>&2 >"$LOG_FILE" 2>&1
  TO_TERMINAL=1
  date
  valid_host "$server" || die "'$server' is not a valid server address (in $CONF_FILE)"
  valid_lang "$lang" || die "LANGUAGE in $CONF_FILE is en, de or fr"
  client_ok "$client" || die "the client is not in $client (moved, or a drive not mounted?). Run install --client-dir again"
  # For errors it survives, such as a server message it does not know, the client writes a report with a call
  # stack and a memory dump, using its own dbghelp.dll. Under Wine that froze the game for 15 to 20 seconds.
  [ "$(config_get CRASH_DUMPS)" = 1 ] || export WINEDLLOVERRIDES="dbghelp=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}"
  say "server $server, language $lang"

  local start=$SECONDS rc=0
  run_game "$client" "$lang" "$server" || rc=$?
  # Seen on the first starts after installing: Wine's desktop comes up too late and no window opens.
  # The cause is not known; one more try.
  if [ $((SECONDS - start)) -lt 60 ] && grep -q nodrv_CreateWindow "$LOG_FILE"; then
    say "No window: second try."
    wineserver_run -k || true
    wineserver_run -w || true
    start=$SECONDS rc=0
    run_game "$client" "$lang" "$server" || rc=$?
  fi
  [ $((SECONDS - start)) -ge "$MIN_RUN" ] || die "the game closed right after starting (Wine status $rc)"
  # after a real session a status is only noted: a game that was force-quit did start
  [ $rc -eq 0 ] || say "Wine ended with status $rc"
}

cmd_doctor() {
  local bad=0 server client
  check() { # label command...
    local label=$1
    shift
    if "$@" >/dev/null 2>&1; then say "ok       $label"; else say "PROBLEM  $label"; bad=1; fi
  }
  server=$(config_get SERVER)
  client=$(config_get CLIENT_DIR)
  say "macOS $(sw_vers -productVersion), $(uname -m)"
  [ "$(uname -m)" != arm64 ] || check "Rosetta 2" arch -x86_64 /usr/bin/true
  check "command line tools" xcode-select -p
  check "Wine installed ($HOME_DIR)" test -x "$SHIM"
  check "graphics layer (DXVK)" test -d "$HOME_DIR/renderer/dxvk/wine"
  check "Wine prefix" test -d "$PREFIX/drive_c"
  check "client in ${client:-<not set>}" client_ok "$client"
  check "application $APP" is_our_app "$APP"
  local port
  if [ -n "$server" ]; then
    for port in 6600 23115 24000; do # auth, realm, world
      check "server $server answers on port $port" nc -z -G 5 -w 5 "$server" "$port"
    done
  fi
  return $bad
}

cmd_uninstall() {
  local answer="" client
  [ $# -eq 0 ] || die "uninstall takes no options"
  client=$(config_get CLIENT_DIR)
  if [ -n "$client" ] && inside_install "$client"; then die "the client, $client, is inside $HOME_DIR; move it first. Nothing removed"; fi
  say "This removes:"
  if is_our_app "$APP"; then say "  $APP"; fi
  say "  Wine and the prefix with the game's settings and add-ons, in $HOME_DIR"
  say "  $CONF_FILE"
  say "The client folder is not touched."
  printf 'Type yes to remove: '
  read -r answer || true
  [ "$answer" = yes ] || die "nothing removed"
  [ ! -x "$HOME_DIR/engine/wswine.bundle/bin/wineserver" ] || wineserver_run -k 2>/dev/null || true
  if is_our_app "$APP"; then rm -rf "$APP"; fi
  # Only what install made. rm does not follow links: the prefix's link to the client, and Wine's links to
  # your folders, go alone.
  local item
  for item in bin cache engine lib logs moltenvk prefix renderer tools versions wildstar-start.exe; do
    rm -rf "${HOME_DIR:?}/$item"
  done
  rmdir "$HOME_DIR" 2>/dev/null || say "  (kept $HOME_DIR: it holds files this script did not make)"
  rm -f "$CONF_FILE"
  say "Removed."
}

main() {
  init_paths
  local cmd=${1:-}
  [ $# -eq 0 ] || shift
  case $cmd in
    install) cmd_install "$@" ;;
    play) cmd_play "$@" ;;
    doctor) cmd_doctor ;;
    uninstall) cmd_uninstall "$@" ;;
    -h | --help | help) usage ;;
    *) usage; exit 2 ;;
  esac
}

if [ -z "${BEZGELOR_SOURCE_ONLY:-}" ]; then main "$@"; fi
