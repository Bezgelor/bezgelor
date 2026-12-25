# Running the WildStar client on a Mac

**Status: In testing.** macOS runs the Windows client via Wine, a compatibility layer, with DXVK translating its
Direct3D 11 graphics to Vulkan and MoltenVK carrying that to Metal. The Bezgelor installer script,
`tools/macos/bezgelor-macos.sh`, downloads these open-source parts, sets up a Wine prefix and makes an application
to start the game from. CrossOver, a commercial product built on Wine, and Apple's Game Porting Toolkit are
alternatives (see [Routes compared](#routes-compared)).

Tested so far:

| Mac | macOS | Display | What was run |
|---|---|---|---|
| Apple M2 Pro | 27.2 | 2560 x 1440 | Install with the script, start from the application, login, play in the world |

Reports from other Macs are wanted, especially Intel Macs, other Apple chips and older macOS versions: use the
[Tester checklist](#tester-checklist).

You need your own, installed WildStar client (the folder that contains `Client64/WildStar64.exe`). Bezgelor does not
distribute it, and nothing on this page downloads it.

## Setup

1. **Check your Mac.** Apple menu, About This Mac. Note:

   * **Chip:** Apple M1 or later (Apple silicon), or Intel.
   * **macOS version.** CrossOver 27 and the Game Porting Toolkit need macOS 14 (Sonoma) or later.
   * **Free disk space:** the client takes 14 GB or more, and the installer about 1.5 GB.

2. **Install Rosetta 2 and the command line tools.** On Apple silicon, Wine runs under Rosetta 2:

   ```bash
   softwareupdate --install-rosetta --agree-to-license     # Apple silicon only
   xcode-select --install                                  # python3 and git
   ```

3. **Copy the client** to a folder that iCloud does not sync (Desktop and Documents may sync), for example
   `~/WildStarClient`. Check it:

   ```bash
   ls ~/WildStarClient/Client64/WildStar64.exe
   ```

4. **Get the Bezgelor project:**

   ```bash
   git clone https://github.com/jrimmer/bezgelor.git ~/bezgelor
   ```

5. **Run the installer:**

   ```bash
   cd ~/bezgelor
   tools/macos/bezgelor-macos.sh install --client-dir ~/WildStarClient
   ```

   Without `--client-dir`, a window asks for the folder. Other options: `--server HOST` (default `bezgelor.com`) and
   `--lang en|de|fr` (default: the system language if the client has it, else English).

6. **Start the game:** open **WildStar (Bezgelor)** in the Applications folder of your home folder (Spotlight finds
   it; it can be kept in the Dock). A small window says that the game is starting, and the game window opens after
   about half a minute. If the client shows a user agreement, read it and accept it yourself, then log in with your
   Bezgelor account.

### Other commands

| Command | What it does |
|---|---|
| `tools/macos/bezgelor-macos.sh play` | Starts the game from a terminal |
| `tools/macos/bezgelor-macos.sh doctor` | Checks Rosetta, the tools, Wine, the graphics layer, the prefix, the client, the application and the server's ports |
| `tools/macos/bezgelor-macos.sh uninstall` | Removes the application and what the installer made, **including the game's settings and add-ons in the prefix**. The client folder is not touched |

The configuration is in `~/.config/bezgelor/macos.conf`, the installation in `~/.local/share/bezgelor/macos` and the
log of the last start in `~/.local/share/bezgelor/macos/logs/launch.log`. The game's settings and add-ons are in the
prefix, under `prefix/drive_c/users/crossover/AppData/Roaming/NCSOFT/WildStar/`.

The installer keeps its own copy of the scripts, so the application keeps working if the clone moves. After
updating the clone, run `install` again.

### What the installer downloads

Each download is checked against a SHA-256 written in the script.

| Part | From | Licence |
|---|---|---|
| Wine, based on CrossOver 24 (`WS12WineCX24.0.7_5`) | <https://github.com/Sikarugir-App/Engines> | LGPL |
| Libraries and DXVK (`Template-1.0.31`) | <https://github.com/Sikarugir-App/Wrapper> | Each library has its own licence; DXVK is zlib |
| MoltenVK 1.2.10 with CrossOver's changes | <https://github.com/Sikarugir-App/MoltenVK> | Apache 2.0 |

The template archive also contains Apple's D3DMetal, which is closed source. The installer does not unpack it.

## Graphics layer and performance

Measured on the login screen of the test Mac (M2 Pro, macOS 27.2, 2560 x 1440):

| Direct3D 11 layer | Frames per second | Game window after |
|---|---|---|
| DXVK 1.10.3 over MoltenVK 1.2.10 with CrossOver's changes (default) | 80 to 89 | about 25 s |
| Apple's D3DMetal (not part of the installer) | 78 to 82 | about 10 s |
| DXVK over KosmicKrisp | 42 to 46 | about 27 s |
| DXVK over MoltenVK 1.4.1 or 1.2.11 (Khronos builds) | about 16 | about 25 s |

Where both were tried (the default layer, D3DMetal and MoltenVK 1.4.1), the game's default graphics settings and a
tuned set gave the same figures. The frame rate in the world has not been measured. The first start after installing
can take longer.

**Stutters.** DXVK builds a shader the first time something needs it. The script turns on background compilation
(`DXVK_ASYNC=1`), so that the game does not wait for it; an object can then appear a moment late.

## Two fixes the installer applies

Both are for things that work on Windows and failed under Wine on the test Mac.

**Add-on images.** Without a fix, the PNG files of add-ons do not load (ForgeUI's health bars were black boxes), and
the log has `GfxCreateTexture2D failed` and `apartment not initialised`. The game loads those images on a thread
that never starts COM. Under Wine that call fails unless something keeps COM's shared (multithreaded) apartment
alive. Five seconds after the start, the starter program makes one call inside the game, `CoIncrementMTAUsage`,
which does that (`mkstart.py --com-mta`, passed by `wildstar-wine.sh`). The call relies on Wine loading
`combase.dll` at the same address in the starter and in the game, as it does with the installer's Wine. If the game
crashes a few seconds after starting with another Wine, remove `--com-mta` from `tools/macos/wildstar-wine.sh` (and
run `install` again if you use the application).

**Freezes on errors.** For some errors that it survives, such as a server message it does not know, the client writes
a report with a call stack and a memory dump. Under Wine each one froze the game for 15 to 20 seconds. The `play` command, and so the
application, turns off the client's crash-dump library (`WINEDLLOVERRIDES=dbghelp=d`): reports are then written in
under a second, **without a call stack and without a `.dmp` file**. To get both back, for example when a developer
asks for them after a crash, add `CRASH_DUMPS=1` to `~/.config/bezgelor/macos.conf`. Running `wildstar-wine.sh` by hand does not turn the
library off; put `WINEDLLOVERRIDES=dbghelp=d` in front of the command for that.

## Manual setup with your own Wine

This route uses Gcenx's Wine builds and the launch script `tools/macos/wildstar-wine.sh` directly. Do steps 1 to 4
of the setup, install Homebrew as shown on <https://brew.sh>, then continue here. The client has been reported to
run under Wine Stable with this script on Apple silicon; the other details are marked **(unverified)** where they
are.

1. **Install Wine** from Gcenx's builds, which include MoltenVK and the Vulkan loader:

   ```bash
   brew install --cask --no-quarantine gcenx/wine/wine-stable
   find /Applications -name 'wine' -type f -path '*bin*' 2>/dev/null | head
   ```

   The second command prints the path of the Wine program. The build installs a `Wine Stable.app` in
   `/Applications` **(unverified)**. If the stable build fails, the `wine@devel` cask has the newer WoW64 mode.

2. **Create a Wine prefix**, with the path printed in step 1 in place of the example:

   ```bash
   export WILDSTAR_WINE="/path/to/wine"
   export WILDSTAR_PREFIX="$HOME/wildstar-wine"
   WINEPREFIX="$WILDSTAR_PREFIX" WINEARCH=win64 "$WILDSTAR_WINE" wineboot -i
   ```

   If this fails with an unknown `WINEARCH` on a WoW64 build, run it again without `WINEARCH=win64`.

3. **Add DXVK.** Download a release of DXVK-macOS from <https://github.com/Gcenx/DXVK-macOS> (Releases), unpack
   it into a new, empty folder, and copy only the **64-bit** DLLs (the `x64` folder: `d3d11.dll` and
   `d3d10core.dll`) into `$WILDSTAR_PREFIX/drive_c/windows/system32`. Then set Wine to use them:

   ```bash
   WINEPREFIX="$WILDSTAR_PREFIX" "$WILDSTAR_WINE" reg add 'HKCU\Software\Wine\DllOverrides' /v d3d11 /d native /f
   WINEPREFIX="$WILDSTAR_PREFIX" "$WILDSTAR_WINE" reg add 'HKCU\Software\Wine\DllOverrides' /v d3d10core /d native /f
   ```

4. **Start the game:**

   ```bash
   cd ~/bezgelor
   WILDSTAR_WINE="/path/to/wine" WILDSTAR_PREFIX="$HOME/wildstar-wine" WILDSTAR_CLIENT_DIR="$HOME/WildStarClient" \
     DXVK_HUD=fps,devinfo tools/macos/wildstar-wine.sh bezgelor.com
   ```

   For another server, put its address in place of `bezgelor.com`. The overlay shows the frame rate and a
   "Vulkan: MoltenVK" device line, which confirms that DXVK is in use. The script passes the language
   (`WILDSTAR_LANG`, default `en`). If the client shows a user agreement, read it and accept it yourself, then log
   in with your Bezgelor account.

The MoltenVK in these Wine builds has not been measured. With the Khronos builds of MoltenVK in the table above,
DXVK drew about five times fewer frames than with CrossOver's: if the frame rate is that low here, this is the likely
reason **(unverified)**.

## Routes compared

The client is a Windows program, so on a Mac it runs inside Wine, with Direct3D 11 translated to Metal (directly,
or through Vulkan on Metal). The routes differ in what does the translation:

| Route | Cost | Open source | Direct3D 11 layer |
|---|---|---|---|
| **1. Open source** (the installer, or the manual setup) | Free | Yes: Wine (LGPL), the Sikarugir or Gcenx builds of it (Wine's licence), DXVK (zlib), MoltenVK (Apache 2.0), DXMT (LGPL). The builds bundle third-party libraries under their own licences | DXVK over MoltenVK; or DXMT (Direct3D 11 straight to Metal, Apple silicon only) |
| **2. CrossOver** | Paid, 14-day free trial; see the CodeWeavers store for the price | Partly: built on open-source Wine, with CodeWeavers' own additions and an Apple-derived D3DMetal; the product is commercial. The project accepts reports on this route and investigates them | D3DMetal 3.0 or DXMT, per bottle |
| **3. Game Porting Toolkit** | Free | **No.** Its Wine is open source, but D3DMetal is Apple's closed-source library under Apple's licence (its `License.pdf`), intended for evaluating games, not for redistribution | D3DMetal |

A Whisky-style app is not recommended: the original Whisky was archived in May 2025 and its runtime download no
longer works (a community fork, `frankea/whisky`, exists but is unproven). A virtual machine (Parallels, UTM)
running Windows is a last resort and is not covered here.

### DXMT

DXMT (<https://github.com/3Shain/dxmt>, LGPL) is an open-source alternative to DXVK on Apple silicon. It
translates Direct3D 11 straight to Metal and is expected to be faster than DXVK over MoltenVK **(unverified)**. It
is a young project and needs a Wine build it supports; see its wiki and status page first. Try it only after DXVK
has worked or failed, and report which.

### CrossOver

1. Download CrossOver from <https://www.codeweavers.com/crossover> (Mac version), start the trial and move it to
   Applications. If macOS asks, allow it under System Settings, Privacy & Security. Note the version.
2. Create a **64-bit** bottle named `WildStar` (CrossOver, Bottle, New Bottle, Windows 10 64-bit; CrossOver 27 has
   no 32-bit bottles). Keep the default graphics setting (D3DMetal); try DXMT second.
3. Start the game:

   ```bash
   cd ~/bezgelor
   export WILDSTAR_WINE="/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/bin/wine"
   export WILDSTAR_WINE_ARGS="--bottle WildStar"
   export WILDSTAR_PREFIX="$HOME/Library/Application Support/CrossOver/Bottles/WildStar"
   export WILDSTAR_CLIENT_DIR="$HOME/WildStarClient"
   tools/macos/wildstar-wine.sh bezgelor.com
   ```

   If the `wine` path differs in your version, find it with `find /Applications/CrossOver.app -name wine -type f`.
   The path and the `--bottle` option are **(unverified)**.
4. Without the script: create the starter program, link the client into the bottle, and run the starter from
   CrossOver:

   ```bash
   python3 -I tools/linux/mkstart.py ~/wildstar-start.exe \
     'C:\Program Files (x86)\NCSOFT\WildStar\Client64\WildStar64.exe' \
     '/auth bezgelor.com /authNc bezgelor.com /lang en /patcher bezgelor.com /SettingsKey WildStar /realmDataCenterId 9'
   mkdir -p "<bottle>/drive_c/Program Files (x86)/NCSOFT"
   ln -s ~/WildStarClient "<bottle>/drive_c/Program Files (x86)/NCSOFT/WildStar"
   ```

   In CrossOver, choose the bottle, Run Command, and browse to `wildstar-start.exe`. If the dialog has a working
   folder field, set it to the client's `Client64` folder.

### Game Porting Toolkit

D3DMetal is Apple's closed-source library; using it means accepting Apple's licence. Gcenx publishes a Wine build
that includes it (latest seen: 3.0-3; Apple silicon, macOS 14 or later):

1. With Homebrew installed, after steps 1 to 4 of the setup:

   ```bash
   brew install --cask --no-quarantine gcenx/wine/game-porting-toolkit
   find /Applications "$HOME/Applications" /usr/local /opt/homebrew -name 'wine64' 2>/dev/null | head
   ```

   The cask is expected to install a `Game Porting Toolkit.app` and a `gameportingtoolkit` script
   **(unverified)**.
2. With the `wine64` path from step 1:

   ```bash
   cd ~/bezgelor
   export WILDSTAR_WINE="/path/to/wine64"
   export WILDSTAR_PREFIX="$HOME/wildstar-gptk"
   WINEPREFIX="$WILDSTAR_PREFIX" "$WILDSTAR_WINE" winecfg      # choose Windows 10, then close it
   export WILDSTAR_CLIENT_DIR="$HOME/WildStarClient"
   MTL_HUD_ENABLED=1 WINEESYNC=1 tools/macos/wildstar-wine.sh bezgelor.com
   ```

   `MTL_HUD_ENABLED=1` shows Metal's overlay. Messages about a missing `d3d11.dll` or `D3DMetal.framework` mean the
   toolkit's libraries are not where this Wine looks for them (Whisky's manual fix copied them next to the Wine
   program). Include the messages in your report.

## Controls on a Mac

The game uses keyboard and mouse, as on a PC. Mac-specific settings:

* **Function keys** act as media keys by default. Hold `fn`, or turn on System Settings, Keyboard, "Use F1, F2,
  etc. keys as standard function keys".
* **Mission Control and Spaces** use Control+Arrow keys and F3, and Spotlight uses Command+Space. Turn those
  shortcuts off (System Settings, Keyboard, Keyboard Shortcuts) or rebind them in the game.
* **Command and Control.** Wine maps Command to Control for some shortcuts and not for others. Use the game's
  Control key bindings and report differences. CrossOver has a bottle setting for this mapping.
* **Right mouse button.** WildStar turns the camera with right-click-drag. A mouse works best; on a trackpad, set
  up secondary click (System Settings, Trackpad).
* **Mouse acceleration.** macOS applies its own acceleration curve, which makes turning less precise. Lower the
  tracking speed in System Settings, Mouse, for the session.
* **Full screen or windowed.** Start windowed. On a display with a notch, full screen may place the picture under
  the notch or the menu bar; a window smaller than the screen height avoids this. Change the size in the game's
  graphics options once you are in.
* The application brings the game window to the front. From a terminal, the first Wine window may open behind
  other windows: select its Dock icon.

## Troubleshooting

* **The application shows "WildStar did not start".** The dialog gives the reason and the path of the log. Run
  `tools/macos/bezgelor-macos.sh doctor`, and include its output and the last lines of the log in a report.
* **The retail launcher appears, or a large copy starts.** The `/auth` start or the install-folder link is wrong.
  If `Program Files (x86)/NCSOFT/WildStar` in the prefix is a real folder that is not your client folder (a copy),
  rename it (for example add `.old`) and run the script again. If it is your client folder, leave it: the script
  uses it as it is.
* **The window closes after the user agreement.** See the 32-bit case in the [Linux client guide](linux-client.md).
  Check `<client>/NcPlatform.log` and `<client>/Errors/`, and include the last lines in your report.
* **Black window or crash at start.** Try another graphics layer (DXVK, DXMT, D3DMetal), and report the result of
  each.
* **"Apple could not verify" or "the app is damaged".** Allow it under System Settings, Privacy & Security. The
  casks use `--no-quarantine` to avoid this.
* **Antivirus flags Gcenx's Wine builds.** These are known false positives (the builds are cross-compiled with
  MinGW).
* **No `python3`.** Run `xcode-select --install`.

## How it works

Two requirements of the client apply on every platform; the launch script, which the installer also uses, handles
both:

1. **The command line must start with `/auth`.** `WildStar64.exe` reads the first word of its command line as
   `/auth`. Every Wine launch method (`wine start`, `wine program.exe args`, CrossOver's Run Command) puts the
   program name first, so the client falls back to the retail launcher and never reaches the server. The fix is a
   small starter program, `wildstar-start.exe`, written by `tools/linux/mkstart.py` (plain Python 3, no compiler),
   that starts the client with exactly
   `/auth <server> /authNc <server> /lang <en|de|fr> /patcher <server> /SettingsKey WildStar /realmDataCenterId 9`.
2. **The client must be in `C:\Program Files (x86)\NCSOFT\WildStar`.** Started from anywhere else, it hands over to
   the 32-bit retail launcher, which copies 14 GB and contacts the original service. The script makes that folder
   in the Wine prefix a symlink to your client folder.

The script writes `wildstar-start.exe` (in `~/.local/share/bezgelor`, or in the installer's own folder) and starts
it from the client's `Client64` folder. On macOS the starter also makes the COM call described under
[Two fixes the installer applies](#two-fixes-the-installer-applies).

### 32-bit code

* **The starter and `WildStar64.exe` are 64-bit** Windows programs, and the starter skips the 32-bit retail
  launcher. The game itself is therefore expected to need no 32-bit code and no 32-bit DXVK DLLs
  **(unverified)**, which is why only the 64-bit DLLs are installed.
* macOS has not run 32-bit code since Catalina (2019). Wine runs 32-bit Windows programs through WoW64 (32-bit code
  inside a 64-bit process), so no 32-bit macOS libraries are needed.
* On Linux, the first-run language and user agreement dialog runs in the 32-bit `Wildstar.exe`, and on a system
  without the 32-bit libraries the client closes right after the agreement is accepted. On the test Mac, the client
  started by the installer's application went to the login screen without showing that dialog. If it appears on
  yours, item 8 of the [Tester checklist](#tester-checklist) applies.

### Apple silicon and Intel

* **Apple silicon:** the Wine builds are Intel (x86-64) programs and run under Rosetta 2; there is no arm64 route
  for an x86-64 Windows game. Rosetta remains in macOS 26 and 27. After that, Apple plans to keep a reduced Rosetta
  for older games and Linux virtual machines, so this route may stop working in a later macOS.
* **Intel Macs:** Wine runs natively, without Rosetta. macOS 26 (Tahoe) is the last macOS for Intel Macs. DXMT and
  D3DMetal need Apple silicon, so on an Intel Mac the open-source route is DXVK over MoltenVK only, and it is the
  least certain **(unverified)**. CrossOver 26 runs on Intel; CrossOver 27 does not.

### Unverified details

The installer was run on one Apple silicon Mac. Not run: Intel Macs, other Apple chips, older macOS versions, the
manual setup on this page, CrossOver, Apple's Game Porting Toolkit cask, and DXMT. The frame rate in the world was
not measured. Intel Macs are the least certain: DXMT and D3DMetal do not run on them, and the installer has not been
tried there.

## Tester checklist

This appendix is the form for test reports. Test the installer (route 1) first, then CrossOver (2); the Game
Porting Toolkit (3) is optional. Use the same checklist for each route and note the route next to every answer, so
that the results can be compared.

Once:

1. [ ] **Your Mac:** model, chip, macOS version, memory, free disk space, Rosetta installed (setup steps 1 and 2).
2. [ ] **Client in place:** `ls ~/WildStarClient/Client64/WildStar64.exe` works. Free disk space afterwards.

For each route (1, 2, 3), with its Wine and graphics layer versions:

3. [ ] Installation completed; any error text? (For route 1, the output of `doctor`; else the Wine build and
   version.)
4. [ ] Route 1: the application starts the game. Routes 2 and 3: `tools/macos/wildstar-wine.sh bezgelor.com` runs
   and writes `wildstar-start.exe`.
5. [ ] **Start:** a WildStar window opens (not the retail launcher, and no 14 GB copy).
6. [ ] **Arguments:** the game started with `/auth <server> ...` (`<client>/NcPlatform.log` shows the Bezgelor
   server, not an address of the original service).
7. [ ] If a language or user agreement dialog appears: you read and accepted it yourself.
8. [ ] After the agreement: does the game continue or close? If it closes, the last lines of `NcPlatform.log` and
   the newest file in `Errors/`. (This answers the 32-bit and WoW64 question.)
9. [ ] **Login:** the login screen appears and login works.
10. [ ] **Character list:** it appears, and the models render correctly.
11. [ ] **In the world:** move, look around, take a screenshot.
12. [ ] **Frame rate** in a city and in the open world (routes 1 and 3: `MTL_HUD_ENABLED=1` in front of the
    start command shows Metal's overlay; CrossOver: its own overlay or the Metal overlay), for each graphics layer tried.
13. [ ] **Heat and battery:** fan noise, temperature, battery percentage used per 10 minutes (plugged in or not).
14. [ ] **Input:** keyboard, right-click-drag turning, mouse speed, function keys, Mission Control conflicts,
    Command and Control, windowed and full screen (notch).
15. [ ] Sound; any stutter, rendering errors or crashes over 15 minutes.
16. [ ] If a route failed: where it stopped. Then try the next route.

Include in your report: the answers by route, the first 30 lines of any failing log, the versions and screenshots.
Do not send client files.
