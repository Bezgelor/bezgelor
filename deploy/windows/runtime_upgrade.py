"""CI only. Test the shipping helpers against an immutable previous download.

The runner has no game archives. Substitute the extraction and browser input
in a separate process, and instrument only unpacked, disposable test copies.
The candidate performs --prepare-update completely unmodified.
"""
import asyncio
import hashlib
import json
import os
from pathlib import Path
import secrets
import shutil
import struct
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools/botkit"))
from bezgelor_botkit import Bot

WINDOWS = os.name == "nt"
TARGET = ("windows" if WINDOWS else "linux") + "-x86_64"
BINARY = "bezgelor-local" + (".exe" if WINDOWS else "")
BASE = {
    "windows-x86_64": "8e87f4ad1c15a2864c9790e9d986fc7b00f8250c778f501b4332344912ea6919",
    "linux-x86_64": "d69e0246971729fcc8174c89d2ecb1f72c9e13ffc1b1024d0e634a2c70136012",
}[TARGET]
PASSWORD = secrets.token_hex(8)
EMAIL = "smoke@example.org"

SETUP = """
import os, sys
from pathlib import Path
sys.path.insert(0, str(Path.cwd() / 'package'))
import local
local.client.check = lambda folder: None
def extract(folder, world):
    (world / 'data').mkdir()
    (world / 'terrain').mkdir()
local.client.extract = extract
local.account.credentials = lambda browser: ('smoke@example.org', os.environ['PROOF_PASSWORD'])
local.main(sys.argv[1])
"""

HERO = """
        {:ok, hero} = BezgelorDb.Characters.create_character(account.id, %{
          realm_id: 1, name: "TestHero", sex: 0, race: 1, class: 1,
          faction_id: 166, world_id: 51, world_zone_id: 122,
          location_x: 4198.0, location_y: -1042.0, location_z: -3983.0
        })
        Repo.insert!(%BezgelorDb.Schema.InventoryItem{character_id: hero.id,
          item_id: 12345, slot: 3, quantity: 7, max_stack: 20})
        :created
"""

CHECK = """
    player = Accounts.get_by_email("smoke@example.org")
    [%{name: "TestHero", id: id}] = BezgelorDb.Characters.list_characters(player.id)
    %{item_id: 12345, quantity: 7, slot: 3} = BezgelorDb.Inventory.get_item_at(id, :bag, 0, 3)
    %{rows: [[MIGRATED]]} = Repo.query!("SELECT count(*) FROM schema_migrations WHERE version=20261225120000")
"""
LISTS = """
    true = Enum.any?(BezgelorData.DecorSources.vendors(), &(&1.creature_id == 26949))
    [53027] = BezgelorData.Paths.scan_targets(3156)
"""


def install(root, candidate, version):
    runtime = root / "runtime"
    runtime.mkdir(parents=True)
    exe = runtime / BINARY
    shutil.copyfile(candidate, exe)
    exe.chmod(0o700)
    status = dict(protocol=1, request=1, world="personal", action=dict(op="status"))
    result = subprocess.run([exe, "--control-stdio"], input=json.dumps(status)+"\n",
                            text=True, stdout=subprocess.PIPE, check=True, timeout=15)
    assert json.loads(result.stdout)["version"] == version
    return exe


def python(runtime):
    return runtime / "package/python/python.exe" if WINDOWS else "/usr/bin/python3"


def fresh(exe):
    runtime = exe.parent
    package = runtime / "package"
    package.mkdir()
    with exe.open("rb") as src:
        src.seek(-8, 2)
        size, = struct.unpack("<Q", src.read(8))
        src.seek(-8-size, 2)
        archive = runtime / "archive"
        archive.write_bytes(src.read(size))
    subprocess.run(["tar", "-xf", archive], cwd=package, check=True)
    archive.unlink()
    entry = package / "local.exs"
    original = entry.read_bytes()
    try:
        assert original.count(b"        :created") == 1
        entry.write_bytes(original.replace(b"        :created", HERO.encode()))
        for op in ("setup", "create_account"):
            run_worker(runtime, [python(runtime), "-IB", "-c", SETUP, op], op)
    finally:
        entry.write_bytes(original)


async def login():
    async with Bot("127.0.0.1", world_host="127.0.0.1") as bot:
        info = await bot.login(EMAIL, PASSWORD)
        assert (info.host, info.port) == ("127.0.0.1", 24000)
        heroes = (await bot.characters()).characters
        assert [hero.name for hero in heroes] == ["TestHero"]
        await bot.enter_world(heroes[0], timeout=60)
        assert bot.in_world


def run_worker(runtime, command, op):
    log = runtime / (op + ".log")
    with log.open("wb") as output:
        proc = subprocess.Popen(command, cwd=runtime, stdin=subprocess.PIPE,
                                stdout=output, stderr=output, env=dict(os.environ, PROOF_PASSWORD=PASSWORD))
        try:
            proc.stdin.write((json.dumps(str(runtime))+"\n").encode())
            proc.stdin.flush()
            if op == "start":
                deadline = time.monotonic() + 200
                while not (runtime / "ready").exists():
                    if proc.poll() is not None or time.monotonic() > deadline:
                        raise RuntimeError("server failed before readiness")
                    time.sleep(0.5)
                asyncio.run(asyncio.wait_for(login(), 110))
        except BaseException:
            diagnostics(log)
            raise
        finally:
            proc.stdin.close()
            if proc.wait(timeout=180):
                diagnostics(log)
                raise RuntimeError(op + " failed")


def diagnostics(log):
    for line in log.read_text(errors="replace").splitlines()[-150:]:
        if line.startswith(("** ", "    (", "    local.exs:", "RuntimeError:", "  File ", "initdb:", "pg_ctl:", "subprocess.")):
            print(line.split("password")[0][:180].replace(PASSWORD, "***"))


def boot(exe, current, label):
    runtime = exe.parent
    entry = runtime / "package/local.exs"
    original = entry.read_bytes()
    marker = b'    File.write!("beam.ready"'
    assert original.count(marker) == 1
    checks = CHECK.replace("MIGRATED", "1" if current else "0") + (LISTS if current else "")
    try:
        entry.write_bytes(original.replace(marker, checks.encode() + marker))
        run_worker(runtime, [python(runtime), "-IB", "package/local.py", "start"], "start")
    finally:
        entry.write_bytes(original)
    print("PASS", label, "TestHero entered world, 7 items in slot 3,",
          "migration 20261225120000, vendor 26949, mission 3156" if current else "original schema")


def prepare(exe, previous, success):
    result = subprocess.run([exe, "--prepare-update"], input=json.dumps(str(previous / "personal")).encode(),
                            stdout=subprocess.PIPE, timeout=360)
    if success:
        if result.returncode:
            print((exe.parent / "failure.txt").read_text())
        assert result.returncode == 0 and result.stdout == b"prepared-v1\n"
    else:
        assert result.returncode and not result.stdout
        assert "copy_stopped_world" in (exe.parent / "failure.txt").read_text()
        assert (exe.parent.parent / "personal/db/PG_VERSION").is_file()


def main(root, candidate):
    previous = root / "previous"
    source = root / BINARY
    curl = "curl.exe" if WINDOWS else "curl"
    subprocess.run([curl, "--proto", "=https", "-fsS", "--retry", "3", "-o", source,
                    f"https://dred.bezgelor.com/runtimes/bezgelor/{TARGET}/{BASE}"], check=True)
    assert hashlib.sha256(source.read_bytes()).hexdigest() == BASE
    old = install(previous, source, "0.2.0")
    fresh(old)
    boot(old, False, "0.2.0")
    if os.environ.get("BASELINE_ONLY"):
        return
    print(TARGET, "candidate SHA-256", hashlib.sha256(candidate.read_bytes()).hexdigest())
    # A second world with an incompatible database fails AFTER the first migration.
    incompatible = previous / "disposable/db"
    incompatible.mkdir(parents=True)
    (incompatible / "PG_VERSION").write_text("15")
    prepare(install(root / "failed", candidate, "1.2.11"), previous, False)
    boot(old, False, "0.2.0 after rejected upgrade")
    shutil.rmtree(previous / "disposable")
    stale = previous / "personal/data/.cache/obsolete.etf"
    stale.parent.mkdir(exist_ok=True)
    stale.write_bytes(b"old data")
    os.utime(stale, (2000000000, 2000000000))
    upgraded = install(root / "upgraded", candidate, "1.2.11")
    prepare(upgraded, previous, True)
    assert stale.read_bytes() == b"old data"
    assert not (root / "upgraded/personal/data/.cache/obsolete.etf").exists()
    boot(upgraded, True, "upgraded 1.2.11")
    clean = install(root / "fresh", candidate, "1.2.11")
    fresh(clean)
    boot(clean, True, "fresh 1.2.11")


if __name__ == "__main__":
    if os.environ.get("GITHUB_ACTIONS") != "true" or not __debug__:
        sys.exit("Use a disposable CI runner with assertions enabled")
    with tempfile.TemporaryDirectory() as tmp:
        main(Path(tmp), Path("candidate").resolve() / BINARY)
