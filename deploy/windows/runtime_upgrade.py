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
    "windows-x86_64": "8268e2d2fc970531dc86c10a03d6014975df37dd83879cad7ff8a3e3e9a7fd09",
    "linux-x86_64": "9ca028f412e83fc7175b7885d4dedf7effb7b5373700f3a440a9193a9ec2a7af",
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
    %{rows: [[MIGRATED]]} = Repo.query!("SELECT count(*) FROM schema_migrations WHERE version IN
      (20261228034700, 20261228100000, 20261228190000, 20261228213000,
       20261229071100, 20261229100000, 20261229100100)")
"""
LISTS = """
    Repo.query!("SELECT account_id FROM multi_claim_give_backs LIMIT 0")
    Repo.query!("SELECT writer_id FROM write_receipts LIMIT 0")
    true = BezgelorWorld.Zone.CreatureTurn.blend?()
    [%{spawns: [{31475, 2}, {31473, 1}]} | _] = BezgelorData.Paths.holdout(1743).waves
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
    checks = CHECK.replace("MIGRATED", "7" if current else "0") + (LISTS if current else "")
    try:
        entry.write_bytes(original.replace(marker, checks.encode() + marker))
        run_worker(runtime, [python(runtime), "-IB", "package/local.py", "start"], "start")
    finally:
        entry.write_bytes(original)
    print("PASS", label, "TestHero entered world, 7 items in slot 3,",
          "7 migrations, both tables, sweep, holdout 1743, mission 3156" if current else "original schema")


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
    old = install(previous, source, "1.2.12")
    fresh(old)
    boot(old, False, "1.2.12")
    print(TARGET, "candidate SHA-256", hashlib.sha256(candidate.read_bytes()).hexdigest())
    # A second world with an incompatible database fails AFTER the first migration.
    incompatible = previous / "disposable/db"
    incompatible.mkdir(parents=True)
    (incompatible / "PG_VERSION").write_text("15")
    prepare(install(root / "failed", candidate, "1.2.13"), previous, False)
    boot(old, False, "1.2.12 after rejected upgrade")
    shutil.rmtree(previous / "disposable")
    stale = previous / "personal/data/.cache/obsolete.etf"
    stale.parent.mkdir(exist_ok=True)
    stale.write_bytes(b"old data")
    os.utime(stale, (2000000000, 2000000000))
    upgraded = install(root / "upgraded", candidate, "1.2.13")
    prepare(upgraded, previous, True)
    assert stale.read_bytes() == b"old data"
    assert not (root / "upgraded/personal/data/.cache/obsolete.etf").exists()
    boot(upgraded, True, "upgraded 1.2.13")
    clean = install(root / "fresh", candidate, "1.2.13")
    fresh(clean)
    boot(clean, True, "fresh 1.2.13")


if __name__ == "__main__":
    if os.environ.get("GITHUB_ACTIONS") != "true" or not __debug__:
        sys.exit("Use a disposable CI runner with assertions enabled")
    with tempfile.TemporaryDirectory() as tmp:
        main(Path(tmp), Path("candidate").resolve() / BINARY)
