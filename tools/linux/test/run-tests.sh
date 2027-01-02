#!/usr/bin/env bash
# Tests for tools/linux/bezgelor-linux.sh. No test framework: plain bash, run with
#
#   tools/linux/test/run-tests.sh
#
# Every test runs in a temporary HOME; the real prefix and configuration are never touched. Fake
# lspci / pacman / dpkg / rpm / dnf programs (written below) stand in for the system's.
set -uo pipefail
# The script runs main() when executed; the tests source it.
export BEZGELOR_SOURCE_ONLY=1

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT=$HERE/../bezgelor-linux.sh
FIX=$HERE/fixtures
WORK=$(mktemp -d "${TMPDIR:-/tmp}/bezgelor-linux-test.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

PASSED=0
FAILED=0

ok() { PASSED=$((PASSED + 1)); }
bad() {
  FAILED=$((FAILED + 1))
  printf 'FAIL: %s\n' "$1" >&2
  [[ -z ${2:-} ]] || printf '%s\n' "$2" | sed 's/^/      /' >&2
}
assert_eq() { # name expected actual
  if [[ $2 == "$3" ]]; then ok; else bad "$1" "expected: $2
actual:   $3"; fi
}
assert_has() { # name needle haystack
  if [[ $3 == *"$2"* ]]; then ok; else bad "$1" "missing: $2
in:
$3"; fi
}
assert_lacks() { # name needle haystack
  if [[ $3 != *"$2"* ]]; then ok; else bad "$1" "unexpected: $2
in:
$3"; fi
}

# ---- fake system programs ---------------------------------------------------------------------
STUBS=$WORK/stubs
mkdir -p "$STUBS"
cat >"$STUBS/lspci" <<'EOF'
#!/bin/sh
[ -n "$FAKE_LSPCI" ] && cat "$FAKE_LSPCI"
EOF
for p in pacman dpkg-query rpm; do
  printf '#!/bin/sh\n[ "$1" = "-Si" ] && exit 0\nexit 1\n' >"$STUBS/$p"
done
printf '#!/bin/sh\nexit 0\n' >"$STUBS/dpkg"
printf '#!/bin/sh\nexit 0\n' >"$STUBS/dnf"
printf '#!/bin/sh\necho "umu-launcher version 9.9.9 (test)"\n' >"$STUBS/umu-run"
chmod +x "$STUBS"/*
export PATH="$STUBS:$PATH"

# A client folder with the files install and doctor look for.
CLIENT=$WORK/WildStar
mkdir -p "$CLIENT/Client64" "$CLIENT/Patch"
: >"$CLIENT/Client64/WildStar64.exe"
: >"$CLIENT/Patch/ClientData.archive"

# A fake 32-bit and 64-bit library tree.
LIB32=$WORK/lib32
LIB64=$WORK/lib64
mkdir -p "$LIB32" "$LIB64"
printf '\177ELF\001\001\001' >"$LIB32/libvulkan.so.1"
printf '\177ELF\001\001\001' >"$LIB32/libvulkan_intel.so"
printf '\177ELF\002\001\001' >"$LIB64/libvulkan.so.1"
printf '\177ELF\002\001\001' >"$LIB64/libvulkan_intel.so"

new_home() {
  local h
  h=$(mktemp -d "$WORK/home.XXXXXX")
  echo "$h"
}

# in_script HOME VARS... -- command: run a command with the script sourced, in a clean environment.
run_fn() { # home os-release lspci -- code
  local home=$1 osr=$2 gpu=$3
  shift 4
  env -i HOME="$home" PATH="$PATH" TMPDIR="$WORK" BEZGELOR_SOURCE_ONLY=1 \
    BEZGELOR_OS_RELEASE="$FIX/os-release/$osr" FAKE_LSPCI="${gpu:+$FIX/lspci/$gpu}" \
    BEZGELOR_LIBDIRS32="$LIB32" BEZGELOR_LIBDIRS64="$LIB64" BEZGELOR_LD32="$LIB32/ld-linux.so.2" \
    BEZGELOR_PACMAN_CONF="$WORK/pacman.conf" \
    bash -c 'source "$1"; init_paths; set_colours; shift; eval "$@"' _ "$SCRIPT" "$@"
}
printf '[options]\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' >"$WORK/pacman.conf"

# ---- distribution detection ---------------------------------------------------------------------
detect() { run_fn "$(new_home)" "$1" "" -- "detect_family \"\$OS_RELEASE\""; }
for pair in arch:arch omarchy:arch manjaro:arch endeavouros:arch steamos:steamos debian:debian ubuntu:debian \
  mint:debian pop:debian fedora:fedora nobara:fedora opensuse:suse alpine:unknown; do
  assert_eq "detect_family ${pair%%:*}" "${pair##*:}" "$(detect "${pair%%:*}")"
done
assert_eq "detect_family on a missing file" "unknown" "$(run_fn "$(new_home)" arch "" -- 'detect_family /nonexistent')"

# ---- GPU detection and package mapping ----------------------------------------------------------
gpus() { run_fn "$(new_home)" arch "$1" -- 'detect_gpus'; }
assert_eq "gpu intel" "intel" "$(gpus intel)"
assert_eq "gpu amd" "amd" "$(gpus amd)"
assert_eq "gpu nvidia" "nvidia" "$(gpus nvidia)"
assert_eq "gpu hybrid" "intel nvidia" "$(gpus hybrid)"

pk() { run_fn "$(new_home)" "$1" "" -- "pkg_list $2 '$3'"; }
assert_eq "arch intel packages" "lib32-glibc lib32-mesa lib32-vulkan-icd-loader vulkan-icd-loader lib32-vulkan-intel vulkan-intel" "$(pk arch arch intel)"
assert_has "arch amd packages" "lib32-vulkan-radeon" "$(pk arch arch amd)"
assert_has "arch nvidia packages" "lib32-nvidia-utils" "$(pk arch arch nvidia)"
assert_eq "debian packages" "libc6:i386 libvulkan1 libvulkan1:i386 mesa-vulkan-drivers mesa-vulkan-drivers:i386" "$(pk debian debian intel)"
assert_eq "fedora packages" "glibc.i686 vulkan-loader vulkan-loader.i686 mesa-vulkan-drivers mesa-vulkan-drivers.i686" "$(pk fedora fedora amd)"
assert_has "suse intel packages" "libvulkan_intel-32bit" "$(pk opensuse suse intel)"
assert_eq "unknown family has no packages" "" "$(pk alpine unknown intel)"

# ---- configuration -------------------------------------------------------------------------------
H=$(new_home)
run_fn "$H" arch "" -- 'config_write play.example /games/WildStar /prefix/dir' >/dev/null
assert_eq "config file text" 'SERVER="play.example"
CLIENT_DIR="/games/WildStar"
PREFIX="/prefix/dir"' "$(grep -v '^#' "$H/.config/bezgelor/linux.conf")"
assert_eq "config_get" "/games/WildStar" "$(run_fn "$H" arch "" -- 'config_get "$CONF_FILE" CLIENT_DIR')"
assert_eq "load_settings reads the file" "play.example|/games/WildStar|/prefix/dir" \
  "$(run_fn "$H" arch "" -- 'SERVER="" CLIENT_DIR="" PREFIX=""; load_settings; echo "$SERVER|$CLIENT_DIR|$PREFIX"')"
assert_eq "environment beats the file" "other.example" \
  "$(env BEZGELOR_SERVER=other.example bash -c 'source "$1"; HOME="$2"; init_paths; SERVER=""; CLIENT_DIR=""; PREFIX=""; load_settings; echo "$SERVER"' _ "$SCRIPT" "$H")"
assert_eq "valid host" "ok" "$(run_fn "$H" arch "" -- 'valid_host bezgelor.com && valid_host 192.0.2.10 && ! valid_host "a b" && ! valid_host "x;y" && echo ok')"

# ---- doctor output ------------------------------------------------------------------------------
out=$(run_fn "$H" arch "" -- 'result PASS "Label" "detail"; result FAIL "Bad thing" "broken" "do this"; result WARN "Odd" "hmm"; echo "$D_PASS $D_WARN $D_FAIL"')
assert_has "result PASS line" "PASS  Label                  detail" "$out"
assert_has "result FAIL line and fix" "FAIL  Bad thing              broken
      Fix: do this" "$out"
assert_has "result counters" "1 1 1" "$out"
assert_lacks "result WARN without a fix has no Fix line" "Fix: hmm" "$out"

# ---- the installer in dry-run, per distribution --------------------------------------------------
dry() { # os-release gpu
  run_fn "$(new_home)" "$1" "$2" -- "cmd_install --dry-run --server play.example --client-dir '$CLIENT'" 2>&1
}
arch_out=$(dry arch intel)
assert_has "arch: pacman command" "sudo pacman -S --needed --noconfirm lib32-glibc lib32-mesa lib32-vulkan-icd-loader vulkan-icd-loader lib32-vulkan-intel vulkan-intel" "$arch_out"
debian_out=$(dry ubuntu intel)
assert_has "ubuntu: add the architecture" "sudo dpkg --add-architecture i386" "$debian_out"
assert_has "ubuntu: apt command" "sudo apt-get install -y libc6:i386 libvulkan1 libvulkan1:i386 mesa-vulkan-drivers mesa-vulkan-drivers:i386" "$debian_out"
fedora_out=$(run_fn "$(new_home)" fedora amd -- "find_umu() { return 1; }; cmd_install --dry-run --server play.example --client-dir '$CLIENT'" 2>&1)
assert_has "fedora: dnf command" "sudo dnf install -y glibc.i686 vulkan-loader vulkan-loader.i686 mesa-vulkan-drivers mesa-vulkan-drivers.i686 umu-launcher" "$fedora_out"
suse_out=$(dry opensuse intel)
assert_has "suse: zypper command" "sudo zypper --non-interactive install glibc-32bit libvulkan1 libvulkan1-32bit libvulkan_intel libvulkan_intel-32bit" "$suse_out"
unknown_out=$(dry alpine intel)
assert_has "unknown: prints what to install" "This distribution is not handled automatically" "$unknown_out"
steam_out=$(dry steamos intel)
assert_has "steamos: nothing to install" "Nothing to install" "$steam_out"
assert_has "dry run changes nothing" "Dry run: nothing is changed" "$arch_out"
assert_has "dry run asks no question and says so" "yes (dry run)" "$arch_out"
assert_has "dry run writes the config text" 'SERVER="play.example"' "$arch_out"
assert_has "dry run shows the desktop entry" "bezgelor-launcher.desktop" "$arch_out"

# a dry run leaves the home folder empty
H=$(new_home)
run_fn "$H" arch intel -- "cmd_install --dry-run --server play.example --client-dir '$CLIENT'" >/dev/null 2>&1
assert_eq "dry run creates no files" "" "$(find "$H" -mindepth 1 | head -n 1)"

# bad client folder
bad_out=$(run_fn "$(new_home)" arch intel -- "cmd_install --dry-run --server play.example --client-dir '$WORK'" 2>&1 || true)
assert_has "install rejects a folder without Client64" "is not a WildStar client folder" "$bad_out"
bad_out=$(run_fn "$(new_home)" arch intel -- "cmd_install --dry-run --server 'a b' --client-dir '$CLIENT'" 2>&1 || true)
assert_has "install rejects an invalid server" "not a valid server address" "$bad_out"

# ---- play in dry-run -----------------------------------------------------------------------------
H=$(new_home)
mkdir -p "$H/bin"
printf '#!/bin/sh\nexit 0\n' >"$H/bin/umu-run"
chmod +x "$H/bin/umu-run"
: >"$LIB32/ld-linux.so.2"
play_out=$(run_fn "$H" arch intel -- "UMU_RUN='$H/bin/umu-run'; cmd_play --dry-run --server play.example --client-dir '$CLIENT' -- /extra" 2>&1)
assert_has "play command line" "/auth play.example /authNc play.example /lang en /patcher play.example /SettingsKey WildStar /realmDataCenterId 9 /extra" "$play_out"
assert_has "play links the install folder" "ln -s $CLIENT" "$play_out"
# The guide's way to start with Direct3D 9.
play_out=$(run_fn "$H" arch intel -- "UMU_RUN='$H/bin/umu-run'; cmd_play --dry-run --server play.example --client-dir '$CLIENT' -dx9" 2>&1)
assert_has "play: an option it does not know goes to the client" "/realmDataCenterId 9 -dx9" "$play_out"
rm -f "$LIB32/ld-linux.so.2"
play_out=$(run_fn "$H" arch intel -- "UMU_RUN='$H/bin/umu-run'; cmd_play --dry-run --server play.example --client-dir '$CLIENT'" 2>&1 || true)
assert_has "play refuses without the 32-bit loader" "no 32-bit loader" "$play_out"

# ---- play takes Proton's replacement of the client's interface font out ------------------------------
H=$(new_home)
FP=$H/prefix
mkdir -p "$FP/drive_c" "$H/bin"
printf '#!/bin/sh\ncp "$WINEPREFIX/user.reg" "$HOME/at-start.reg"\n' >"$H/bin/umu-run"
chmod +x "$H/bin/umu-run"
# as GE-Proton11 writes it; the same names in another section are not ours
cat >"$FP/user.reg" <<'EOF'
WINE REGISTRY Version 2
;; All keys relative to \\User\\S-1-5-21-0-0-0-1000

[Software\\Other] 1792432430
"Segoe UI"="keep"

[Software\\Wine\\Fonts\\Replacements] 1792432430
#time=1dd5ff2cc71e000
"Palatino Linotype"="Times New Roman"
"Segoe UI"="Times New Roman"
"Segoe UI Semibold"="Times New Roman"
"Verdana"="Times New Roman"

[Software\\Wine\\WineDbg] 1792432430
"Segoe UI"="keep"
"ShowCrashDialog"=dword:00000000
EOF
grep -v '^"Segoe UI.*"="Times New Roman"' "$FP/user.reg" >"$H/expected.reg"
font_play="UMU_RUN='$H/bin/umu-run'; cmd_play --server play.example --client-dir '$CLIENT' --prefix '$FP'"
font_doctor="SERVER=127.0.0.1; CLIENT_DIR='$CLIENT'; PREFIX='$FP'; CONFIG_PRESENT=1; UMU_RUN='$H/bin/umu-run'; doctor_run"
: >"$LIB32/ld-linux.so.2"
doc_out=$(run_fn "$H" arch intel -- "$font_doctor" 2>&1 || true)
assert_has "doctor: the interface font is replaced" "WARN  Interface font" "$doc_out"
cp "$FP/user.reg" "$H/before.reg"
run_fn "$H" arch intel -- "$font_play --dry-run" >/dev/null 2>&1 || true
assert_eq "a dry run leaves the registry alone" "$(cat "$H/before.reg")" "$(cat "$FP/user.reg")"
run_fn "$H" arch intel -- "$font_play" >/dev/null 2>&1 || true
assert_eq "the two replacements are gone when the game starts, and nothing else" \
  "$(cat "$H/expected.reg")" "$(cat "$H/at-start.reg" 2>/dev/null)"
stamp=$(stat -c '%i %Y' "$FP/user.reg")
run_fn "$H" arch intel -- "$font_play" >/dev/null 2>&1 || true
assert_eq "a second start does not write the file" "$stamp" "$(stat -c '%i %Y' "$FP/user.reg")"
doc_out=$(run_fn "$H" arch intel -- "$font_doctor" 2>&1 || true)
assert_has "doctor: the interface font is the client's own" "PASS  Interface font" "$doc_out"
rm -f "$FP/user.reg" "$H/at-start.reg"
play_out=$(run_fn "$H" arch intel -- "$font_play && echo started" 2>&1 || true)
assert_lacks "a prefix without a registry file is no error" "sed:" "$play_out"
rm -f "$LIB32/ld-linux.so.2"

# ---- doctor in a prepared home -------------------------------------------------------------------
H=$(new_home)
mkdir -p "$H/.local/share/Steam/compatibilitytools.d/GE-Proton99-1" "$H/.local/share/bezgelor/prefix/drive_c/Program Files (x86)/NCSOFT"
ln -s "$CLIENT" "$H/.local/share/bezgelor/prefix/drive_c/Program Files (x86)/NCSOFT/WildStar"
: >"$H/.local/share/bezgelor/wildstar-start.exe"
printf 'x' >"$H/.local/share/bezgelor/wildstar-start.exe"
: >"$LIB32/ld-linux.so.2"
doc_out=$(run_fn "$H" arch intel -- "SERVER=127.0.0.1; CLIENT_DIR='$CLIENT'; PREFIX=\"\$STATE_DIR/prefix\"; CONFIG_PRESENT=1; UMU_RUN='$H/bin/umu-run'; doctor_run" 2>&1 || true)
assert_has "doctor: loader" "PASS  32-bit loader" "$doc_out"
assert_has "doctor: 32-bit driver" "PASS  Vulkan driver (32) intel" "$doc_out"
assert_has "doctor: proton" "PASS  GE-Proton              GE-Proton99-1" "$doc_out"
assert_has "doctor: link" "PASS  Install folder link" "$doc_out"
assert_has "doctor: server port names the failing port" "FAIL  Server Auth port 6600" "$doc_out"
rm -f "$LIB32/ld-linux.so.2" "$LIB32/libvulkan_intel.so"
doc_out=$(run_fn "$H" arch intel -- "SERVER=127.0.0.1; CLIENT_DIR='$CLIENT'; PREFIX=\"\$STATE_DIR/prefix\"; CONFIG_PRESENT=1; doctor_run" 2>&1 || true)
assert_has "doctor: missing loader is a FAIL with the package command" "FAIL  32-bit loader" "$doc_out"
assert_has "doctor: fix names the packages" "Fix: sudo pacman -S --needed --noconfirm lib32-glibc" "$doc_out"
assert_has "doctor: missing 32-bit driver" "FAIL  Vulkan driver (32) intel" "$doc_out"
# a copy instead of a link
rm "$H/.local/share/bezgelor/prefix/drive_c/Program Files (x86)/NCSOFT/WildStar"
mkdir "$H/.local/share/bezgelor/prefix/drive_c/Program Files (x86)/NCSOFT/WildStar"
doc_out=$(run_fn "$H" arch intel -- "SERVER=127.0.0.1; CLIENT_DIR='$CLIENT'; PREFIX=\"\$STATE_DIR/prefix\"; CONFIG_PRESENT=1; doctor_run" 2>&1 || true)
assert_has "doctor: a copied install folder is a FAIL" "FAIL  Install folder link" "$doc_out"

# ---- the report removes what identifies the person -----------------------------------------------
rep=$(HOME=/home/exampleuser USER=exampleuser bash -c 'source "$1"; SERVER=10.9.8.7; printf "%s\n" "/home/exampleuser/x user exampleuser connects 192.168.1.5 and 10.9.8.7 file WildStar64.16042.Error.00007FF.1.NEXUS-SIX.251213.120931.log" | report_filter' _ "$SCRIPT")
# shellcheck disable=SC2088  # a literal ~ is what the filter writes
assert_has "report: home folder" "~/x" "$rep"
assert_lacks "report: user name" "exampleuser" "$rep"
assert_has "report: other IPs hidden" "x.x.x.x" "$rep"
assert_has "report: server kept" "10.9.8.7" "$rep"
assert_lacks "report: computer name in a crash file" "NEXUS-SIX" "$rep"

# ---- uninstall keeps the client ------------------------------------------------------------------
H=$(new_home)
run_fn "$H" arch "" -- "SERVER=''; CLIENT_DIR='$CLIENT'; config_write play.example '$CLIENT' \"\$STATE_DIR/prefix\"; mkdir -p \"\$BIN_DIR\"; : >\"\$LAUNCHER\"" >/dev/null
run_fn "$H" arch "" -- "cmd_uninstall --yes" >/dev/null 2>&1
assert_eq "uninstall removed the launcher" "no" "$([[ -e $H/.local/bin/bezgelor-launcher ]] && echo yes || echo no)"
assert_eq "uninstall removed the configuration" "no" "$([[ -e $H/.config/bezgelor/linux.conf ]] && echo yes || echo no)"
assert_eq "uninstall keeps the client folder" "yes" "$([[ -f $CLIENT/Client64/WildStar64.exe ]] && echo yes || echo no)"


# ---- piped run: curl ... | bash -s -- install ---------------------------------------------------------
# The script is fed on standard input, as the one-line command does. It has no file, so the launcher is
# downloaded from the address baked into the script (a local web server stands in for the portal).
SERVE=$WORK/serve
mkdir -p "$SERVE/downloads"
cp "$SCRIPT" "$SERVE/downloads/bezgelor-linux.sh"
python3 -I - "$SERVE" "$WORK/port" >"$WORK/http.log" 2>&1 <<'PY' &
import functools, http.server, sys
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[1])
srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
open(sys.argv[2], "w").write(str(srv.server_address[1]))
srv.serve_forever()
PY
HTTP_PID=$!
trap 'kill "$HTTP_PID" 2>/dev/null; rm -rf "$WORK"' EXIT
for _ in $(seq 1 50); do [[ -s $WORK/port ]] && break; sleep 0.1; done
URL=http://127.0.0.1:$(cat "$WORK/port")/downloads/bezgelor-linux.sh
BAKED=$WORK/baked.sh
sed "s|^BEZGELOR_INSTALLER_URL=\"\"|BEZGELOR_INSTALLER_URL=\"$URL\"|; s|^BAKED_SERVER=\"\"|BAKED_SERVER=\"play.example\"|" "$SCRIPT" >"$BAKED"

piped() { # home script args...: run the script from a pipe, in a clean environment
  local home=$1 script=$2
  shift 2
  env -i HOME="$home" PATH="$PATH" TMPDIR="$WORK" BEZGELOR_OS_RELEASE="$FIX/os-release/arch" \
    FAKE_LSPCI="$FIX/lspci/intel" BEZGELOR_PACMAN_CONF="$WORK/pacman.conf" \
    BEZGELOR_LIBDIRS32="$LIB32" BEZGELOR_LIBDIRS64="$LIB64" BEZGELOR_LD32="$LIB32/ld-linux.so.2" \
    bash -s -- "$@" <"$script" 2>&1
}

H=$(new_home)
out=$(piped "$H" "$BAKED" install --dry-run --client-dir "$CLIENT")
assert_has "piped dry run starts" "Bezgelor installer for Linux" "$out"
assert_has "piped dry run uses the baked server" "Server:   play.example" "$out"
assert_has "piped dry run downloads the launcher" "+ download $URL to $H/.local/bin/bezgelor-launcher" "$out"
assert_eq "piped dry run creates no files" "" "$(find "$H" -mindepth 1 | head -n 1)"

: >"$LIB32/ld-linux.so.2"
printf '\177ELF\001\001\001' >"$LIB32/libvulkan_intel.so"
H=$(new_home)
out=$(piped "$H" "$BAKED" install --yes --no-packages --no-warmup --client-dir "$CLIENT")
assert_has "piped install downloads the launcher" "launcher downloaded: $H/.local/bin/bezgelor-launcher" "$out"
assert_eq "piped install: the launcher is executable" "yes" "$([[ -x $H/.local/bin/bezgelor-launcher ]] && echo yes || echo no)"
assert_eq "piped install: the launcher is the served script" "yes" \
  "$(cmp -s "$H/.local/bin/bezgelor-launcher" "$SERVE/downloads/bezgelor-linux.sh" && echo yes || echo no)"
assert_has "piped install: menu entry" "Name=Bezgelor" "$(cat "$H/.local/share/applications/bezgelor-launcher.desktop")"
assert_has "piped install: config" 'SERVER="play.example"' "$(cat "$H/.config/bezgelor/linux.conf")"
assert_has "piped install: doctor ran" "passed," "$out"
rm -f "$LIB32/ld-linux.so.2"

# an install made under the game's name (bezgelor-wildstar) is replaced, not duplicated
: >"$LIB32/ld-linux.so.2"
printf '\177ELF\001\001\001' >"$LIB32/libvulkan_intel.so"
H=$(new_home)
mkdir -p "$H/.local/bin" "$H/.local/share/applications"
printf '#!/bin/sh\n' >"$H/.local/bin/bezgelor-wildstar"
printf '[Desktop Entry]\n' >"$H/.local/share/applications/bezgelor-wildstar.desktop"
out=$(piped "$H" "$BAKED" install --yes --no-packages --no-warmup --client-dir "$CLIENT")
assert_has "legacy install: the old launcher is reported removed" "removed the old launcher file: $H/.local/bin/bezgelor-wildstar" "$out"
assert_eq "legacy install: the old launcher is gone" "gone" "$([[ -e $H/.local/bin/bezgelor-wildstar ]] && echo kept || echo gone)"
assert_eq "legacy install: the old menu entry is gone" "gone" "$([[ -e $H/.local/share/applications/bezgelor-wildstar.desktop ]] && echo kept || echo gone)"
assert_eq "legacy install: the new launcher is there" "yes" "$([[ -x $H/.local/bin/bezgelor-launcher ]] && echo yes || echo no)"
rm -f "$LIB32/ld-linux.so.2"

# the launcher download refuses something that is not this installer
mkdir -p "$SERVE/other"
printf '#!/usr/bin/env bash\necho hello\n' >"$SERVE/other/x.sh"
H=$(new_home)
out=$(run_fn "$H" arch "" -- "BEZGELOR_INSTALLER_URL=${URL%/downloads/*}/other/x.sh; fetch_launcher" 2>&1)
assert_has "launcher download rejects another script" "did not return this installer" "$out"
assert_eq "no launcher was installed" "no" "$([[ -e $H/.local/bin/bezgelor-launcher ]] && echo yes || echo no)"
out=$(run_fn "$(new_home)" arch "" -- "BEZGELOR_INSTALLER_URL=''; fetch_launcher" 2>&1)
assert_has "no file and no address is reported" "no file and no download address" "$out"

# ---- a script cut short never runs ---------------------------------------------------------------------
total=$(wc -l <"$BAKED")
H=$(new_home)
head -n $((total - 1)) "$BAKED" >"$WORK/cut-last.sh" # everything except the final call
out=$(piped "$H" "$WORK/cut-last.sh" install --yes --client-dir "$CLIENT")
assert_eq "script without its final call does nothing" "" "$out"
head -n $((total / 2)) "$BAKED" >"$WORK/cut-half.sh" # cut in the middle
out=$(piped "$H" "$WORK/cut-half.sh" install --yes --client-dir "$CLIENT" || true)
assert_lacks "script cut in the middle does not start" "Bezgelor installer for Linux" "$out"
assert_eq "cut scripts create no files" "" "$(find "$H" -mindepth 1 | head -n 1)"
head -n $((total / 2)) "$BAKED" >"$WORK/cut-half2.sh"
if run_fn "$H" arch "" -- "is_installer_script '$WORK/cut-half2.sh'" >/dev/null 2>&1; then bad "a half script passes is_installer_script"; else ok; fi
if run_fn "$H" arch "" -- "is_installer_script '$BAKED'" >/dev/null 2>&1; then ok; else bad "the complete script fails is_installer_script"; fi

# ---- the starter's command line ------------------------------------------------------------------
# WildStar64.exe opens the old patcher unless the FIRST word of its command line is /auth (or -auth).
H=$(new_home)
run_fn "$H" arch "" -- "write_starter '$WORK/start.exe' \"\$(client_cmdline play.example)\"" >/dev/null
starter_str() { python3 -I -c 'import sys; d=open(sys.argv[1],"rb").read()[0x200:]; o=int(sys.argv[2],16); print(d[o:o+0x800].decode("utf-16le").split("\0")[0])' "$WORK/start.exe" "$1"; }
assert_eq "starter: /auth is the first word" \
  "/auth play.example /authNc play.example /lang en /patcher play.example /SettingsKey WildStar /realmDataCenterId 9" "$(starter_str 400)"

# ---- Patch/*.index times -------------------------------------------------------------------------
# A small pack file like Patch/Patch.index, listing two files with size, SHA-1 and last-write time.
PC=$WORK/PatchClient
mkdir -p "$PC/Patch"
want_ns=$(python3 -I - "$PC/Patch" <<'EOF'
import datetime, hashlib, os, struct, sys
d = sys.argv[1]
files = {"A.index": b"alpha" * 100, "B.index": b"bravo" * 50}
when = datetime.datetime(2018, 9, 17, 23, 1, 45, 142225)
ft = (when - datetime.datetime(1601, 1, 1)) // datetime.timedelta(microseconds=1) * 10 + 8
names, entries, off = b"", b"", 0
for n, data in files.items():
    entries += struct.pack("<IIQQQ", off, 1, ft, len(data), len(data)) + hashlib.sha1(data).digest() + b"\0" * 4
    names += n.encode() + b"\0"
    off += len(n) + 1
    open(os.path.join(d, n), "wb").write(data)
dirblk = struct.pack("<II", 0, len(files)) + entries + names
aidx = b"XDIA" + struct.pack("<III", 1, 16042, 1)
body = bytearray(0x240)
body[:4] = b"KCAP"
aidx_off = len(body); body += aidx
dir_off = len(body); body += dirblk
table_off = len(body)
for o, n in ((0, 0), (dir_off, len(dirblk)), (aidx_off, len(aidx))):
    body += struct.pack("<QQ", o, n)
struct.pack_into("<QQQQ", body, 0x208, len(body), 0, table_off, 3)
struct.pack_into("<Q", body, 0x228, 2)
open(os.path.join(d, "Patch.index"), "wb").write(body)
print((ft - 116444736000000000) * 100)
EOF
)
touch -d '2018-09-18 08:01:44 UTC' "$PC/Patch/A.index" "$PC/Patch/B.index"
printf 'BRAVO%.0s' $(seq 50) >"$PC/Patch/B.index" # same size, different content
touch -d '2018-09-18 08:01:44 UTC' "$PC/Patch/B.index"
mtime_ns() { python3 -I -c 'import os,sys; print(os.stat(sys.argv[1]).st_mtime_ns)' "$1"; }
b_before=$(mtime_ns "$PC/Patch/B.index")
if out=$(run_fn "$(new_home)" arch "" -- "fix_patch_times '$PC' check" 2>&1); then
  bad "patch times: check passes with wrong times"
else
  ok
fi
assert_has "patch times: check names the file" "time      A.index" "$out"
out=$(run_fn "$(new_home)" arch "" -- "fix_patch_times '$PC' fix" 2>&1 || true)
assert_has "patch times: fix sets the time back" "A.index: set back to the listed time" "$out"
assert_eq "patch times: the exact listed time (100 ns)" "$want_ns" "$(mtime_ns "$PC/Patch/A.index")"
assert_has "patch times: a different file is reported" "B.index: checksum differs" "$out"
assert_eq "patch times: a different file is not touched" "$b_before" "$(mtime_ns "$PC/Patch/B.index")"
printf 'bravo%.0s' $(seq 50) >"$PC/Patch/B.index"
if out=$(run_fn "$(new_home)" arch "" -- "fix_patch_times '$PC' fix && fix_patch_times '$PC' check" 2>&1); then
  ok
else
  bad "patch times: check passes after fixing" "$out"
fi

# ---- Patch/*.index: a small drift is tolerated; an absent listed file is not a mismatch -----------
# The client appears to allow up to a 2 s difference, and Patch.index lists every language's files,
# which a client only has some of (an English client has no deDE.index, say).
PT=$WORK/PatchTolerance
mkdir -p "$PT/Patch"
python3 -I - "$PT/Patch" <<'EOF'
import datetime, hashlib, os, struct, sys
d = sys.argv[1]
files = {"Present.index": b"present" * 20, "OtherLang.index": b"other" * 20}
when = datetime.datetime(2018, 9, 17, 23, 1, 45, 0)
ft = (when - datetime.datetime(1601, 1, 1)) // datetime.timedelta(microseconds=1) * 10
names, entries, off = b"", b"", 0
for n, data in files.items():
    entries += struct.pack("<IIQQQ", off, 1, ft, len(data), len(data)) + hashlib.sha1(data).digest() + b"\0" * 4
    names += n.encode() + b"\0"
    off += len(n) + 1
    if n == "Present.index":
        open(os.path.join(d, n), "wb").write(data)  # OtherLang.index is never written
dirblk = struct.pack("<II", 0, len(files)) + entries + names
aidx = b"XDIA" + struct.pack("<III", 1, 16042, 1)
body = bytearray(0x240)
body[:4] = b"KCAP"
aidx_off = len(body); body += aidx
dir_off = len(body); body += dirblk
table_off = len(body)
for o, n in ((0, 0), (dir_off, len(dirblk)), (aidx_off, len(aidx))):
    body += struct.pack("<QQ", o, n)
struct.pack_into("<QQQQ", body, 0x208, len(body), 0, table_off, 3)
struct.pack_into("<Q", body, 0x228, 2)
open(os.path.join(d, "Patch.index"), "wb").write(body)
EOF
touch -d '2018-09-17 23:01:46 UTC' "$PT/Patch/Present.index"  # 1 s off: within tolerance
if out=$(run_fn "$(new_home)" arch "" -- "fix_patch_times '$PT' check" 2>&1); then ok; else bad "patch times: a 1 s drift still passes" "$out"; fi
assert_lacks "patch times: a 1 s drift is not reported as wrong" "Present.index: off by" "$out"
assert_has "patch times: an absent listed file is reported" "missing   OtherLang.index" "$out"
assert_has "patch times: an absent listed file counts as missing, not wrong" "RESULT missing=1 wrong=0 fixed=0" "$out"
touch -d '2018-09-17 20:00:00 UTC' "$PT/Patch/Present.index"  # hours off: outside tolerance
out=$(run_fn "$(new_home)" arch "" -- "fix_patch_times '$PT' check" 2>&1 || true)
assert_has "patch times: a multi-hour drift is still reported" "Present.index: off by" "$out"

# ---- Patch/*.index: a name with a path, or a symlink, is reported and never touched ----------------
PS=$WORK/PatchSkip
mkdir -p "$PS/Patch/sub"
: >"$PS/Patch/sub/Nested.index"
ln -s /etc/hostname "$PS/Patch/Link.index"
link_before=$(readlink "$PS/Patch/Link.index")
python3 -I - "$PS/Patch" <<'EOF'
import datetime, hashlib, os, struct, sys
d = sys.argv[1]
entries_list = [("sub/Nested.index", b"x"), ("Link.index", b"y"), ("Readme.txt", b"z")]
when = datetime.datetime(2018, 9, 17, 23, 1, 45, 0)
ft = (when - datetime.datetime(1601, 1, 1)) // datetime.timedelta(microseconds=1) * 10
names, entries, off = b"", b"", 0
for n, data in entries_list:
    entries += struct.pack("<IIQQQ", off, 1, ft, len(data), len(data)) + hashlib.sha1(data).digest() + b"\0" * 4
    names += n.encode() + b"\0"
    off += len(n) + 1
dirblk = struct.pack("<II", 0, len(entries_list)) + entries + names
aidx = b"XDIA" + struct.pack("<III", 1, 16042, 1)
body = bytearray(0x240)
body[:4] = b"KCAP"
aidx_off = len(body); body += aidx
dir_off = len(body); body += dirblk
table_off = len(body)
for o, n in ((0, 0), (dir_off, len(dirblk)), (aidx_off, len(aidx))):
    body += struct.pack("<QQ", o, n)
struct.pack_into("<QQQQ", body, 0x208, len(body), 0, table_off, 3)
struct.pack_into("<Q", body, 0x228, 2)
open(os.path.join(d, "Patch.index"), "wb").write(body)
EOF
out=$(run_fn "$(new_home)" arch "" -- "fix_patch_times '$PS' fix" 2>&1 || true)
assert_has "patch times: a name with a path is skipped" "skip      sub/Nested.index: not a plain" "$out"
assert_has "patch times: a non-.index name is skipped" "skip      Readme.txt: not a plain" "$out"
assert_has "patch times: a symlink is skipped" "skip      Link.index: is a symlink" "$out"
assert_eq "patch times: the symlink target is unchanged" "$link_before" "$(readlink "$PS/Patch/Link.index")"

# ---- the install step: a correct Patch index, or one missing a language file, is not a "Problem" --
# Regression check for the pipefail/grep interaction (fix_patch_times prints only RESULT when every
# time is already right, which must not read as a failure) and for absent language files.
install_client() { # DIR: a client folder whose Patch.index matches what is on disk, for cmd_install.
  mkdir -p "$1/Client64" "$1/Patch"
  : >"$1/Client64/WildStar64.exe"
  : >"$1/Patch/ClientData.archive"
}
IC1=$WORK/InstallClientOK
install_client "$IC1"
python3 -I - "$IC1/Patch" <<'EOF'
import datetime, hashlib, os, struct, sys
d = sys.argv[1]
data = b"x" * 37
when = datetime.datetime(2018, 9, 17, 23, 1, 45, 142225)
ft = (when - datetime.datetime(1601, 1, 1)) // datetime.timedelta(microseconds=1) * 10 + 8
entries = struct.pack("<IIQQQ", 0, 1, ft, len(data), len(data)) + hashlib.sha1(data).digest() + b"\0" * 4
dirblk = struct.pack("<II", 0, 1) + entries + b"Present.index\0"
aidx = b"XDIA" + struct.pack("<III", 1, 16042, 1)
body = bytearray(0x240)
body[:4] = b"KCAP"
aidx_off = len(body); body += aidx
dir_off = len(body); body += dirblk
table_off = len(body)
for o, n in ((0, 0), (dir_off, len(dirblk)), (aidx_off, len(aidx))):
    body += struct.pack("<QQ", o, n)
struct.pack_into("<QQQQ", body, 0x208, len(body), 0, table_off, 3)
struct.pack_into("<Q", body, 0x228, 2)
open(os.path.join(d, "Patch.index"), "wb").write(body)
want_ns = (ft - 116444736000000000) * 100
open(os.path.join(d, "Present.index"), "wb").write(data)
os.utime(os.path.join(d, "Present.index"), ns=(want_ns, want_ns))
EOF
out=$(run_fn "$(new_home)" arch "" -- \
  "cmd_install --yes --no-packages --no-warmup --server test.example --client-dir '$IC1'" 2>&1 || true)
assert_lacks "install: an already-correct Patch index raises no Problem" "Problem:" "$out"
assert_has "install: the Patch index step still tells the player" "Setting file times in $IC1/Patch" "$out"
assert_has "install: doctor confirms the Patch index times" "Patch index times" "$out"

IC2=$WORK/InstallClientLang
install_client "$IC2"
python3 -I - "$IC2/Patch" <<'EOF'
import datetime, hashlib, os, struct, sys
d = sys.argv[1]
files = {"Present.index": b"x" * 37, "deDE.index": b"y" * 12}  # deDE.index: an absent language file
when = datetime.datetime(2018, 9, 17, 23, 1, 45, 142225)
ft = (when - datetime.datetime(1601, 1, 1)) // datetime.timedelta(microseconds=1) * 10 + 8
names, entries, off = b"", b"", 0
for n, data in files.items():
    entries += struct.pack("<IIQQQ", off, 1, ft, len(data), len(data)) + hashlib.sha1(data).digest() + b"\0" * 4
    names += n.encode() + b"\0"
    off += len(n) + 1
    if n == "Present.index":
        open(os.path.join(d, n), "wb").write(data)
dirblk = struct.pack("<II", 0, len(files)) + entries + names
aidx = b"XDIA" + struct.pack("<III", 1, 16042, 1)
body = bytearray(0x240)
body[:4] = b"KCAP"
aidx_off = len(body); body += aidx
dir_off = len(body); body += dirblk
table_off = len(body)
for o, n in ((0, 0), (dir_off, len(dirblk)), (aidx_off, len(aidx))):
    body += struct.pack("<QQ", o, n)
struct.pack_into("<QQQQ", body, 0x208, len(body), 0, table_off, 3)
struct.pack_into("<Q", body, 0x228, 2)
open(os.path.join(d, "Patch.index"), "wb").write(body)
want_ns = (ft - 116444736000000000) * 100
os.utime(os.path.join(d, "Present.index"), ns=(want_ns, want_ns))
EOF
out=$(run_fn "$(new_home)" arch "" -- \
  "cmd_install --yes --no-packages --no-warmup --server test.example --client-dir '$IC2'" 2>&1 || true)
assert_lacks "install: a missing language file raises no Problem" "Problem:" "$out"
assert_has "install: doctor still passes with a missing language file" "PASS  Patch index times" "$out"

# ---- Patch/*.index: a client like a retail English one, and the edges of the check ------------------
# patch_client DIR NAME=STATE...: a client folder whose Patch/Patch.index lists NAME; STATE is ok (present,
# listed time), absent, 1s or 9h (present, that far off), size (listed time, another size), or bad (no
# valid Patch.index at all; then no NAME is needed).
patch_client() {
  local dir=$1
  shift
  mkdir -p "$dir/Client64" "$dir/Patch"
  : >"$dir/Client64/WildStar64.exe"
  : >"$dir/Patch/ClientData.archive"
  python3 -I - "$dir/Patch" "$@" <<'EOF'
import datetime, hashlib, os, struct, sys
d, specs = sys.argv[1], [s.split("=", 1) for s in sys.argv[2:]]
if specs == [["bad"]]:
    open(os.path.join(d, "Patch.index"), "wb").write(b"KCAP" + b"\0" * 16); sys.exit(0)
when = datetime.datetime(2018, 9, 17, 23, 1, 45, 142225)
ft = (when - datetime.datetime(1601, 1, 1)) // datetime.timedelta(microseconds=1) * 10 + 8
want_ns = (ft - 116444736000000000) * 100
names, entries, off = b"", b"", 0
for n, state in specs:
    data = n.encode() * 7
    entries += struct.pack("<IIQQQ", off, 1, ft, len(data), len(data)) + hashlib.sha1(data).digest() + b"\0" * 4
    names += n.encode() + b"\0"
    off += len(n) + 1
    if state == "absent" or "/" in n:
        continue
    p = os.path.join(d, n)
    open(p, "wb").write(data + (b"!" if state == "size" else b""))
    t = want_ns + {"1s": 1_000_000_000, "9h": 9 * 3600 * 1_000_000_000}.get(state, 0)
    os.utime(p, ns=(t, t))
dirblk = struct.pack("<II", 0, len(specs)) + entries + names
aidx = b"XDIA" + struct.pack("<III", 1, 16042, 1)
body = bytearray(0x240)
body[:4] = b"KCAP"
aidx_off = len(body); body += aidx
dir_off = len(body); body += dirblk
table_off = len(body)
for o, n in ((0, 0), (dir_off, len(dirblk)), (aidx_off, len(aidx))):
    body += struct.pack("<QQ", o, n)
struct.pack_into("<QQQQ", body, 0x208, len(body), 0, table_off, 3)
struct.pack_into("<Q", body, 0x228, 2)
open(os.path.join(d, "Patch.index"), "wb").write(body)
EOF
}
install_out() { run_fn "$(new_home)" arch "" -- "cmd_install --yes --no-packages --no-warmup --server test.example --client-dir '$1'" 2>&1 || true; }

# The retail list names six indexes; an English client has only three of them. It must install and pass.
OWN=$WORK/OwnerStyle
patch_client "$OWN" Bootstrap.index=ok ClientData.index=ok ClientDataEN.index=ok \
  Client.index=absent ClientDataDE.index=absent ClientDataFR.index=absent
out=$(install_out "$OWN")
assert_lacks "english client: install raises no Problem" "Problem:" "$out"
assert_has "english client: doctor passes the Patch index times" "PASS  Patch index times" "$out"
assert_has "english client: absent languages are named, not counted" "missing   ClientDataDE.index" "$out"
out=$(run_fn "$(new_home)" arch "" -- "CLIENT_DIR='$OWN'; play_patch_times" 2>&1)
assert_eq "english client: play says nothing when every time is right" "" "$out"

# 1 s off starts the game; 9 h off opens the patcher, and play sets it back, saying so first.
OFF=$WORK/OffBy
patch_client "$OFF" ClientData.index=1s ClientDataEN.index=9h
out=$(run_fn "$(new_home)" arch "" -- "fix_patch_times '$OFF' check" 2>&1 || true)
assert_lacks "patch times: 1 s off is within the client's tolerance" "ClientData.index: off by" "$out"
assert_has "patch times: 9 h off is reported" "ClientDataEN.index: off by 32400 s" "$out"
sha_before=$(sha1sum "$OFF"/Patch/*.index)
out=$(run_fn "$(new_home)" arch "" -- "CLIENT_DIR='$OFF'; play_patch_times" 2>&1)
assert_has "play: says which times it sets back" "Setting these file times in $OFF/Patch" "$out"
assert_has "play: names the file" "ClientDataEN.index: off by" "$out"
if run_fn "$(new_home)" arch "" -- "fix_patch_times '$OFF' check" >/dev/null 2>&1; then ok; else bad "play did not set the 9 h time back"; fi
assert_eq "play: only times change, never contents" "$sha_before" "$(sha1sum "$OFF"/Patch/*.index)"

# A size that differs is what the client also rejects, even with the right time; it is never touched.
SZ=$WORK/SizeOff
patch_client "$SZ" ClientData.index=size
out=$(run_fn "$(new_home)" arch "" -- "fix_patch_times '$SZ' check" 2>&1 || true)
assert_has "patch times: a wrong size with the right time is reported" "size      ClientData.index" "$out"

# A Patch.index that cannot be read is not reported as the client opening its patcher.
BAD=$WORK/BadIndex
patch_client "$BAD" bad
rc=0
out=$(run_fn "$(new_home)" arch "" -- "fix_patch_times '$BAD' check" 2>&1) || rc=$?
assert_eq "patch times: an unreadable Patch.index exits 3" "3" "$rc"
assert_has "patch times: an unreadable Patch.index says so" "cannot read" "$out"
out=$(install_out "$BAD")
assert_lacks "bad Patch.index: install raises no Problem" "Problem:" "$out"
assert_has "bad Patch.index: doctor warns" "WARN  Patch index times" "$out"
assert_lacks "bad Patch.index: never 'opens its patcher'" "opens its patcher" "$out"

# Names in Patch.index must be plain NAME.index: no "..", no backslash, no path.
NM=$WORK/Names
patch_client "$NM" 'a..b.index=ok' 'C:\x.index=ok' '../up.index=absent' ClientData.index=ok
out=$(run_fn "$(new_home)" arch "" -- "fix_patch_times '$NM' fix" 2>&1 || true)
assert_has "patch times: a name with .. is skipped" "skip      a..b.index: not a plain" "$out"
assert_has "patch times: a name with a backslash is skipped" 'skip      C:\x.index: not a plain' "$out"
assert_has "patch times: a name with a path is skipped" "skip      ../up.index: not a plain" "$out"

# ---- play reports a configured client that is missing; it never switches to another copy ----------
H=$(new_home)
mkdir -p "$H/.config/bezgelor"
printf 'SERVER="play.example"\nCLIENT_DIR="%s"\nPREFIX="%s"\n' "$WORK/unmounted-drive/WildStar" "$H/prefix" >"$H/.config/bezgelor/linux.conf"
out=$(run_fn "$H" arch "" -- "cd '$CLIENT' && UMU_RUN=umu-run cmd_play --dry-run" 2>&1 || true)
assert_has "play: a missing configured client is reported" "WildStar client not found in $WORK/unmounted-drive/WildStar" "$out"
assert_has "play: names the other client and how to use it" "install --client-dir '$CLIENT'" "$out"
assert_lacks "play: does not start with the other client" "starter command line" "$out"

# ---- Fedora atomic (rpm-ostree) ------------------------------------------------------------------
: >"$WORK/ostree-booted"
assert_eq "detect_family bazzite (rpm-ostree)" "immutable" \
  "$(run_fn "$(new_home)" bazzite "" -- "BEZGELOR_OSTREE_BOOTED='$WORK/ostree-booted' detect_family \"\$OS_RELEASE\"")"
assert_eq "detect_family bazzite without rpm-ostree" "fedora" \
  "$(run_fn "$(new_home)" bazzite "" -- "BEZGELOR_OSTREE_BOOTED='$WORK/none' detect_family \"\$OS_RELEASE\"")"
assert_has "rpm-ostree: the command is printed" "rpm-ostree install --idempotent --allow-inactive glibc.i686" \
  "$(run_fn "$(new_home)" bazzite "" -- "pkg_commands immutable 'glibc.i686'" 2>&1)"

# ---- the embedded starter program is the one in mkstart.py ----------------------------------------
if python3 -I "$HERE/../embed_mkstart.py" --check; then ok; else bad "bezgelor-linux.sh embeds a stale mkstart.py: run python3 -I tools/linux/embed_mkstart.py"; fi

# Without an option, the starter is byte for byte the one Linux has always had (--com-mta is for macOS).
python3 -I "$HERE/../mkstart.py" "$WORK/pin.exe" 'C:\dir\prog.exe' '/auth host /lang fr'
assert_eq "mkstart without an option writes the same program as before" \
  bd4c0ac09d94b91ac8fc6e17e6fe1fed9daefa6a7a1f66ddc3c3428fd918b454 \
  "$(python3 -I -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$WORK/pin.exe")"

# ---- the client folder is never removed or replaced (its own file, also runnable alone) ----------
if "$HERE/keep-client.sh"; then ok; else bad "keep-client.sh (the client folder must never be removed)"; fi

# ---- static checks ---------------------------------------------------------------------------------
for f in "$SCRIPT" "$HERE/../../macos/wildstar-wine.sh" "$HERE/keep-client.sh"; do
  if bash -n "$f"; then ok; else bad "bash -n $f"; fi
done
if command -v shellcheck >/dev/null 2>&1; then
  # warnings and errors; the info notes left are deliberate single quotes
  if shellcheck -S warning -x "$SCRIPT" "$0" "$HERE/../../macos/wildstar-wine.sh" "$HERE/keep-client.sh"; then ok; else bad "shellcheck"; fi
else
  echo "shellcheck is not installed: skipped (bash -n only)"
fi

printf '%s passed, %s failed\n' "$PASSED" "$FAILED"
[[ $FAILED -eq 0 ]]
