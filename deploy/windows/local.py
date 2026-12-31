"""Native worker for one fixed supervisor operation. The control pipe stays in Rust."""
import base64
from contextlib import contextmanager
import http.client
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import subprocess
import sys
import threading
import time

RUNTIME = Path.cwd()
WINDOWS = os.name == "nt"
SYSTEM = Path(os.environ["SystemRoot"]) / "System32" if WINDOWS else Path("/usr/bin")
HOST = "127.0.0.1"
sys.path.insert(0, str(RUNTIME / "package"))
import account
import client


def step(name):
    (RUNTIME / "step").write_text(name, encoding="ascii")


def check_ports():
    step("ports")
    for port in (55436, 4000, 4002, 6600, 23115, 24000):
        with socket.socket() as s:
            if WINDOWS:
                s.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            else:
                s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            s.bind((HOST, port))


@contextmanager
def drive():
    if not WINDOWS:
        try:
            os.chdir(RUNTIME / "package")
            yield RUNTIME.parent
        finally:
            os.chdir(RUNTIME)
        return
    # initdb needs an ASCII path even for profiles with a non-ASCII name.
    subst = SYSTEM / "subst.exe"
    for letter in "ZYXWVUTSRQPONMLKJIHGFED":
        alias = letter + ":"
        if subprocess.run([subst, alias, str(RUNTIME.parent)]).returncode == 0:
            break
    else:
        raise OSError("No free drive")
    try:
        root = Path(alias + "\\")
        os.chdir(root / "runtime/package")
        yield root
    finally:
        os.chdir(RUNTIME)
        subprocess.run([subst, alias, "/D"], check=True)


def environment(world):
    # Do not inherit a developer's database, public host, cookie or mail settings.
    env = {k: os.environ[k] for k in ("SystemRoot", "TEMP", "TMP", "USERPROFILE",
                                     "APPDATA", "LOCALAPPDATA", "COMSPEC", "USERNAME",
                                     "COMPUTERNAME", "PATHEXT") if k in os.environ}
    if WINDOWS:
        env["PATH"] = str(SYSTEM) + ";" + env["SystemRoot"]
    else:
        env = dict(PATH="/usr/bin:/bin", LANG="C.UTF-8", HOME=str(world))
    env.update(PGUSER="dred", PGPORT="55436",
               PGHOST=HOST, PGDATABASE="postgres", PHX_SERVER="true", LOG_LEVEL="error",
               RELEASE_DISTRIBUTION="none", CREATURE_TURN="sweep", RESEND_API_KEY="offline",
               BEZGELOR_DATA_DIR=str(world / "data"), BEZGELOR_TERRAIN_DIR=str(world / "terrain"))
    for key in ("WORLD_PUBLIC_ADDRESS", "AUTH_HOST", "REALM_HOST", "WORLD_HOST",
                "PHX_HOST", "PHX_IP", "API_IP"):
        env[key] = HOST
    keys = json.loads((world / "keys.json").read_text())
    env.update(PGPASSWORD=keys["postgres"], SECRET_KEY_BASE=keys["secret"], CLOAK_KEY=keys["cloak"],
               DATABASE_URL=f"postgres://dred:{keys['postgres']}@127.0.0.1:55436/postgres")
    return env


def postgres(tool, env, *args):
    pg = Path.cwd() / "pgsql"
    if not WINDOWS:
        env = dict(env, LD_LIBRARY_PATH=str(pg / "lib"))
    subprocess.run([pg / "bin" / (tool + ".exe" if WINDOWS else tool), *args], env=env,
                   stdin=subprocess.DEVNULL, check=True)


@contextmanager
def database(world, env, new):
    step("database")
    db = world / "db"
    if new:
        pw = world / "init.txt"
        try:
            pw.write_text(env["PGPASSWORD"], encoding="ascii")
            postgres("initdb", env, "-D", db, "-U", "dred", "--auth=scram-sha-256",
                     "--pwfile=" + str(pw), "--locale=C", "-E", "UTF8")
        finally:
            pw.unlink(missing_ok=True)
    options = "-h 127.0.0.1 -p 55436"
    if not WINDOWS:
        options += " -c unix_socket_directories=''"
    postgres("pg_ctl", env, "-D", db, "-l", world / "pg.log", "-o", options, "-w", "start")
    try:
        yield
    finally:
        postgres("pg_ctl", env, "-D", db, "-m", "fast", "-w", "stop")


def healthy():
    for port in (4000, 6600, 23115, 24000):
        with socket.create_connection((HOST, port), timeout=2):
            pass
    conn = http.client.HTTPConnection(HOST, 4002, timeout=5)
    try:
        conn.request("GET", "/health")
        response = conn.getresponse()
        body = json.load(response)
        return response.status == 200 and body["status"] != "starting" and body["database"]["status"] == "up"
    finally:
        conn.close()


def release(op, env, probe=False):
    env["LOCAL_OPERATION"] = op
    if WINDOWS:
        ssl = str(Path.cwd() / "openssl")
        env.update(OPENSSL_MODULES=ssl, PATH=ssl + ";" + env["PATH"])
        command = r'cmd.exe /d /c server\bin\bezgelor.bat eval "Code.eval_file(hd(System.argv()))" local.exs'
        executable = str(SYSTEM / "cmd.exe")
    else:
        command = ["server/bin/bezgelor", "eval", 'Code.eval_file(hd(System.argv()))', "local.exs"]
        executable = None
    ready, shutdown = Path("beam.ready"), Path("shutdown")
    ready.unlink(missing_ok=True)
    shutdown.unlink(missing_ok=True)
    proc = subprocess.Popen(command, executable=executable, env=env, stdin=subprocess.DEVNULL)
    if op != "start":
        if proc.wait():
            raise RuntimeError(op)
        return
    step("server")
    ended = threading.Event()

    def wait_for_stop():
        # Avoid holding the buffered reader lock if the release exits unexpectedly.
        os.read(sys.stdin.fileno(), 1)
        ended.set()

    if not probe:
        threading.Thread(target=wait_for_stop, daemon=True).start()
    try:
        deadline = time.monotonic() + 180
        while not ended.wait(0.5):
            if proc.poll() is not None or time.monotonic() > deadline:
                raise RuntimeError("Startup failed")
            if ready.exists() and healthy():
                if probe:
                    return
                (RUNTIME / "ready").touch()
                break
        while not ended.wait(1):
            if proc.poll() is not None:
                raise RuntimeError("Server exited")
    finally:
        (RUNTIME / "ready").unlink(missing_ok=True)
        shutdown.touch()
        if proc.wait(timeout=90):
            raise RuntimeError("Shutdown failed")


def copy_stopped_world(source, dest, *, upgrading=False):
    # A physical copy is only valid with a stopped cluster on the same major.
    if (source / "db/postmaster.pid").exists():
        raise RuntimeError("Database still in use")
    if (source / "db/PG_VERSION").read_text().strip() != "16":
        raise RuntimeError("Database version requires an export and restore")

    def reject_links(directory, names):
        for name in names:
            path = Path(directory) / name
            if path.is_symlink() or (WINDOWS and path.is_junction()):
                raise ValueError("Linked world files are unsupported")
        # Converted tables can be newer than the replacement release's JSON.
        # Rebuild them on first boot, leaving the original world untouched.
        if upgrading and Path(directory) == source / "data":
            return [".cache"]
        return []

    if source.is_symlink() or (WINDOWS and source.is_junction()):
        raise ValueError("Linked world is unsupported")
    shutil.copytree(source, dest, ignore=reject_links)


def checkpoint(root, op, number):
    """Create a complete offline copy before publishing a point or swapping worlds."""
    if type(number) is not int or not 0 < number < 2**32:
        raise ValueError("Bad recovery point")
    test = op in ("snapshot", "reset")
    saved = root / ("disposable" if test else "personal")
    points = root / ("snapshots" if test else "backups")
    points.mkdir(exist_ok=True)
    if points.is_symlink() or (WINDOWS and points.is_junction()):
        raise ValueError("Linked recovery directory")
    point = points / str(number)
    stage = points / ("pending-" + secrets.token_hex(12))
    if op in ("backup", "snapshot"):
        copy_stopped_world(saved, stage)
        os.utime(stage)
        stage.rename(point)
        return
    if op not in ("restore", "reset"):
        raise ValueError(op)
    if (saved / "db/postmaster.pid").exists():
        raise RuntimeError("Database still in use")
    if (point / "disposable").exists() != test or (saved / "disposable").exists() != test:
        raise ValueError("Wrong world")
    copy_stopped_world(point, stage)
    # Retain the old copy as another recovery point. Do not overwrite it
    # if either rename fails. All paths are on the same volume.
    previous = points / str(1 + max(int(f.name) for f in points.iterdir() if f.name.isdecimal()))
    saved.rename(previous)
    try:
        stage.rename(saved)
    except OSError:
        previous.rename(saved)
        raise


def open_page(url):
    if WINDOWS:
        return os.startfile(url)
    subprocess.Popen(["xdg-open", url])


def upgrade(root, previous):
    # Old recovery points belong to their original schema. Carry the active
    # worlds forward independently and keep the previous installation intact.
    for name in ("personal", "disposable"):
        source = previous / name
        if not source.exists():
            continue
        world = root / name
        copy_stopped_world(source, world, upgrading=True)
        if (world / "disposable").exists() != (name == "disposable"):
            raise ValueError("Wrong world")
        # 1.2.12 needs new dye, item and spell fields. Refresh the staged
        # copy from the same client that populated this world, before migration.
        data = world / "data"
        if (data / "manifest.json").is_file() and not (data / "ItemColorSet.json").is_file():
            folder = Path((world / "client.txt").read_text(encoding="utf8"))
            client.check(folder)
            client.extract(folder, world)
            if not (data / "ItemColorSet.json").is_file():
                raise ValueError("Incomplete item colour extraction")
        env = environment(world)
        with database(world, env, False):
            release("setup", env.copy())
            release("start", env.copy(), probe=True)


def main(op):
    if not WINDOWS:
        os.umask(0o077)
    if op in ("backup", "snapshot", "restore", "reset"):
        return checkpoint(RUNTIME.parent, op, json.loads(sys.stdin.buffer.readline()))
    test = op in ("create_test", "test_account", "start_test", "play_test")
    name = "disposable" if test else "personal"
    op = {"create_test": "setup", "test_account": "create_account",
          "start_test": "start", "play_test": "play"}.get(op, op)
    if op == "portal":
        return open_page("http://127.0.0.1:4000/")
    if op == "play":
        return client.play(Path((RUNTIME.parent / name / "client.txt").read_text(encoding="utf8")))
    chosen = json.loads(sys.stdin.buffer.readline())
    new = op == "setup"
    if new:
        step("client")
        folder = Path(chosen)
        client.check(folder)
    elif op == "create_account":
        step("account")
        email, password = account.credentials(open_page)
    elif op not in ("start", "upgrade"):
        raise ValueError(op)
    check_ports()
    with drive() as root:
        if op == "upgrade":
            return upgrade(root, Path(chosen).parent)
        saved = root / name
        world = root / ("preparing-" + name) if new else saved
        if new:
            if saved.exists():
                raise FileExistsError()
            if world.exists():
                shutil.rmtree(world)
            world.mkdir()
            step("extract")
            client.extract(folder, world)
            (world / "client.txt").write_text(str(folder), encoding="utf8")
            keys = {"postgres": secrets.token_hex(32),
                    "secret": base64.b64encode(secrets.token_bytes(64)).decode(),
                    "cloak": base64.b64encode(secrets.token_bytes(32)).decode()}
            (world / "keys.json").write_text(json.dumps(keys))
            if test:
                (world / "disposable").touch()
        if (world / "disposable").exists() != test:
            raise ValueError("Wrong world")
        env = environment(world)
        with database(world, env, new):
            if op == "create_account":
                step("account")
                env.update(LOCAL_EMAIL=email, LOCAL_PASSWORD=password)
            release(op, env.copy())
            if op == "create_account":
                (world / "account").touch()
        if new:
            world.rename(saved)


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except Exception as exc:
        # Record only the failure location and class. Arguments can contain credentials.
        import traceback
        frames = traceback.extract_tb(exc.__traceback__)
        trace = " ".join(f"{frame.name}:{frame.lineno}" for frame in frames)
        (RUNTIME / "failure.txt").write_text(type(exc).__name__ + " " + trace)
        raise
