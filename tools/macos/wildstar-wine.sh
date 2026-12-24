#!/usr/bin/env bash
# Run the WildStar client under a Wine on macOS (CrossOver, Game Porting Toolkit, or a plain Wine build)
# against a Bezgelor server. Works with the bash and python3 that macOS ships.
# In testing with the Wine that bezgelor-macos.sh installs; untested with CrossOver and Game Porting Toolkit.
#
#   tools/macos/wildstar-wine.sh <server> [extra client arguments]
#
# Environment:
#   WILDSTAR_WINE        full path of the wine binary to use (required). Examples:
#                          CrossOver:  /Applications/CrossOver.app/Contents/SharedSupport/CrossOver/bin/wine
#                          GPTK cask:  the wine64 inside "Game Porting Toolkit.app" (find it, see macos.md)
#   WILDSTAR_WINE_ARGS   extra arguments put before the program, for example "--bottle WildStar" for
#                        CrossOver. Split on spaces; default empty.
#   WILDSTAR_PREFIX      the prefix / bottle folder (the one that holds drive_c). Required.
#                        CrossOver: "$HOME/Library/Application Support/CrossOver/Bottles/WildStar"
#   WILDSTAR_CLIENT_DIR  the folder that holds Client64/ (your own client). Required.
#   WILDSTAR_STATE_DIR   where wildstar-start.exe is written; default $HOME/.local/share/bezgelor
#   WILDSTAR_LANG        game language (en, de or fr); default en
#
# Same idea as tools/linux/wildstar-proton.sh: the install folder in the prefix becomes a link to your
# client, and a tiny starter program (tools/linux/mkstart.py) gives WildStar64.exe a command line that
# starts with /auth. The starter also keeps COM's shared apartment alive in the game (mkstart.py --com-mta);
# without that, add-on images stay black under Wine.
set -euo pipefail

if [ $# -lt 1 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
  sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
  exit 2
fi
SERVER=$1
shift

: "${WILDSTAR_WINE:?set WILDSTAR_WINE to the wine binary (see the header of this script)}"
: "${WILDSTAR_PREFIX:?set WILDSTAR_PREFIX to the prefix or bottle folder}"
: "${WILDSTAR_CLIENT_DIR:?set WILDSTAR_CLIENT_DIR to the folder that holds Client64/}"
[ -x "$WILDSTAR_WINE" ] || { echo "not executable: $WILDSTAR_WINE" >&2; exit 1; }
[ -f "$WILDSTAR_CLIENT_DIR/Client64/WildStar64.exe" ] || { echo "not found: $WILDSTAR_CLIENT_DIR/Client64/WildStar64.exe" >&2; exit 1; }
[ -d "$WILDSTAR_PREFIX/drive_c" ] || { echo "no drive_c in $WILDSTAR_PREFIX: create the prefix/bottle first" >&2; exit 1; }

REAL_CLIENT=$(cd "$WILDSTAR_CLIENT_DIR" && pwd -P)   # no readlink -f on macOS
INSTALL_PARENT="$WILDSTAR_PREFIX/drive_c/Program Files (x86)/NCSOFT"
INSTALL_DIR="$INSTALL_PARENT/WildStar"
mkdir -p "$INSTALL_PARENT"
if [ -L "$INSTALL_DIR" ]; then
  ln -sfn "$REAL_CLIENT" "$INSTALL_DIR"
elif [ -e "$INSTALL_DIR" ]; then
  # Never advise deleting it before knowing it is not the client: the client may live right there.
  REAL_INSTALL=$(cd "$INSTALL_DIR" && pwd -P)
  case "$REAL_CLIENT/" in
    "$REAL_INSTALL/") ;; # the client itself is the install folder: nothing to link
    "$REAL_INSTALL/"*)
      echo "error: your client folder $REAL_CLIENT is inside $INSTALL_DIR; keep the client outside the install folder" >&2
      exit 1 ;;
    *)
      case "$REAL_INSTALL/" in
        "$REAL_CLIENT/"*)
          echo "error: $INSTALL_DIR lies inside your client folder; use a prefix outside the client" >&2
          exit 1 ;;
        *)
          echo "warning: $INSTALL_DIR is a real folder (a copy made by the retail launcher), not your client folder $REAL_CLIENT; rename it (for example add .old), then run again" >&2 ;;
      esac ;;
  esac
else
  ln -s "$REAL_CLIENT" "$INSTALL_DIR"
fi

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
STATE=${WILDSTAR_STATE_DIR:-$HOME/.local/share/bezgelor}
mkdir -p "$STATE"
CMDLINE="/auth $SERVER /authNc $SERVER /lang ${WILDSTAR_LANG:-en} /patcher $SERVER /SettingsKey WildStar /realmDataCenterId 9"
[ $# -eq 0 ] || CMDLINE="$CMDLINE $*"
python3 -I "$HERE/../linux/mkstart.py" --com-mta "$STATE/wildstar-start.exe" \
  'C:\Program Files (x86)\NCSOFT\WildStar\Client64\WildStar64.exe' "$CMDLINE"

export WINEPREFIX=$WILDSTAR_PREFIX
cd "$REAL_CLIENT/Client64"
# shellcheck disable=SC2086  # WILDSTAR_WINE_ARGS is meant to split
exec "$WILDSTAR_WINE" ${WILDSTAR_WINE_ARGS:-} "$STATE/wildstar-start.exe"
