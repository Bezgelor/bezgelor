#!/usr/bin/env python3
"""Answer /status, /player-count, /player-details, /records and /datacube in the Bezgelor Discord. README.md in this
folder ("Status bot") is the runbook.

    python3 discord_status_bot.py --register    # once: create the slash commands in the guild
    python3 discord_status_bot.py --check       # print the answers (health API, and /records when configured)
    python3 discord_status_bot.py               # run: connect to the gateway and answer (the systemd service)

It reads the server's loopback health API (`GET <BEZGELOR_HEALTH_URL>/health`, and the PTR's when
BEZGELOR_PTR_HEALTH_URL is set) and answers with the status, build, uptime, the three listeners and the number of
players in the world. /player-details also reads `<BEZGELOR_HEALTH_URL>/api/v1/players/online` on the same loopback
API and lists the online characters' names: only `character_name`, and only names made of letters; no account,
position or anything else about a player is ever read into a reply. Nothing listens: the bot keeps one outbound
websocket to Discord's gateway (intents 0, no privileged intent) and answers each command with the interaction
callback over REST. /records reads daily counts from the production database with `psql` over the local socket as the
read-only role named like the bot's OS user (peer authentication; two constant queries, see "/records" below): counts
and dates only.

Answers are private (ephemeral) by default. Every command takes an optional boolean `public` that posts the answer in
the channel instead, and a private answer carries a "Post in channel" button (custom_id `share:<command>`, or
`share:datacube:<type>:<id>:<language>`) that answers again publicly after the same checks as the command.

Safety: answers only application commands named status, player-count, player-details or records, from its own application, in the configured
guild (DMs and other guilds are ignored), and only to members holding a role in DISCORD_ALLOWED_ROLE_IDS, users in
DISCORD_ADMIN_USER_IDS or the guild owner, checked here on every command (nobody when both lists are empty; anyone
else gets an ephemeral "You do not have access to this command."); /datacube is open to every member of the guild
and sends Datacube (api.datacube.nexus) only the search words; per-user and global rate limits; never echoes user input (replies are
built from fixed text, whitelisted words and numbers, with mentions disabled); the only commands that change anything,
/rescue and /restore, exist only with an admin API token, answer only DISCORD_GM_USER_IDS, and act through the server's
loopback admin API (README.md, "/rescue and /restore"); the token
comes from an env file that must be mode 600, and is never printed or logged; logs carry counts only.

Standard library only: the websocket client (RFC 6455: handshake, masking, ping/pong, close, fragmentation) is
`WebSocket` below. Exit 2 on a configuration error or a gateway close that retrying cannot fix (bad token,
disallowed intents), so systemd does not restart it in a loop.
"""
import argparse
import base64
import collections
import datetime
import hashlib
import ipaddress
import json
import logging
import os
import platform
import queue
import random
import re
import signal
import socket
import ssl
import stat
import struct
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field

API = 'https://discord.com/api/v10'
GATEWAY_QUERY = '?v=10&encoding=json'
USER_AGENT = 'DiscordBot (https://github.com/Bezgelor/bezgelor, 1.0) bezgelor-discord-status-bot'
ENV_NAME = 'discord-status-bot.env'
DEFAULT_ENV = os.path.expanduser('~/.config/bezgelor/' + ENV_NAME)
DEFAULT_HEALTH = 'http://127.0.0.1:4002'
DEFAULT_ADMIN_API = 'http://127.0.0.1:4004'
CACHE_SECONDS = 10.0
HEALTH_TIMEOUT = 2.0
MAX_HEALTH_BYTES = 1 << 20
MAX_MESSAGE = 8 << 20
COMMANDS = {
    'status': 'Is the Bezgelor server up? Status, build, uptime and listeners.',
    'player-count': 'How many players are online (and on the PTR).',
    'player-details': 'Who is online: the count and the character names (and the PTR\'s).',
    'records': 'Daily numbers day over day and week over week, best days and all-time totals.',
}
# The game-master commands (README.md, "/rescue and /restore"): registered and answered only when the admin API
# token is set, and only for DISCORD_GM_USER_IDS. Every answer is ephemeral.
GM_COMMANDS = {
    'rescue': {
        'description': 'Move a character to safety: its bind point, else its capital, else its starting place.',
        'options': [
            {'type': 3, 'name': 'character', 'description': 'The character, by name', 'required': True,
             'max_length': 32},
            {'type': 3, 'name': 'reason', 'description': 'For the audit log', 'max_length': 300},
        ],
    },
    'restore': {
        'description': 'Give a character back an item, or send a removed mail again.',
        'options': [
            {'type': 1, 'name': 'item', 'description': 'Mail an item to a character from the Game Master',
             'options': [
                 {'type': 3, 'name': 'character', 'description': 'The character, by name', 'required': True,
                  'max_length': 32},
                 {'type': 4, 'name': 'item_id', 'description': 'The item id', 'required': True,
                  'min_value': 1, 'max_value': 2147483647},
                 {'type': 4, 'name': 'count', 'description': 'How many (default 1)', 'min_value': 1,
                  'max_value': 1000},
                 {'type': 3, 'name': 'reason', 'description': 'For the audit log', 'max_length': 300},
             ]},
            {'type': 1, 'name': 'mail', 'description': 'List removed mail, or send one again by its log id',
             'options': [
                 {'type': 3, 'name': 'character', 'description': 'The character, by name', 'required': True,
                  'max_length': 32},
                 {'type': 4, 'name': 'log_id', 'description': 'Send this one again (from the list)',
                  'min_value': 1, 'max_value': 9007199254740991},
                 {'type': 5, 'name': 'again', 'description': 'Send it even if it was restored before'},
                 {'type': 3, 'name': 'reason', 'description': 'For the audit log', 'max_length': 300},
             ]},
        ],
    },
}
# What a command costs against the per-user rate limit (/records runs database queries; the GM commands write).
# Answers are private (only the asker sees them) unless the command's `public` option is set; a private answer
# carries a "Post in channel" button that posts the same answer for everyone.
PUBLIC_OPTION = {'type': 5, 'name': 'public', 'required': False,
                 'description': 'Post the answer in the channel for everyone (default: only you see it)'}
SHARE_ID = re.compile(r'share:(status|player-count|player-details|records)')
DC_SHARE_ID = re.compile(r'share:datacube:([a-z]{3,20}):(\d{1,9}):(en|de|fr)')
SHARE_LABELS = {'en': 'Post in channel', 'de': 'Im Kanal posten', 'fr': 'Publier dans le salon'}
COMMAND_COST = {'records': 2, 'rescue': 2, 'restore': 2}
# Close codes after which retrying cannot help (bad token, sharding, API version, intents).
FATAL_CLOSES = {4004, 4010, 4011, 4012, 4013, 4014}
# Close codes after which the session cannot be resumed.
FRESH_CLOSES = {4003, 4007, 4009}
SNOWFLAKE = re.compile(r'\d{1,20}')
ITOKEN = re.compile(r'[A-Za-z0-9._-]{1,500}')

LOG = logging.getLogger('discord_status_bot')


class ConfigError(Exception):
    pass


class GatewayError(Exception):
    pass


class FatalGateway(GatewayError):
    def __init__(self, code):
        super().__init__(f'the gateway closed with {code}, which retrying cannot fix')
        self.code = code


class WsError(Exception):
    pass


class WsProtocolError(WsError):
    pass


class WsTimeout(WsError):
    pass


class WsClosed(WsError):
    def __init__(self, code=1006, reason=''):
        super().__init__(f'websocket closed ({code})')
        self.code = code
        self.reason = reason


class TokenFilter(logging.Filter):
    """Defence in depth: a log record that somehow holds a secret has it replaced."""

    def __init__(self, secrets):
        super().__init__()
        self.secrets = [s for s in secrets if s]

    def filter(self, record):
        msg = record.getMessage()
        if any(s in msg for s in self.secrets):
            for s in self.secrets:
                msg = msg.replace(s, '[redacted]')
            record.msg, record.args = msg, ()
        return True


# -- configuration ---------------------------------------------------------------------------------------------

@dataclass
class Config:
    token: str = field(repr=False)
    guild_id: str
    health_url: str = DEFAULT_HEALTH
    ptr_health_url: str = None
    user_limit: tuple = (3, 60)        # attempts per user per window (seconds), denied ones included
    global_limit: tuple = (30, 60)     # attempts in all per window
    allowed_role_ids: frozenset = frozenset()   # members holding one of these Discord roles are answered
    admin_user_ids: frozenset = frozenset()     # and these Discord users (the guild owner too, when either is set)
    records_socket_dir: str = '/var/run/postgresql'     # /records: psql over this local socket directory,
    records_database: str = 'bezgelor_production'        # to this database,
    records_role: str = 'bezgelor-discord'               # as this role: the bot's own OS user (peer authentication)
    records_psql: str = 'psql'
    admin_api_url: str = DEFAULT_ADMIN_API                 # /rescue and /restore: the admin API on this host,
    admin_api_token: str = field(default=None, repr=False)  # its token (off while unset),
    gm_user_ids: frozenset = frozenset()                    # and the only Discord users they answer


def _url(name, value):
    value = (value or '').strip().rstrip('/')
    p = urllib.parse.urlparse(value)
    if p.scheme not in ('http', 'https') or not p.hostname or p.query or p.fragment or p.username:
        raise ConfigError(f'{name} must be an http(s) base URL such as {DEFAULT_HEALTH}')
    return value


def _limit(name, value, default):
    if value is None:
        return default
    m = re.fullmatch(r'(\d{1,4})/(\d{1,5})', value.strip())
    if not m or int(m.group(1)) < 1 or int(m.group(2)) < 1:
        raise ConfigError(f'{name} must be COUNT/SECONDS, for example 3/60')
    return int(m.group(1)), int(m.group(2))


def _ids(name, value):
    ids = [p.strip() for p in (value or '').split(',') if p.strip()]
    for i in ids:
        if not SNOWFLAKE.fullmatch(i):
            raise ConfigError(f'{name} must be a comma-separated list of Discord ids (digits)')
    return frozenset(ids)


PG_NAME = re.compile(r'[A-Za-z_][A-Za-z0-9_-]{0,62}')
SOCKET_DIR = re.compile(r'/[A-Za-z0-9._/-]{1,200}')
PSQL_PATH = re.compile(r'psql|/[A-Za-z0-9._/-]{1,200}')


def _records_setting(name, value, default, pattern):
    """A /records connection setting: a socket directory, a database or role name, or the psql path. Each is checked
    so nothing in it can be read by psql as an option."""
    value = (value or '').strip() or default
    if not pattern.fullmatch(value):
        raise ConfigError(f'{name} is not valid (README.md, "/records")')
    return value


def read_env_file(path):
    try:
        st = os.stat(path)
    except OSError:
        raise ConfigError(f'no env file at {path} (README.md, "Status bot")')
    if st.st_mode & (stat.S_IRWXG | stat.S_IRWXO):
        raise ConfigError(f'{path} is readable by others; chmod 600 it')
    values = {}
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith('#') or '=' not in line:
                continue
            k, v = line.split('=', 1)
            values[k.strip()] = v.strip().strip('"').strip("'")
    return values


def load_config(path):
    v = read_env_file(path)
    if not v.get('DISCORD_BOT_TOKEN'):
        raise ConfigError('DISCORD_BOT_TOKEN is not set in the env file')
    guild = v.get('DISCORD_GUILD_ID', '')
    if not SNOWFLAKE.fullmatch(guild):
        raise ConfigError('DISCORD_GUILD_ID must be a Discord id (digits)')
    ptr = v.get('BEZGELOR_PTR_HEALTH_URL')
    return Config(
        token=v['DISCORD_BOT_TOKEN'],
        guild_id=guild,
        health_url=_url('BEZGELOR_HEALTH_URL', v.get('BEZGELOR_HEALTH_URL') or DEFAULT_HEALTH),
        ptr_health_url=_url('BEZGELOR_PTR_HEALTH_URL', ptr) if ptr else None,
        user_limit=_limit('RATE_PER_USER', v.get('RATE_PER_USER'), (3, 60)),
        global_limit=_limit('RATE_GLOBAL', v.get('RATE_GLOBAL'), (30, 60)),
        allowed_role_ids=_ids('DISCORD_ALLOWED_ROLE_IDS', v.get('DISCORD_ALLOWED_ROLE_IDS')),
        admin_user_ids=_ids('DISCORD_ADMIN_USER_IDS', v.get('DISCORD_ADMIN_USER_IDS')),
        records_socket_dir=_records_setting('BEZGELOR_RECORDS_SOCKET_DIR', v.get('BEZGELOR_RECORDS_SOCKET_DIR'),
                                            '/var/run/postgresql', SOCKET_DIR),
        records_database=_records_setting('BEZGELOR_RECORDS_DATABASE', v.get('BEZGELOR_RECORDS_DATABASE'),
                                          'bezgelor_production', PG_NAME),
        records_role=_records_setting('BEZGELOR_RECORDS_ROLE', v.get('BEZGELOR_RECORDS_ROLE'), 'bezgelor-discord',
                                      PG_NAME),
        records_psql=_records_setting('BEZGELOR_RECORDS_PSQL', v.get('BEZGELOR_RECORDS_PSQL'), 'psql', PSQL_PATH),
        admin_api_url=_admin_url(v.get('BEZGELOR_ADMIN_API_URL') or DEFAULT_ADMIN_API),
        admin_api_token=_admin_token(v.get('BEZGELOR_ADMIN_API_TOKEN')),
        gm_user_ids=_ids('DISCORD_GM_USER_IDS', v.get('DISCORD_GM_USER_IDS')),
    )


def _admin_url(value):
    """The admin API's base URL: http on a loopback address only (the API listens on 127.0.0.1 alone)."""
    value = _url('BEZGELOR_ADMIN_API_URL', value)
    p = urllib.parse.urlparse(value)
    if p.scheme != 'http' or p.hostname not in ('127.0.0.1', 'localhost', '::1') or p.path not in ('', '/'):
        raise ConfigError('BEZGELOR_ADMIN_API_URL must be http://127.0.0.1:<port> (the admin API is loopback only)')
    return value


def _admin_token(value):
    value = (value or '').strip()
    if not value:
        return None
    if len(value) < 32 or not re.fullmatch(r'[\x21-\x7e]+', value):
        raise ConfigError('BEZGELOR_ADMIN_API_TOKEN must be 32 or more printable characters (README.md, "/rescue")')
    return value


def log_access(cfg):
    """Say at startup who can be answered, as counts. With no list configured nobody is (fail closed)."""
    if not cfg.allowed_role_ids and not cfg.admin_user_ids:
        LOG.warning('neither DISCORD_ALLOWED_ROLE_IDS nor DISCORD_ADMIN_USER_IDS is set: the bot answers nobody '
                    '(every command gets "%s")', DENIED)
    else:
        LOG.info('answering the holders of %d role(s), %d admin user(s) and the guild owner',
                 len(cfg.allowed_role_ids), len(cfg.admin_user_ids))
    if cfg.admin_api_token:
        LOG.info('/rescue and /restore: on, for %d user(s)', len(cfg.gm_user_ids))


def default_env_file():
    """systemd's LoadCredential= puts the env file in $CREDENTIALS_DIRECTORY; otherwise ~/.config/bezgelor."""
    creds = os.environ.get('CREDENTIALS_DIRECTORY')
    if creds and os.path.exists(os.path.join(creds, ENV_NAME)):
        return os.path.join(creds, ENV_NAME)
    return DEFAULT_ENV


# -- HTTP ------------------------------------------------------------------------------------------------------

_NO_PROXY = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def urllib_http(method, url, headers, body=None, timeout=10):
    """(status, headers, body) for one request; HTTP errors are returned, not raised. Never logs headers or URLs
    (interaction URLs hold the interaction's token)."""
    req = urllib.request.Request(url, method=method, headers=headers, data=body)
    opener = _NO_PROXY if urllib.parse.urlparse(url).hostname in ('127.0.0.1', 'localhost', '::1') else None
    try:
        with (opener.open(req, timeout=timeout) if opener else urllib.request.urlopen(req, timeout=timeout)) as r:
            return r.status, dict(r.headers), r.read(MAX_HEALTH_BYTES + 1)
    except urllib.error.HTTPError as e:
        with e:
            return e.code, dict(e.headers or {}), e.read(MAX_HEALTH_BYTES + 1) or b''


def rest_call(http, method, url, token=None, payload=None, timeout=10):
    """One Discord REST call with one wait on a 429. Returns (status, parsed JSON or None)."""
    headers = {'User-Agent': USER_AGENT}
    if token:
        headers['Authorization'] = f'Bot {token}'
    body = None
    if payload is not None:
        headers['Content-Type'] = 'application/json'
        body = json.dumps(payload).encode()
    for attempt in range(2):
        status, rh, data = http(method, url, headers, body, timeout)
        if status == 429 and attempt == 0:
            try:
                wait = float(json.loads(data).get('retry_after', 1))
            except (ValueError, AttributeError):
                wait = 1.0
            time.sleep(min(max(wait, 0.1), 5.0))
            continue
        break
    try:
        parsed = json.loads(data) if data else None
    except ValueError:
        parsed = None
    return status, parsed


# -- the websocket client (RFC 6455) ---------------------------------------------------------------------------

WS_GUID = b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11'
OP_CONT, OP_TEXT, OP_BINARY, OP_CLOSE, OP_PING, OP_PONG = 0, 1, 2, 8, 9, 10


def _xor(data, key):
    n = len(data)
    if not n:
        return b''
    k = (key * (n // 4 + 1))[:n]
    return (int.from_bytes(data, 'big') ^ int.from_bytes(k, 'big')).to_bytes(n, 'big')


def _is_loopback(host):
    if host == 'localhost':
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


class WebSocket:
    """A client websocket over one socket: text messages in and out, control frames handled inside `recv`.
    No extensions are negotiated (no compression). Not thread safe; one thread owns it."""

    def __init__(self, sock, leftover=b''):
        self.sock = sock
        self.buf = bytearray(leftover)
        self.close_sent = False
        self._frag_op = None
        self._frag = bytearray()

    @classmethod
    def connect(cls, url, allow_insecure_loopback=False, timeout=15):
        p = urllib.parse.urlparse(url)
        if p.scheme == 'ws':
            if not (allow_insecure_loopback and _is_loopback(p.hostname or '')):
                raise WsProtocolError('plain ws:// is allowed only to the loopback address, for tests')
        elif p.scheme != 'wss':
            raise WsProtocolError('not a websocket URL')
        host, port = p.hostname, p.port or (443 if p.scheme == 'wss' else 80)
        path = (p.path or '/') + (f'?{p.query}' if p.query else '')
        raw = socket.create_connection((host, port), timeout=timeout)
        try:
            sock = raw
            if p.scheme == 'wss':
                sock = ssl.create_default_context().wrap_socket(raw, server_hostname=host)
            key = base64.b64encode(os.urandom(16))
            netloc = host if p.port is None else f'{host}:{p.port}'
            request = (f'GET {path} HTTP/1.1\r\nHost: {netloc}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n'
                       f'Sec-WebSocket-Key: {key.decode()}\r\nSec-WebSocket-Version: 13\r\n'
                       f'User-Agent: {USER_AGENT}\r\n\r\n')
            sock.sendall(request.encode())
            head = b''
            while b'\r\n\r\n' not in head:
                data = sock.recv(4096)
                if not data:
                    raise WsProtocolError('the server closed during the handshake')
                head += data
                if len(head) > 16384:
                    raise WsProtocolError('handshake response too large')
            head, leftover = head.split(b'\r\n\r\n', 1)
            lines = head.decode('latin-1').split('\r\n')
            parts = lines[0].split(' ', 2)
            if len(parts) < 2 or parts[1] != '101':
                raise WsProtocolError(f'handshake refused: {lines[0][:60]}')
            headers = {}
            for line in lines[1:]:
                if ':' in line:
                    k, v = line.split(':', 1)
                    headers[k.strip().lower()] = v.strip()
            expected = base64.b64encode(hashlib.sha1(key + WS_GUID).digest()).decode()
            if (headers.get('upgrade', '').lower() != 'websocket'
                    or 'upgrade' not in headers.get('connection', '').lower()
                    or headers.get('sec-websocket-accept') != expected
                    or 'sec-websocket-extensions' in headers):
                raise WsProtocolError('bad handshake response')
            return cls(sock, leftover)
        except BaseException:
            raw.close()
            raise

    # sending

    def _send(self, op, payload, fin=True):
        n = len(payload)
        head = bytes([(0x80 if fin else 0) | op])
        if n < 126:
            head += bytes([0x80 | n])
        elif n < 65536:
            head += bytes([0x80 | 126]) + struct.pack('>H', n)
        else:
            head += bytes([0x80 | 127]) + struct.pack('>Q', n)
        mask = os.urandom(4)
        self.sock.sendall(head + mask + _xor(payload, mask))

    def send_text(self, text):
        self._send(OP_TEXT, text.encode())

    def close(self, code=1000, reason=''):
        """Send a close frame (once), wait briefly for the server's, then close the socket."""
        try:
            if not self.close_sent:
                self.close_sent = True
                self._send(OP_CLOSE, struct.pack('>H', code) + reason.encode()[:120])
                end = time.monotonic() + 1.0
                while time.monotonic() < end:
                    self.recv(max(end - time.monotonic(), 0.01))
        except (WsError, OSError):
            pass
        finally:
            try:
                self.sock.close()
            except OSError:
                pass

    # receiving

    def _frame(self):
        """One complete frame from the buffer as (fin, opcode, payload), or None when it is not all here."""
        b = self.buf
        if len(b) < 2:
            return None
        fin, rsv, op = b[0] & 0x80, b[0] & 0x70, b[0] & 0x0F
        masked, n, i = b[1] & 0x80, b[1] & 0x7F, 2
        if rsv:
            raise WsProtocolError('reserved bits set without an extension')
        if masked:
            raise WsProtocolError('a frame from the server was masked')
        if n == 126:
            if len(b) < 4:
                return None
            n, i = struct.unpack('>H', b[2:4])[0], 4
        elif n == 127:
            if len(b) < 10:
                return None
            n, i = struct.unpack('>Q', b[2:10])[0], 10
        if op >= 8 and (n > 125 or not fin):
            raise WsProtocolError('bad control frame')
        if n > MAX_MESSAGE:
            raise WsProtocolError('frame too large')
        if len(b) < i + n:
            return None
        payload = bytes(b[i:i + n])
        del b[:i + n]
        return bool(fin), op, payload

    def recv(self, timeout):
        """The next whole text message (str) or binary message (bytes). Answers pings, raises WsClosed on a close
        frame or a lost connection, WsTimeout when nothing whole arrived in `timeout` seconds (a partial frame
        stays buffered)."""
        deadline = time.monotonic() + timeout
        while True:
            frame = self._frame()
            if frame is None:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise WsTimeout('no message')
                self.sock.settimeout(remaining)
                try:
                    data = self.sock.recv(65536)
                except (socket.timeout, TimeoutError):
                    raise WsTimeout('no message')
                except OSError as e:
                    raise WsClosed(1006, f'connection lost: {type(e).__name__}')
                if not data:
                    raise WsClosed(1006, 'connection lost')
                self.buf += data
                continue
            fin, op, payload = frame
            if op == OP_PING:
                self._send(OP_PONG, payload)
            elif op == OP_PONG:
                pass
            elif op == OP_CLOSE:
                code = struct.unpack('>H', payload[:2])[0] if len(payload) >= 2 else 1005
                if not self.close_sent:
                    self.close_sent = True
                    try:
                        self._send(OP_CLOSE, payload[:2])
                    except OSError:
                        pass
                raise WsClosed(code, payload[2:].decode('utf-8', 'replace'))
            elif op in (OP_TEXT, OP_BINARY):
                if self._frag_op is not None:
                    raise WsProtocolError('a new message began inside a fragmented one')
                if fin:
                    return payload.decode('utf-8') if op == OP_TEXT else payload
                self._frag_op, self._frag = op, bytearray(payload)
            elif op == OP_CONT:
                if self._frag_op is None:
                    raise WsProtocolError('a continuation frame with no message')
                self._frag += payload
                if len(self._frag) > MAX_MESSAGE:
                    raise WsProtocolError('message too large')
                if fin:
                    data, op0 = bytes(self._frag), self._frag_op
                    self._frag_op, self._frag = None, bytearray()
                    return data.decode('utf-8') if op0 == OP_TEXT else data
            else:
                raise WsProtocolError(f'unknown opcode {op}')


# -- the gateway -----------------------------------------------------------------------------------------------

def _gateway_host_ok(url, allow_insecure_loopback):
    p = urllib.parse.urlparse(url)
    host = p.hostname or ''
    if p.scheme == 'wss' and (host == 'discord.gg' or host.endswith('.discord.gg')):
        return True
    return allow_insecure_loopback and p.scheme == 'ws' and _is_loopback(host)


class Gateway:
    """One gateway session kept alive: HELLO, heartbeats (first one jittered, an unacknowledged one ends the
    connection), IDENTIFY with intents 0 or RESUME, op 7 reconnect, op 9 invalid session, reconnects with backoff.
    Each INTERACTION_CREATE's payload goes to `on_interaction`; nothing else is acted on."""

    def __init__(self, cfg, http, on_interaction, on_ready=None, connect=WebSocket.connect,
                 allow_insecure_loopback=False, backoff_base=1.0, backoff_max=60.0, invalid_session_wait=(1, 5)):
        self.cfg = cfg
        self.http = http
        self.on_interaction = on_interaction
        self.on_ready = on_ready
        self.connect = connect
        self.insecure = allow_insecure_loopback
        self.backoff_base = backoff_base
        self.backoff_max = backoff_max
        self.invalid_session_wait = invalid_session_wait
        self.session_id = None
        self.resume_url = None
        self.seq = None
        self.application_id = None
        self._url = None
        self._stop = threading.Event()

    def stop(self):
        self._stop.set()

    def gateway_url(self):
        status, body = rest_call(self.http, 'GET', f'{API}/gateway/bot', token=self.cfg.token)
        if status in (401, 403):
            raise FatalGateway(4004)
        if status != 200 or not isinstance(body, dict) or not isinstance(body.get('url'), str):
            raise GatewayError(f'GET /gateway/bot answered {status}')
        if not _gateway_host_ok(body['url'], self.insecure):
            raise GatewayError('the gateway URL is not a Discord host')
        limit = body.get('session_start_limit') or {}
        if limit.get('remaining') == 0:
            wait = min(float(limit.get('reset_after', 60000)) / 1000, 3600)
            LOG.warning('no session starts left; waiting %d s', wait)
            self._stop.wait(wait)
        return body['url']

    def _wait(self, seconds):
        self._stop.wait(seconds)

    def run(self):
        """Until stop(): connect, keep the session, reconnect. Raises FatalGateway on a close retrying cannot fix."""
        failures = 0
        while not self._stop.is_set():
            if failures:
                delay = min(self.backoff_base * 2 ** (failures - 1), self.backoff_max)
                self._wait(delay * (0.5 + random.random() / 2))
                if self._stop.is_set():
                    break
            try:
                if self.session_id and self.resume_url:
                    url = self.resume_url
                else:
                    if self._url is None:
                        self._url = self.gateway_url()
                    url = self._url
                reached = self._connection(url)
                failures = 0 if reached else failures + 1
            except FatalGateway:
                raise
            except (WsError, OSError, GatewayError, ValueError) as e:
                failures += 1
                self._url = None if failures > 2 else self._url
                LOG.warning('gateway connection failed (%s); retry %d', type(e).__name__, failures)

    def _send(self, ws, op, d):
        ws.send_text(json.dumps({'op': op, 'd': d}))

    def _connection(self, url):
        """One websocket connection. Returns True when it reached READY or RESUMED (the backoff resets)."""
        ws = self.connect(url.rstrip('/') + GATEWAY_QUERY if '?' not in url else url,
                          allow_insecure_loopback=self.insecure)
        reached = False
        try:
            hello = json.loads(ws.recv(30))
            if hello.get('op') != 10:
                raise GatewayError('no HELLO')
            interval = float(hello['d']['heartbeat_interval']) / 1000
            next_beat = time.monotonic() + interval * random.random()
            acked = True
            if self.session_id:
                self._send(ws, 6, {'token': self.cfg.token, 'session_id': self.session_id, 'seq': self.seq})
            else:
                self._send(ws, 2, {'token': self.cfg.token, 'intents': 0,
                                   'properties': {'os': platform.system().lower() or 'linux',
                                                  'browser': 'bezgelor-status-bot', 'device': 'bezgelor-status-bot'}})
            while not self._stop.is_set():
                now = time.monotonic()
                if now >= next_beat:
                    if not acked:
                        LOG.warning('heartbeat not acknowledged; reconnecting')
                        ws.close(4000, 'zombie')                # not 1000/1001: the session stays resumable
                        return reached
                    self._send(ws, 1, self.seq)
                    acked = False
                    next_beat = now + interval
                try:
                    raw = ws.recv(min(max(next_beat - time.monotonic(), 0.01), 0.5))
                except WsTimeout:
                    continue
                msg = json.loads(raw)
                op = msg.get('op')
                if op == 0:
                    if isinstance(msg.get('s'), int):
                        self.seq = msg['s']
                    t, d = msg.get('t'), msg.get('d') or {}
                    if t == 'READY':
                        self.session_id = d.get('session_id')
                        resume = d.get('resume_gateway_url')
                        self.resume_url = resume if isinstance(resume, str) and _gateway_host_ok(
                            resume, self.insecure) else None
                        app = (d.get('application') or {}).get('id')
                        self.application_id = app if isinstance(app, str) and SNOWFLAKE.fullmatch(app) else None
                        if self.on_ready and self.application_id:
                            self.on_ready(self.application_id)
                        reached = True
                        LOG.info('gateway ready')
                    elif t == 'RESUMED':
                        reached = True
                        LOG.info('gateway resumed')
                    elif t == 'INTERACTION_CREATE' and isinstance(d, dict):
                        self.on_interaction(d)
                elif op == 1:
                    self._send(ws, 1, self.seq)
                elif op == 11:
                    acked = True
                elif op == 7:
                    LOG.info('gateway asked to reconnect')
                    ws.close(4000, 'reconnect')
                    return True
                elif op == 9:
                    if not msg.get('d'):
                        self.session_id = self.resume_url = self.seq = None
                    LOG.info('invalid session (%s)', 'resumable' if msg.get('d') else 'identify again')
                    ws.close(4000, 'invalid session')
                    self._wait(random.uniform(*self.invalid_session_wait))
                    return True
            ws.close(1000, 'stopping')
            return reached
        except WsClosed as e:
            ws.close()
            if e.code in FATAL_CLOSES:
                LOG.error('gateway closed with %d: check the token and the intents (README.md)', e.code)
                raise FatalGateway(e.code)
            if e.code in FRESH_CLOSES:
                self.session_id = self.resume_url = self.seq = None
            LOG.warning('gateway closed (%d)', e.code)
            return reached
        except BaseException:
            ws.close(4000)
            raise


# -- answering -------------------------------------------------------------------------------------------------

STATUS_WORDS = {'ok': 'online (ok)', 'degraded': 'online (degraded)', 'down': 'down'}
LISTENER_WORDS = {'up', 'down', 'disabled'}
BUILD = re.compile(r'[A-Za-z0-9._+-]{1,40}')
NOT_ANSWERING = 'the server is not answering'
TOO_MANY = 'Too many requests; try again in a minute.'
DENIED = 'You do not have access to this command.'
OWNER_RETRY_SECONDS = 600


def summarize(report):
    """The only fields a reply may use, each checked: a status word, a build id, whole seconds, three listener
    words and one count. Everything else in the report (names, alerts, errors) is dropped here."""
    if not isinstance(report, dict):
        return None
    out = {'status': report.get('status') if report.get('status') in STATUS_WORDS else 'unknown'}
    build = report.get('build')
    out['build'] = build if isinstance(build, str) and BUILD.fullmatch(build) else 'unknown'
    up = report.get('uptime_seconds')
    out['uptime'] = up if isinstance(up, int) and not isinstance(up, bool) and up >= 0 else None
    listeners = report.get('listeners') if isinstance(report.get('listeners'), dict) else {}
    out['listeners'] = {}
    for name in ('auth', 'realm', 'world'):
        st = (listeners.get(name) or {}).get('status') if isinstance(listeners.get(name), dict) else None
        out['listeners'][name] = st if st in LISTENER_WORDS else 'unknown'
    zones = report.get('zones') if isinstance(report.get('zones'), dict) else {}
    players = zones.get('players')
    out['players'] = players if isinstance(players, int) and not isinstance(players, bool) and players >= 0 else None
    return out


def fetch_health(http, base_url):
    """The summary of `<base>/health`, or None when it does not answer with a health report (that is the status)."""
    try:
        status, _h, body = http('GET', base_url + '/health', {'User-Agent': USER_AGENT, 'Accept': 'application/json'},
                                None, HEALTH_TIMEOUT)
    except (OSError, ValueError, urllib.error.URLError):
        return None
    if status not in (200, 503) or len(body) > MAX_HEALTH_BYTES:
        return None
    try:
        return summarize(json.loads(body))
    except ValueError:
        return None


def uptime_text(seconds):
    d, rem = divmod(seconds, 86400)
    h, rem = divmod(rem, 3600)
    m = rem // 60
    if d:
        return f'{d} d {h} h {m} min'
    if h:
        return f'{h} h {m} min'
    return f'{m} min'


def status_text(live, ptr, ptr_configured):
    if live is None:
        lines = [f'Bezgelor: {NOT_ANSWERING}.']
    else:
        lines = [f"Bezgelor: {STATUS_WORDS.get(live['status'], 'unknown')}", f"Build: {live['build']}"]
        if live['uptime'] is not None:
            lines.append(f"Uptime: {uptime_text(live['uptime'])}")
        lines.append('Listeners: ' + ', '.join(f'{n} {live["listeners"][n]}' for n in ('auth', 'realm', 'world')))
        lines.append(f'Players: {player_count(live)}')
    if ptr_configured:
        lines.append(f'PTR: {NOT_ANSWERING}' if ptr is None
                     else f"PTR: {STATUS_WORDS.get(ptr['status'], 'unknown')}, {player_count(ptr)}")
    return '\n'.join(lines)


def player_count(snap):
    """'12 players online', '1 player online' or 'player count unavailable'."""
    n = snap['players']
    if n is None:
        return 'player count unavailable'
    return f"{n} {'player' if n == 1 else 'players'} online"


def players_line(label, snap):
    if snap is None:
        return f'{label}: {NOT_ANSWERING}'
    return f'{label}: {player_count(snap)}'


# A character name as the game allows it: letters, with single spaces, hyphens or apostrophes between them.
CHARACTER_NAME = re.compile(r"[^\W\d_](?:[^\W\d_]|['\- ](?=[^\W\d_])){0,31}")
NAMES_LIMIT = 1500       # characters of names per realm in one reply (Discord allows 2000 in all)


def fetch_names(http, base_url):
    """The sorted character names of `<base>/api/v1/players/online` (the same loopback API as /health), or None when
    it does not answer with a list. Only `character_name` is read, and only names of letters (CHARACTER_NAME): an
    account id, a position or anything else in a row never reaches a reply."""
    try:
        status, _h, body = http('GET', base_url + '/api/v1/players/online',
                                {'User-Agent': USER_AGENT, 'Accept': 'application/json'}, None, HEALTH_TIMEOUT)
    except (OSError, ValueError, urllib.error.URLError):
        return None
    if status != 200 or len(body) > MAX_HEALTH_BYTES:
        return None
    try:
        rows = json.loads(body).get('players')
    except (ValueError, AttributeError):
        return None
    if not isinstance(rows, list):
        return None
    names = {r.get('character_name') for r in rows if isinstance(r, dict)}
    return sorted((n for n in names if isinstance(n, str) and CHARACTER_NAME.fullmatch(n)), key=str.casefold)


def names_line(snap, names):
    """'Aria, Borin, ...' cut to NAMES_LIMIT characters with '+N more'; '' when nobody is on."""
    if snap is None or not snap['players'] and not names:
        return ''
    if names is None:
        return '(names unavailable)'
    shown, size = [], 0
    for n in names:
        if size + len(n) + 2 > NAMES_LIMIT:
            break
        shown.append(n)
        size += len(n) + 2
    rest = len(names) - len(shown)
    return ', '.join(shown) + (f' +{rest} more' if rest else '')


def players_text(live, ptr, ptr_configured):
    """/player-count: counts only."""
    lines = [players_line('Bezgelor', live)]
    if ptr_configured:
        lines.append(players_line('PTR', ptr))
    return '\n'.join(lines)


def player_details_text(live, ptr, ptr_configured, live_names, ptr_names):
    """/player-details: each count followed by the character names."""
    lines = [players_line('Bezgelor', live), names_line(live, live_names)]
    if ptr_configured:
        lines += [players_line('PTR', ptr), names_line(ptr, ptr_names)]
    return '\n'.join(line for line in lines if line)

# -- /records ---------------------------------------------------------------------------------------------------
#
# Two constant queries, run by `psql` as a SELECT-only role (README.md, "/records"); nothing from Discord ever
# reaches them. Each prints rows of four tab-separated fields: kind, UTC day, metric, count. Days are UTC days.
#
# The metrics, verified against the production event store (2026-12-06):
#   logins       session.login: a password login at the auth server (not session.connected, a bare TCP accept)
#   created      character.created (matches characters.inserted_at day by day)
#   quests       quest.completed
#   kills        combat.kill: one row per creature killed by players
#   dungeon_bosses, expedition_bosses, raid_bosses
#                encounter.defeated of a creature BOSSES lists for that world: distinct (world, instance, creature) a
#                day, so a wipe and a re-kill in one run, or several rows of one fight, count once
#   deaths       combat.death: one row per player death (creature, environment or player killer)
#   levels       character.level_up: one row per level (every row so far is one level)
#   money_in     currency.changed in the player's money (character currency 1, which the database and the event
#                store call "credits"; amounts are copper, 10,000 copper = 1 gold) with a positive amount, without
#                the transfers between players (mail, trade, cod): loot, vendor sales, salvage, quest and reward
#                money. Loot, vendor and salvage rows carry the currency in subject_id; quest and reward rows carry
#                it as data.currency_type with subject_id NULL.
#   money_out    the negative ones, without the transfers (mail_send, trade, cod): vendor purchases and buybacks,
#                repairs, taxis and transport, abilities, housing, costumes and dyes, market and postage fees
#   mails        mail.sent with kind player (the system mails, rewards and returns, are left out)
#   events       public_event.finished: one row per player finishing a public event (there is no run id)
#   players      world.online in event_rollups: the highest number of players online in a minute of the day

METRICS = (
    ('logins', '🔑', 'Logins'),
    ('created', '🆕', 'New characters'),
    ('quests', '📜', 'Quests completed'),
    ('kills', '🗡️', 'Creatures defeated'),
    ('dungeon_bosses', '⚔️', 'Dungeon bosses defeated'),
    ('expedition_bosses', '🏹', 'Expedition and adventure bosses defeated'),
    ('raid_bosses', '🐉', 'Raid bosses defeated'),
    ('deaths', '💀', 'Player deaths'),
    ('levels', '⬆️', 'Level-ups'),
    ('money_in', '💰', 'Gold earned'),
    ('money_out', '💸', 'Gold spent'),
    ('mails', '📬', 'Player mails sent'),
    ('events', '🎪', 'Public events finished (per player)'),
)
METRIC_KEYS = tuple(k for k, _e, _l in METRICS)
MONEY_KEYS = ('money_in', 'money_out')
DATABASE_MONEY_NAME = 'credits'      # what the database and the event store call currency 1; never in a reply
# A count begins on its first day above zero, except the bosses: zero is a real answer for them (raids), and
# encounter.defeated began with the combat events, on the first day of combat.kill.
COUNTED_SINCE = {'dungeon_bosses': 'kills', 'expedition_bosses': 'kills', 'raid_bosses': 'kills'}
DISCORD_LIMIT = 2000
TOTALS = (('quests', '📜', 'Quests completed'), ('kills', '🗡️', 'Creatures defeated'),
          ('dungeon_bosses', '⚔️', 'Dungeon bosses defeated'),
          ('expedition_bosses', '🏹', 'Expedition and adventure bosses defeated'),
          ('raid_bosses', '🐉', 'Raid bosses defeated'),
          ('deaths', '💀', 'Player deaths'), ('levels', '⬆️', 'Levels gained'))

# The bosses counted by /records: (world id, instance, boss creature ids, normal and veteran), derived from the
# instance data (apps/bezgelor_data/priv/data/instances/*.json): every encounter with role "boss" (Stormtalon's Lair
# gives no roles: its three bosses, not its two "(optional, random)" minibosses), creature_id and the creatures of
# multi-unit fights. Group "dungeon": the classic five-player dungeons (kind dungeon); "expedition": expeditions and
# adventures; "raid": raids. Micro instances, the
# tutorials (the new player experience, world 3460), PvP maps and open-world bosses are not instances of either.
# Ordinary enemies a script runs as encounters (Fragment Zero's waves) are not bosses. A test checks this against
# the data both ways; regenerate it when the data changes.
BOSSES = {
    'dungeon': (
        (382, 'stormtalons-lair', (17160, 17163, 17166, 32703, 33405, 33406)),
        (1263, 'skullcano', (24475, 24486, 24489, 24893, 24894, 24895)),
        (1271, 'sanctuary-of-the-swordmaiden', (28599, 28600, 28720, 28721, 28727, 28728, 28732, 28733, 28735, 28736)),
        (1336, 'ruins-of-kel-voreth', (32531, 32533, 32534, 32535, 32536, 32539)),
        (2980, 'ultimate-protogames', (61417, 61463, 61468, 62010, 62324, 62428, 62575, 62902, 63319, 65794)),
        (3173, 'protogames-academy', (67475, 67594, 67663, 67668, 67757, 67944, 68096, 71082, 71203, 71205, 71209, 71226, 71319, 71538)),
    ),
    'expedition': (
        (1149, 'hycrest-insurrection', (17928, 18445, 23503, 48373, 48613, 48617, 48778, 50758)),
        (1181, 'malgrave-trail', (19665, 19818, 20584, 20814, 20828, 34427)),
        (1232, 'infestation', (26833, 69019)),
        (1233, 'siege-of-tempest-refuge', (21544, 21545, 21546, 21547, 21549, 21550, 21551, 21552, 21557, 22166, 22167, 22168, 22169, 22170, 22171, 22176, 22199, 22244, 51576, 51577, 51578, 51579, 51580, 51582, 51583, 51584, 51590)),
        (1319, 'outpost-m-13', (23455, 23513, 69078)),
        (1323, 'crimelords-of-whitevale', (23801, 23809, 23832, 40311, 40406, 52091, 52097, 52102, 52186, 52187, 68151, 68152)),
        (1393, 'war-of-the-wilds', (25952, 25956, 25958, 25967, 25968, 25970, 52497, 52498, 52499)),
        (1627, 'rage-logic', (32326, 69099)),
        (2149, 'space-madness', (46483, 46889, 48107, 48353, 69153, 69162, 69170, 69204)),
        (2183, 'the-gauntlet', (48554, 69305)),
        (2188, 'deep-space-exploration', (48703, 48704, 69267, 69299)),
        (3176, 'bay-of-betrayal', (67701, 68206, 68207)),
        (3180, 'fragment-zero', (67522, 67526, 67527, 67528, 69088, 69635, 69664, 69672, 69673, 69674)),
        (3404, 'evil-from-the-ether', (71037, 71039, 71287, 71288)),
    ),
    'raid': (
        (1333, 'datascape', (30495, 30496, 30497, 30498, 30499, 30500, 30501, 30502, 30503, 30504, 30505, 46320, 48041, 48213, 48719, 48720, 48724, 48725, 48907)),
        (1462, 'genetic-archives', (49198, 49395, 52963, 52964, 52968, 52969, 52970, 52971, 52974, 53608, 54027, 54029, 54030, 54031, 54032, 54629, 58345, 62881, 63344)),
        (3032, 'redmoon-terror', (65758, 65759, 65800, 65997, 65998, 66083, 66084, 66085, 66154, 66165, 66231, 66233, 66234, 68655, 72758, 73622)),
        (3040, 'initialization-core-y83', (50423, 50472, 50979)),
    ),
}

_DAILY = """SELECT to_char(w.d, 'YYYY-MM-DD'), m.k, m.v FROM (
  SELECT (occurred_at AT TIME ZONE 'UTC')::date AS d,
    count(*) FILTER (WHERE type = 'session.login') AS logins,
    count(*) FILTER (WHERE type = 'character.created') AS created,
    count(*) FILTER (WHERE type = 'quest.completed') AS quests,
    count(*) FILTER (WHERE type = 'combat.kill') AS kills,
    count(*) FILTER (WHERE type = 'combat.death') AS deaths,
    count(*) FILTER (WHERE type = 'character.level_up') AS levels,
    coalesce(sum(amount) FILTER (WHERE type = 'currency.changed' AND amount > 0 AND character_id IS NOT NULL
      AND ((subject_type = 'currency' AND subject_id = 1) OR (subject_id IS NULL AND data->>'currency_type' = '1'))
      AND coalesce(data->>'source', '') NOT IN ('mail', 'trade', 'cod')), 0)::bigint AS money_in,
    coalesce(-sum(amount) FILTER (WHERE type = 'currency.changed' AND amount < 0 AND character_id IS NOT NULL
      AND ((subject_type = 'currency' AND subject_id = 1) OR (subject_id IS NULL AND data->>'currency_type' = '1'))
      AND coalesce(data->>'sink', '') NOT IN ('mail_send', 'trade', 'cod')), 0)::bigint AS money_out,
    count(*) FILTER (WHERE type = 'mail.sent' AND data->>'kind' = 'player') AS mails,
    count(*) FILTER (WHERE type = 'public_event.finished') AS events
  FROM game_events
  WHERE type IN ('session.login', 'character.created', 'quest.completed', 'combat.kill', 'combat.death',
                 'character.level_up', 'currency.changed', 'mail.sent', 'public_event.finished')
    AND occurred_at RANGE
  GROUP BY 1
) w LEFT JOIN (
  SELECT (occurred_at AT TIME ZONE 'UTC')::date AS d,
    count(DISTINCT (world_id, instance_id, data->>'creature_id'))
      FILTER (WHERE (world_id, data->>'creature_id') IN (DUNGEON_PAIRS)) AS dungeon_bosses,
    count(DISTINCT (world_id, instance_id, data->>'creature_id'))
      FILTER (WHERE (world_id, data->>'creature_id') IN (EXPEDITION_PAIRS)) AS expedition_bosses,
    count(DISTINCT (world_id, instance_id, data->>'creature_id'))
      FILTER (WHERE (world_id, data->>'creature_id') IN (RAID_PAIRS)) AS raid_bosses
  FROM game_events
  WHERE type = 'encounter.defeated' AND occurred_at RANGE
  GROUP BY 1
) b ON b.d = w.d CROSS JOIN LATERAL (VALUES ('logins', w.logins), ('created', w.created), ('quests', w.quests),
  ('kills', w.kills), ('dungeon_bosses', coalesce(b.dungeon_bosses, 0)),
  ('expedition_bosses', coalesce(b.expedition_bosses, 0)), ('raid_bosses', coalesce(b.raid_bosses, 0)),
  ('deaths', w.deaths),
  ('levels', w.levels), ('money_in', w.money_in), ('money_out', w.money_out), ('mails', w.mails),
  ('events', w.events)) m(k, v)"""


def boss_pairs(group):
    """The (world, creature) list of one BOSSES group, as SQL: constant text built from the table."""
    return ', '.join(f"({w}, '{c}')" for w, _s, ids in BOSSES[group] for c in ids)


for _group in BOSSES:
    _DAILY = _DAILY.replace(_group.upper() + '_PAIRS', boss_pairs(_group))
_PEAKS = """SELECT to_char((minute AT TIME ZONE 'UTC')::date, 'YYYY-MM-DD'), 'players', max(max)::bigint
FROM event_rollups
WHERE type = 'world.online' AND scope = 'global' AND field = 'players' AND minute RANGE
GROUP BY 1"""
_TODAY = "((now() AT TIME ZONE 'UTC')::date)::timestamp AT TIME ZONE 'UTC'"
_EIGHT_DAYS_AGO = "((now() AT TIME ZONE 'UTC')::date - 8)::timestamp AT TIME ZONE 'UTC'"
_HEAD = """SET default_transaction_read_only = on;
SET statement_timeout = '8s';
"""

# Every command, cached 60 s: the UTC days from 8 days ago to now (yesterday, the day before, and yesterday's
# weekday a week earlier), pruned to the recent partitions.
RECENT_SQL = ('-- bezgelor records: recent\n' + _HEAD
              + "SELECT 'today', to_char((now() AT TIME ZONE 'UTC')::date, 'YYYY-MM-DD'), '', 0;\n"
              + "SELECT 'day', d.* FROM (" + _DAILY.replace('RANGE', '>= ' + _EIGHT_DAYS_AGO) + ') d;\n'
              + "SELECT 'peak', p.* FROM (" + _PEAKS.replace('RANGE', '>= ' + _EIGHT_DAYS_AGO) + ') p;\n')
# Every 10 minutes, and when the UTC day changes: every complete day before today (best days, totals, when each
# count began) and the longest login streak still running (account_daily_logins counts UTC days too).
HISTORY_SQL = ('-- bezgelor records: history\n' + _HEAD
               + "SELECT 'hday', d.* FROM (" + _DAILY.replace('RANGE', '< ' + _TODAY) + ') d;\n'
               + "SELECT 'hpeak', p.* FROM (" + _PEAKS.replace('RANGE', '< ' + _TODAY) + ') p;\n'
               + "SELECT 'streak', '', 'running', coalesce(max(streak_days), 0) FROM account_daily_logins "
               + "WHERE last_login_on >= (now() AT TIME ZONE 'UTC')::date - 1;\n")
RECORDS_QUERIES = (RECENT_SQL, HISTORY_SQL)
PSQL_ARGS = ('-X', '-q', '-A', '-t', '-F', '\t', '-v', 'ON_ERROR_STOP=1', '-f', '-')
RECENT_SECONDS = 60
HISTORY_SECONDS = 600
PSQL_TIMEOUT = 20
RECORDS_UNAVAILABLE = 'Bezgelor records are unavailable right now.'
ROW_KINDS = {'today', 'day', 'peak', 'hday', 'hpeak', 'streak'}
DAY = re.compile(r'\d{4}-\d{2}-\d{2}')
COUNT = re.compile(r'-?\d{1,18}')


class RecordsError(Exception):
    pass


def records_connection(cfg):
    return ('-h', cfg.records_socket_dir, '-d', cfg.records_database, '-U', cfg.records_role)


def parse_rows(out):
    """psql's output as [(kind, date or None, metric, int)]. Anything else than the shapes the two queries print
    refuses the whole answer: a reply is built from these counts only."""
    rows = []
    for raw in out.splitlines():
        if not raw.strip():
            continue
        parts = raw.split('\t')
        if len(parts) != 4:
            raise RecordsError('unexpected row')
        kind, day, key, value = parts
        if kind not in ROW_KINDS or not COUNT.fullmatch(value):
            raise RecordsError('unexpected row')
        if kind in ('day', 'hday') and key not in METRIC_KEYS or kind in ('peak', 'hpeak') and key != 'players':
            raise RecordsError('unexpected row')
        if kind == 'streak':
            d = None
        else:
            if not DAY.fullmatch(day):
                raise RecordsError('unexpected row')
            try:
                d = datetime.date.fromisoformat(day)
            except ValueError:
                raise RecordsError('unexpected row')
        rows.append((kind, d, key, int(value)))
    return rows


class Records:
    """Runs the two queries through psql, as the bot's own OS user over the local socket (peer authentication: no
    password anywhere), read only by the role's grants and settings, by PGOPTIONS and by the SET in each script, and
    keeps the rows: the recent ones for 60 s, the history for 10 minutes or until the UTC day changes. A failure is
    never cached."""

    def __init__(self, psql, connection, clock, run=subprocess.run):
        self.psql = psql
        self.connection = connection      # ('-h', socket dir, '-d', database, '-U', role)
        self.clock = clock
        self.run = run
        self.recent = None      # (time, rows)
        self.history = None     # (time, today, rows)

    def query(self, sql):
        env = {'PATH': os.environ.get('PATH', '/usr/bin:/bin'), 'LC_ALL': 'C.UTF-8', 'PGCONNECT_TIMEOUT': '5',
               'PGAPPNAME': 'bezgelor-status-bot',
               'PGOPTIONS': '-c default_transaction_read_only=on -c statement_timeout=8000'}
        try:
            r = self.run([self.psql, *self.connection, *PSQL_ARGS], input=sql, capture_output=True, text=True, timeout=PSQL_TIMEOUT,
                         env=env)
        except (OSError, subprocess.SubprocessError) as e:
            raise RecordsError(type(e).__name__)
        if r.returncode != 0:
            raise RecordsError(f'psql exited {r.returncode}')     # its stderr may name the host: never logged
        return parse_rows(r.stdout)

    def rows(self):
        now = self.clock()
        if self.recent is None or now - self.recent[0] >= RECENT_SECONDS:
            self.recent = (now, self.query(RECENT_SQL))
        recent = self.recent[1]
        today = next((d for k, d, _m, _v in recent if k == 'today'), None)
        if today is None:
            self.recent = None
            raise RecordsError('no date')
        if self.history is None or now - self.history[0] >= HISTORY_SECONDS or self.history[1] != today:
            self.history = (now, today, self.query(HISTORY_SQL))
        return today, recent, self.history[2]

    def text(self):
        try:
            today, recent, history = self.rows()
            return records_text(build_records(today, recent, history))
        except RecordsError as e:
            LOG.warning('records unavailable (%s)', e)
            return RECORDS_UNAVAILABLE


def _since_first(series, first, day):
    """The count of `day`: None before the first day with data, 0 for a day without rows after it."""
    if first is None or day < first:
        return None
    return series.get(day, 0)


def build_records(today, recent, history):
    """Everything the reply shows, from the rows of the two queries."""
    day = collections.defaultdict(dict)       # metric -> {date: count}, the recent days
    hday = collections.defaultdict(dict)      # metric -> {date: count}, every complete day
    peak, hpeak, streak = {}, {}, None
    for kind, d, key, v in recent + history:
        if kind == 'day':
            day[key][d] = v
        elif kind == 'hday':
            hday[key][d] = v
        elif kind == 'peak':
            peak[d] = v
        elif kind == 'hpeak':
            hpeak[d] = v
        elif kind == 'streak':
            streak = v
    one = datetime.timedelta(days=1)
    yesterday = today - one
    model = {'today': today, 'yesterday': yesterday, 'week_before': yesterday - 7 * one, 'lines': [],
             'totals': [], 'streak': streak}

    peaks_all = dict(hpeak)
    peaks_all.update({d: v for d, v in peak.items() if d >= today - 8 * one})
    first_peak = min((d for d, v in peaks_all.items() if v > 0), default=None)
    model['peak_today'] = peak.get(today) if today in peak else None
    model['peak_yesterday'] = _since_first(peaks_all, first_peak, yesterday)
    model['peak_week'] = _since_first(peaks_all, first_peak, today - 7 * one)
    best = max(peaks_all.values(), default=0)
    model['peak_best'] = (best, min(d for d, v in peaks_all.items() if v == best)) if best > 0 else None

    for key, emoji, label in METRICS:
        series = dict(hday[key])
        series.update(day[key])
        began = dict(hday[COUNTED_SINCE.get(key, key)])
        began.update(day[COUNTED_SINCE.get(key, key)])
        first = min((d for d, v in began.items() if v > 0 and d < today), default=None)
        value = _since_first(series, first, yesterday)
        prior = [(v, d) for d, v in series.items() if first is not None and first <= d < yesterday]
        prior_best = max(prior, key=lambda p: (p[0], -p[1].toordinal()), default=None)
        model['lines'].append({
            'key': key, 'emoji': emoji, 'label': label, 'value': value,
            'dod': _since_first(series, first, yesterday - one),
            'wow': _since_first(series, first, yesterday - 7 * one),
            'best': prior_best})
    for key, emoji, label in TOTALS:
        through_yesterday = sum(hday[key].values())
        now = through_yesterday + day[key].get(today, 0)
        before = through_yesterday - hday[key].get(yesterday, 0)
        model['totals'].append({'key': key, 'emoji': emoji, 'label': label, 'value': now,
                                'milestone': milestone(before, now)})
    return model


def milestone(before, now):
    """The largest round number passed going from `before` to `now`: a multiple of the largest power of ten not
    above `now` (40,000 for 40,060; 200,000 for 201,500), or None."""
    if now < 10 or now <= before:
        return None
    step = 10 ** (len(str(now)) - 1)
    m = now // step * step
    return m if before < m else None


def num(n):
    return f'{n:,}'


def day_text(d):
    return f'{d:%a} {d.day} {d:%b}'


def change(value, prev):
    if prev is None:
        return 'no data yet'
    if value == prev:
        return '➖'
    if prev == 0:
        return '🔼 from 0'
    if value >= 10 * prev:
        return f'🔼 ×{num(round(value / prev))}'
    pct = round(abs(value - prev) * 100 / prev)
    pct_text = f'{pct}%' if pct else '<1%'
    return f'🔼 +{pct_text}' if value > prev else f'🔽 −{pct_text}'


def gold(copper):
    """Money as players see it: whole gold from 1 gold up (10,000 copper), silver below that, copper below 1 silver."""
    if copper >= 10000:
        return f'{num(copper // 10000)} gold'
    if copper >= 100:
        return f'{copper // 100} silver'
    return f'{copper} copper'


def amount(key, value):
    return gold(value) if key in MONEY_KEYS else num(value)


def best_text(value, best, key=None):
    if best is None:
        return '🏆 first record'
    if value > best[0]:
        return '🏆 new best'
    if value == best[0] and value > 0:
        return '🏆 equals the best'
    if best[0] == 0:
        return '🏆 none yet'
    return f'🏆 best {amount(key, best[0])} ({day_text(best[1])})'


def records_text(m):
    def opt(v):
        return f'**{num(v)}**' if v is not None else 'no data yet'

    lines = ['📊 **Bezgelor records** (UTC days)',
             f"👥 Today so far: {opt(m['peak_today'])} players at the peak · yesterday {opt(m['peak_yesterday'])} · "
             f"same day last week {opt(m['peak_week'])}"]
    if m['peak_best']:
        v, d = m['peak_best']
        lines.append(f'🏆 All-time peak: **{num(v)}** on {day_text(d)}'
                     + (' (today!)' if d == m['today'] else ''))
    lines += ['', f"📅 **{day_text(m['yesterday'])}** vs the day before (day-over-day, DoD) and vs "
                  f"{day_text(m['week_before'])} (week-over-week, WoW)"]
    for ln in m['lines']:
        if ln['value'] is None:
            lines.append(f"{ln['emoji']} {ln['label']}: no data yet")
            continue
        lines.append(f"{ln['emoji']} {ln['label']}: **{amount(ln['key'], ln['value'])}** · "
                     f"DoD {change(ln['value'], ln['dod'])} · WoW {change(ln['value'], ln['wow'])} · "
                     f"{best_text(ln['value'], ln['best'], ln['key'])}")
    lines += ['', '📚 **All time** (since each count began)']
    for t in m['totals']:
        crossed = f" · 🎉 passed **{num(t['milestone'])}** since yesterday" if t.get('milestone') else ''
        lines.append(f"{t['emoji']} {t['label']} (all time): **{num(t['value'])}**{crossed}")
    if m['streak'] is not None:
        n = m['streak']
        lines.append(f"🔥 Longest login streak running: **{n} {'day' if n == 1 else 'days'}**")
    return fit(lines)


def discord_length(text):
    """Length as Discord may count it, in UTF-16 units (an emoji is two): the safe measure for its limit."""
    return len(text.encode('utf-16-le')) // 2


def fit(lines):
    """The reply within Discord's 2,000: without the repeated "(all time)", and as a last resort cut at a whole
    line with an ellipsis. Only very large numbers need it."""
    text = '\n'.join(lines)
    if discord_length(text) <= DISCORD_LIMIT:
        return text
    lines = [ln.replace(' (all time):', ':') for ln in lines]
    while discord_length('\n'.join(lines + ['\u2026'])) > DISCORD_LIMIT:
        lines.pop()
    return '\n'.join(lines + ['\u2026'])


# -- /rescue and /restore: the admin API ------------------------------------------------------------------------

GM_UNAVAILABLE = 'The admin API is not answering; nothing was done.'
CHAR_NAME = re.compile(r"[^\x00-\x1f\x7f@#<>`*_~|\\]{1,32}")
SAFE_TEXT = re.compile(r"[^\x00-\x1f\x7f@<>`*_~|\\]{1,80}")
REASON_CODE = re.compile(r'[a-z_]{1,40}( \d{1,12})?')
DATE_PREFIX = re.compile(r'(\d{4}-\d{2}-\d{2})')
REFUSALS = {
    'no_such_character': 'No character has that name.',
    'dead': 'They are dead; they must wake first.',
    'pending': 'A teleport is already under way for them.',
    'on_taxi': 'They are on a taxi; try again when they land.',
    'not_in_world': 'They are between worlds (loading); try again in a moment.',
    'timeout': "Their game did not answer; check where they are before trying again.",
    'save_failed': 'Their saved place could not be changed.',
    'invalid_count': 'The count must be 1 to 1000.',
    'too_many_attachments': 'That is more than ten stacks; send fewer.',
    'already_restored': 'That mail was restored before; set again:True to send it once more.',
    'not_restorable': 'That log entry is not a removed mail.',
    'nothing_to_restore': 'That mail held nothing.',
    'not_found': 'No removed mail has that log id.',
    'unauthorized': 'The admin API refused the bot (check BEZGELOR_ADMIN_API_TOKEN).',
    'rate_limited': 'The admin API is busy; try again in a minute.',
}
VIA_WORDS = {'bind_point': 'their bind point', 'capital': "their faction's capital (no bind point)",
             'start': "their faction's starting place"}


def _options(options):
    """{name: value} of a command's options, and the subcommand's name (or None)."""
    if not isinstance(options, list):
        return None, {}
    if len(options) == 1 and isinstance(options[0], dict) and options[0].get('type') == 1:
        sub = options[0]
        return sub.get('name'), _options(sub.get('options'))[1]
    return None, {o['name']: o.get('value') for o in options if isinstance(o, dict) and isinstance(o.get('name'), str)}


def admin_call(http, cfg, method, path, payload=None):
    """(status, parsed JSON or None) from the admin API, or (None, None) when it does not answer."""
    headers = {'User-Agent': USER_AGENT, 'Authorization': f'Bearer {cfg.admin_api_token}'}
    body = None
    if payload is not None:
        headers['Content-Type'] = 'application/json'
        body = json.dumps(payload).encode()
    try:
        status, _h, data = http(method, cfg.admin_api_url.rstrip('/') + path, headers, body, 15)
    except (OSError, urllib.error.URLError, ValueError):
        return None, None
    try:
        parsed = json.loads(data) if data else None
    except ValueError:
        parsed = None
    return status, parsed if isinstance(parsed, dict) else None


def refusal(body):
    error = body.get('error') if isinstance(body, dict) else None
    if not isinstance(error, str):
        return GM_UNAVAILABLE
    if error in REFUSALS:
        return REFUSALS[error]
    if error.startswith('unknown_item'):
        return 'No item has that id.'
    return f'Refused ({error}).' if REASON_CODE.fullmatch(error) else 'Refused.'


def _name(value):
    """A name from the server's answer (a character or an item), shown only when it is plain text."""
    return value if isinstance(value, str) and SAFE_TEXT.fullmatch(value) else None


def _int(value):
    return value if isinstance(value, int) and not isinstance(value, bool) and value >= 0 else None


def gm_answer(http, cfg, name, options):
    """The text of a /rescue or /restore answer. The caller's input goes to the admin API only; the reply is built
    from fixed words and the API's answer (names checked as plain text, numbers as numbers)."""
    sub, opts = _options(options)
    character = opts.get('character')
    if not isinstance(character, str) or not CHAR_NAME.fullmatch(character.strip() or '-'):
        return 'Give the character by name.'
    character = character.strip()
    reason = opts.get('reason') if isinstance(opts.get('reason'), str) else ''
    reason = reason[:300]

    if name == 'rescue':
        status, body = admin_call(http, cfg, 'POST', '/admin/v1/rescue', {'character': character, 'reason': reason})
        if status != 200 or not body or body.get('ok') is not True:
            return refusal(body) if status is not None else GM_UNAVAILABLE
        who = _name(body.get('character')) or 'The character'
        where = VIA_WORDS.get(body.get('via'), 'a safe place')
        when = 'now' if body.get('online') is True else 'at their next login (offline)'
        return f'{who}: moved to {where}, {when}.'

    if name == 'restore' and sub == 'item':
        item_id, count = _int(opts.get('item_id')), _int(opts.get('count', 1))
        if not item_id or not count:
            return 'Give the item id (and a count of 1 to 1000).'
        status, body = admin_call(http, cfg, 'POST', '/admin/v1/give-item',
                                  {'character': character, 'item_id': item_id, 'count': count, 'reason': reason})
        if status != 200 or not body or body.get('ok') is not True:
            return refusal(body) if status is not None else GM_UNAVAILABLE
        who = _name(body.get('character')) or 'The character'
        item = _name(body.get('item')) or 'item'
        return f'{who}: mailed {num(_int(body.get("count")) or count)} × {item} (item {item_id}) from the Game Master.'

    if name == 'restore' and sub == 'mail':
        log_id = _int(opts.get('log_id'))
        if log_id:
            status, body = admin_call(http, cfg, 'POST', '/admin/v1/restore-mail',
                                      {'log_id': log_id, 'again': opts.get('again') is True, 'reason': reason})
            if status != 200 or not body or body.get('ok') is not True:
                return refusal(body) if status is not None else GM_UNAVAILABLE
            return f'Log {log_id}: its contents were mailed again from the Game Master.'
        query = urllib.parse.urlencode({'character': character})
        status, body = admin_call(http, cfg, 'GET', '/admin/v1/removed-mail?' + query)
        if status != 200 or not body or body.get('ok') is not True:
            return refusal(body) if status is not None else GM_UNAVAILABLE
        return removed_mail_text(body)

    return 'Unknown command.'


def removed_mail_text(body):
    """The removed mail list: per mail its log id, date, why it went, what it held. Never its subject or text
    (players write those)."""
    who = _name(body.get('character')) or 'The character'
    mails = body.get('mails') if isinstance(body.get('mails'), list) else []
    if not mails:
        return f'{who}: no removed mail with items or money.'
    lines = [f'{who}: removed mail, newest first. /restore mail log_id:<id> sends one again.']
    for m in mails[:10]:
        if not isinstance(m, dict) or not _int(m.get('log_id')):
            continue
        day = DATE_PREFIX.match(str(m.get('at') or ''))
        held = []
        for it in (m.get('items') if isinstance(m.get('items'), list) else [])[:10]:
            if isinstance(it, dict) and _int(it.get('item_id')):
                held.append(f"{num(_int(it.get('count')) or 1)} × {_name(it.get('item')) or 'item'}")
        credits = _int(m.get('credits'))
        if credits:
            held.append(gold(credits))
        why = {'expired_deleted': 'expired', 'admin_deleted': 'deleted by an admin'}.get(m.get('event'), 'removed')
        done = ' (restored before)' if m.get('restored') is True else ''
        lines.append(f"log {m['log_id']} · {day.group(1) if day else '?'} · {why} · {', '.join(held) or '—'}{done}")
    return fit(lines)


# -- /datacube: look-ups in the public Datacube database ---------------------------------------------------------
# Unlike the other commands, anyone in the guild may use /datacube. It sends Datacube only the search words (never
# a user, a channel or the guild) and builds every reply from fixed text plus the fields it reads from Datacube's
# answers; links are rebuilt from a checked type and id, never taken from the answer.

DATACUBE_API = 'https://api.datacube.nexus/v1'
DATACUBE_SITE = 'https://datacube.nexus'
DATACUBE_USER_AGENT = 'bezgelor-discord-bot (+https://github.com/Bezgelor/bezgelor)'
DATACUBE_TIMEOUT = 2.5            # seconds; Discord wants an autocomplete answer within 3
DATACUBE_CACHE_SECONDS = 600      # the API itself allows caching for 10 minutes
DATACUBE_CACHE_MAX = 300
DATACUBE_BREAKER_SECONDS = 30     # after a failure Datacube is left alone this long
DATACUBE_BUDGET = (60, 60)        # requests to Datacube per window (cache hits are free)
DATACUBE_COLOR = 0xF6C234
AUTOCOMPLETE_USER = (30, 10)      # suggestion requests per user per window (seconds)
AUTOCOMPLETE_GLOBAL = (300, 10)
DATACUBE_TYPES = ('items', 'quests', 'creatures', 'spells', 'achievements', 'zones', 'datacubes', 'titles',
                  'schematics', 'missions')     # the choices of the optional `type`
DATACUBE_ALL_TYPES = frozenset(DATACUBE_TYPES) | {
    'contracts', 'challenges', 'events', 'episodes', 'dyes', 'factions', 'currencies', 'pets', 'flairs', 'decor',
    'enhancements', 'skies'}
LANGUAGES = {'en': 'English', 'de': 'Deutsch', 'fr': 'Français'}
LANG_SUFFIX = {'en': '', 'de': 'd', 'fr': 'f'}
REFERENCE = re.compile(r'([a-z]{3,20}):(\d{1,9})')
QUALITY_COLORS = {1: 0x9D9D9D, 2: 0xFFFFFF, 3: 0x1EFF00, 4: 0x0070DD, 5: 0xA335EE, 6: 0xFF8000, 7: 0xE6CC80}
QUALITY_NAMES = {
    'en': ('Inferior', 'Average', 'Good', 'Excellent', 'Superb', 'Legendary', 'Artifact'),
    'de': ('Minderwertig', 'Durchschnittlich', 'Gut', 'Exzellent', 'Hervorragend', 'Legendär', 'Artefakt'),
    'fr': ('Inférieur', 'Moyen', 'Bon', 'Excellent', 'Superbe', 'Légendaire', 'Artefact'),
}
LABELS = {          # the bot's own words; field names are FIELD_LABELS
    'en': dict(also='See also', exile='Exile', dominion='Dominion', both='Both factions', more='more', yes='Yes',
               none='Nothing found in Datacube for that.',
               busy='Datacube is busy. Try again in a minute.',
               down='Datacube is not answering. Try again later.',
               footer='Data from datacube.nexus, no guarantee of accuracy'),
    'de': dict(also='Siehe auch', exile='Verbannte', dominion='Dominion', both='Beide Fraktionen', more='weitere',
               yes='Ja',
               none='Dazu wurde nichts im Datacube gefunden.',
               busy='Der Datacube ist ausgelastet. Versuche es in einer Minute erneut.',
               down='Der Datacube antwortet nicht. Versuche es später erneut.',
               footer='Daten von datacube.nexus, ohne Gewähr'),
    'fr': dict(also='Voir aussi', exile='Exilés', dominion='Dominion', both='Les deux factions', more='autres',
               yes='Oui',
               none='Rien trouvé dans Datacube.',
               busy='Datacube est occupé. Réessayez dans une minute.',
               down='Datacube ne répond pas. Réessayez plus tard.',
               footer='Données de datacube.nexus, sans garantie'),
}
FIELD_LABELS = {
    'quality': ('Quality', 'Qualität', 'Qualité'), 'family': ('Family', 'Familie', 'Famille'),
    'category': ('Category', 'Kategorie', 'Catégorie'), 'kind': ('Type', 'Typ', 'Type'),
    'slot': ('Slot', 'Platz', 'Emplacement'), 'required_level': ('Required level', 'Benötigte Stufe', 'Niveau requis'),
    'item_level': ('Item level', 'Gegenstandsstufe', 'Niveau d’objet'), 'power': ('Power', 'Macht', 'Puissance'),
    'armor': ('Armor', 'Rüstung', 'Armure'), 'weapon_damage': ('Weapon damage', 'Waffenschaden', 'Dégâts de l’arme'),
    'assault_power': ('Assault power', 'Angriffskraft', 'Puissance d’attaque'),
    'support_power': ('Support power', 'Unterstützungskraft', 'Puissance de soutien'),
    'binding': ('Binding', 'Bindung', 'Lien'), 'stack': ('Stack', 'Stapel', 'Pile'),
    'durability': ('Durability', 'Haltbarkeit', 'Durabilité'), 'sell_price': ('Sell price', 'Verkaufswert', 'Prix de vente'),
    'unique': ('Unique', 'Einzigartig', 'Unique'), 'classes': ('Classes', 'Klassen', 'Classes'),
    'game_id': ('Game ID', 'Spiel-ID', 'ID de jeu'), 'zone': ('Zone', 'Gebiet', 'Zone'),
    'level': ('Level', 'Stufe', 'Niveau'), 'rank': ('Rank', 'Rang', 'Rang'),
    'group_size': ('Group size', 'Gruppe', 'Taille du groupe'), 'health': ('Health', 'Lebenspunkte', 'Santé'),
    'shield': ('Shield', 'Schild', 'Bouclier'),
    'interrupt_armor': ('Interrupt armor', 'Unterbrechungsrüstung', 'Armure d’interruption'),
    'affiliation': ('Affiliation', 'Zugehörigkeit', 'Affiliation'), 'object': ('Object', 'Objekt', 'Objet'),
    'vendor': ('Vendor', 'Händler', 'Marchand'), 'rare': ('Rare', 'Selten', 'Rare'),
    'min_level': ('Minimum level', 'Ab Stufe', 'Niveau minimum'), 'episode': ('Episode', 'Episode', 'Épisode'),
    'faction': ('Faction', 'Fraktion', 'Faction'), 'xp': ('XP', 'EP', 'XP'), 'reward': ('Reward', 'Belohnung', 'Récompense'),
    'shareable': ('Shareable', 'Teilbar', 'Partageable'), 'class': ('Class', 'Klasse', 'Classe'),
    'tier': ('Tier', 'Rang', 'Palier'), 'cast': ('Cast', 'Wirken', 'Incantation'), 'range': ('Range', 'Reichweite', 'Portée'),
    'cooldown': ('Cooldown', 'Abklingzeit', 'Recharge'), 'cost': ('Cost', 'Kosten', 'Coût'),
    'target': ('Target', 'Ziel', 'Cible'), 'mobility': ('Mobility', 'Bewegung', 'Mobilité'),
    'school': ('School', 'Schule', 'École'), 'tradeskill': ('Tradeskill', 'Beruf', 'Métier'),
    'creates': ('Creates', 'Ergebnis', 'Crée'), 'count': ('Count', 'Anzahl', 'Nombre'),
    'base_schematic': ('Base schematic', 'Basisbauplan', 'Schéma de base'),
    'learn_xp': ('Learn XP', 'EP Erlernen', 'XP d’apprentissage'), 'craft_xp': ('Craft XP', 'EP Herstellen', 'XP d’artisanat'),
    'price': ('Price', 'Preis', 'Prix'), 'item': ('Item', 'Gegenstand', 'Objet'), 'path': ('Path', 'Pfad', 'Voie'),
    'group': ('Group', 'Gruppe', 'Groupe'), 'quest': ('Quest', 'Quest', 'Quête'), 'spell': ('Spell', 'Zauber', 'Sort'),
    'points': ('Points', 'Punkte', 'Points'), 'needed': ('Needed', 'Benötigt', 'Requis'),
    'goals': ('Goals', 'Ziele', 'Objectifs'), 'parent': ('Parent', 'Übergeordnet', 'Parent'),
    'required': ('Required', 'Benötigt', 'Requis'), 'volume': ('Volume', 'Band', 'Volume'),
    'stats': ('Stats', 'Werte', 'Stats'), 'completion': ('Completion', 'Abschluss', 'Accomplissement'),
    'unlock': ('Unlock', 'Freischaltung', 'Déblocage'), 'shown_as': ('Shown as', 'Anzeige', 'Affiché comme'),
    'done': ('Done', 'Erledigt', 'Terminé'),
    'drops': ('Dropped by', 'Erbeutet von', 'Laissé par'), 'vendors': ('Sold by', 'Verkauft von', 'Vendu par'),
    'quests': ('Quest reward', 'Questbelohnung', 'Récompense de quête'), 'quests_in': ('Quests', 'Quests', 'Quêtes'),
    'craftedBy': ('Crafted by', 'Hergestellt durch', 'Fabriqué par'),
    'containedIn': ('Contained in', 'Enthalten in', 'Contenu dans'), 'contains': ('Contains', 'Enthält', 'Contient'),
    'challenges': ('Challenges', 'Herausforderungen', 'Défis'),
    'factionRewards': ('Reputation reward', 'Rufbelohnung', 'Récompense de réputation'),
    'episodes': ('Path episodes', 'Pfad-Episoden', 'Épisodes de voie'),
    'salvage': ('Salvages into', 'Wiederverwertung ergibt', 'Se récupère en'),
    'salvagedFrom': ('Salvaged from', 'Wiederverwertet aus', 'Récupéré de'),
    'usedIn': ('Used in', 'Material für', 'Utilisé dans'), 'effects': ('Effects', 'Effekte', 'Effets'),
    'sells': ('Sells', 'Verkauft', 'Vend'), 'spells': ('Abilities', 'Fähigkeiten', 'Capacités'),
    'starts': ('Starts quests', 'Startet Quests', 'Commence des quêtes'),
    'finishes': ('Ends quests', 'Beendet Quests', 'Termine des quêtes'),
    'questTarget': ('Quest target in', 'Questziel in', 'Cible de quête dans'),
    'events': ('Events', 'Events', 'Événements'), 'missions': ('Path missions', 'Pfad-Missionen', 'Missions de voie'),
    'objectives': ('Objectives', 'Ziele', 'Objectifs'), 'rewardItems': ('Rewards', 'Belohnungen', 'Récompenses'),
    'rewardCurrencies': ('Currencies', 'Währungen', 'Monnaies'), 'rewardRep': ('Reputation', 'Ruf', 'Réputation'),
    'givers': ('Quest giver', 'Questgeber', 'Donneur de quête'), 'finishers': ('Turn in to', 'Abgabe bei', 'À rendre à'),
    'targets': ('Targets', 'Ziele', 'Cibles'), 'zones': ('Zones', 'Gebiete', 'Zones'),
    'rewards': ('Rewards', 'Belohnungen', 'Récompenses'), 'creatures': ('Creatures', 'Kreaturen', 'Créatures'),
    'materials': ('Materials', 'Materialien', 'Matériaux'), 'items': ('Items', 'Gegenstände', 'Objets'),
    'titles': ('Titles', 'Titel', 'Titres'), 'achievements': ('Achievements', 'Erfolge', 'Hauts faits'),
    'buys': ('Buys', 'Damit kaufbar', 'Achète'), 'costs': ('Costs', 'Kosten', 'Coûts'),
}
ENUMS = {
    'bind': {1: ('Bind on pickup', 'Beim Aufheben gebunden', 'Lié quand ramassé'),
             2: ('Bind on equip', 'Beim Ausrüsten gebunden', 'Lié quand équipé')},
    'rank': {0: ('Fodder', 'Futter', 'Chair à canon'), 1: ('Minion', 'Scherge', 'Sbire'),
             2: ('Standard', 'Standard', 'Standard'), 3: ('Champion', 'Champion', 'Champion'),
             4: ('Superior', 'Überlegen', 'Supérieur'), 5: ('Elite', 'Elite', 'Élite'), 6: ('Other', 'Sonstige', 'Autre')},
    'eliteness': {0: ('Normal', 'Normal', 'Normal'), 1: ('Group', 'Gruppe', 'Groupe'), 2: ('Dungeon', 'Verlies', 'Donjon'),
                  3: ('Raid', 'Schlachtzug', 'Raid'), 4: ('Ambient', 'Umgebung', 'Ambiant')},
    'class': {1: ('Warrior', 'Krieger', 'Guerrier'), 2: ('Engineer', 'Techpionier', 'Ingénieur'),
              3: ('Esper', 'Esper', 'Esper'), 4: ('Spellslinger', 'Arkanschütze', 'Arcanero'),
              5: ('Stalker', 'Meuchler', 'Rôdeur'), 7: ('Medic', 'Sanitäter', 'Toubib'), 14: ('Player', 'Spieler', 'Joueur'),
              36: ('Warrior', 'Krieger', 'Guerrier'), 37: ('Engineer', 'Techpionier', 'Ingénieur'),
              38: ('Esper', 'Esper', 'Esper'), 39: ('Medic', 'Sanitäter', 'Toubib'), 40: ('Creature', 'Kreatur', 'Créature')},
    'school': {0: ('Physical', 'Physisch', 'Physique'), 1: ('Tech', 'Technologie', 'Technologie'),
               2: ('Magic', 'Magie', 'Magie'), 3: ('True', 'Wahrheit', 'Vrai'), 5: ('Other', 'Sonstige', 'Autre')},
}
CURRENCY_NAMES = {1: ('Credits', 'Credits', 'Crédits'), 2: ('Renown', 'Renown', 'Renommée')}
TEXT_KEYS = {'en': ('summary', 'description', 'flavor'), 'de': ('sd', 'dd', 'fd'), 'fr': ('sf', 'df', 'ff')}
MARKUP = re.compile(r'<[^>]{0,300}>')
MD_SPECIAL = re.compile(r'([\\*_~`|<>\[\]#])')
CONTROL = re.compile(r'[\x00-\x08\x0b-\x1f\x7f]')


class DatacubeError(Exception):
    """kind: 'missing' (no such entry), 'busy' (too many requests) or 'down' (no usable answer)."""

    def __init__(self, kind):
        super().__init__(kind)
        self.kind = kind


def plain(value, limit):
    """Text from Datacube made safe for a message: markup tags removed, control characters dropped, whitespace
    collapsed, cut to `limit` characters (before Discord markdown is escaped, which adds a few)."""
    if not isinstance(value, str):
        return ''
    s = value[:limit * 4]
    s = MARKUP.sub(lambda m: '' if m.group(0).startswith('</') else ' ', s)     # the data omits the space before a tag
    s = CONTROL.sub('', re.sub(r'<[^>]*$', '', s))
    s = re.sub(r'[ \t\r\f\v\u00a0]+', ' ', s)
    s = re.sub(r' ([.,;:!?)])', r'\1', s)
    s = re.sub(r'\s*\n\s*(\n\s*)+', '\n\n', s).strip()
    if len(s) > limit:
        s = s[:limit - 1].rstrip() + '…'
    return MD_SPECIAL.sub(r'\\\1', s)


def choice_text(value, limit):
    """Plain text for an autocomplete choice (shown as it is, not as markdown)."""
    s = re.sub(r'\s+', ' ', CONTROL.sub('', value)).strip()
    return s[:limit - 1].rstrip() + '…' if len(s) > limit else s


def clean_query(value):
    if not isinstance(value, str):
        return ''
    return re.sub(r'\s+', ' ', CONTROL.sub('', value)).strip()[:100]


def datacube_link(kind, ident):
    return f'{DATACUBE_SITE}/#/{kind}/{ident}'


def loc(entry, lang, row=False):
    """An entry's name in `lang`, English when it has none. Detail entries use n/nd/nf, search rows name/name_de."""
    if not isinstance(entry, dict):
        return ''
    keys = {'en': 'name', 'de': 'name_de', 'fr': 'name_fr'} if row else {'en': 'n', 'de': 'nd', 'fr': 'nf'}
    for k in (keys[lang], keys['en']):
        v = entry.get(k)
        if isinstance(v, str) and v.strip():
            return v
    return ''


def entry_text(entry, lang, limit):
    for keys in (TEXT_KEYS[lang], TEXT_KEYS['en']):
        for k in keys:
            v = entry.get(k)
            if isinstance(v, str) and plain(v, limit):
                return plain(v, limit)
    return ''


def dc_number(v):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else None


def tr(key, lang):
    """A label in `lang`: the bot's own words (LABELS) or a field name (FIELD_LABELS)."""
    names = FIELD_LABELS.get(key)
    if names:
        return names[('en', 'de', 'fr').index(lang)]
    return LABELS[lang].get(key, key)


def enum_word(table, value, lang):
    names = ENUMS[table].get(value) if isinstance(value, int) and not isinstance(value, bool) else None
    return names[('en', 'de', 'fr').index(lang)] if names else ''


def fmt_number(v):
    v = dc_number(v)
    if v is None:
        return ''
    return f'{v:,.1f}'.rstrip('0').rstrip('.') if isinstance(v, float) and v != int(v) else f'{int(v):,}'


def game_id(v):
    v = dc_number(v)
    return str(int(v)) if v is not None and v == int(v) and v >= 0 else ''


def money(amount, currency, lang):
    """Credits (currency 1, copper) as 1p 2g 3s 4c; other currencies as an amount and the currency's name."""
    amount = dc_number(amount)
    if not amount:
        return ''
    amount = int(amount)
    if currency in (None, 1):
        parts = []
        for size, unit in ((1_000_000, 'p'), (10_000, 'g'), (100, 's'), (1, 'c')):
            n, amount = divmod(amount, size)
            if n:
                parts.append(f'{n}{unit}')
        return ' '.join(parts)
    name = CURRENCY_NAMES.get(currency)
    return f"{amount:,} {name[('en', 'de', 'fr').index(lang)] if name else '#' + str(currency)}"


def ref_name(ref, lang, limit=60):
    return plain(loc(ref, lang), limit) if isinstance(ref, dict) else ''


def ref_list(items, lang, count=6, more='more'):
    """'A, B ×3, C +4 more' from a list of references (or of objectives, money costs and similar rows)."""
    if not isinstance(items, list):
        return ''
    names = []
    for it in items:
        if not isinstance(it, dict):
            continue
        if isinstance(it.get('item'), dict):                       # costs: {item: {...}, a}
            it = dict(it['item'], a=it.get('a'))
        if it.get('t') == 'currencies' and it.get('id') == 1:      # credits: shown as money
            names.append(money(it.get('a'), 1, lang))
            continue
        name = ref_name(it, lang, 70)
        if not name and it.get('a') is not None and it.get('t') is None:
            name = money(it.get('a'), it.get('cu'), lang)          # costs paid in money
        elif name:
            a = dc_number(it.get('a'))
            if a is not None and a != 1 and it.get('t') not in ('factions',):
                name += f' ×{fmt_number(a)}'
            elif a is not None and it.get('t') == 'factions':
                name += f' +{fmt_number(a)}'
        if name and str(it.get('n', '')).lower() != 'unspecified' and name not in names:
            names.append(name)
    if not names:
        return ''
    return ', '.join(names[:count]) + (f' +{len(names) - count} {more}' if len(names) > count else '')


def faction_word(entry, L):
    ex, dom = entry.get('is_exile'), entry.get('is_dominion')
    if ex and dom:
        return L['both']
    return L['exile'] if ex else L['dominion'] if dom else ''


def info_rows(kind, e, lang):
    """(label key, value text) rows for one entry: the facts Datacube's own page shows for that kind."""
    L = LABELS[lang]
    yes = L['yes']
    rng = lambda lo, hi: (f'{fmt_number(lo)} – {fmt_number(hi)}' if dc_number(lo) is not None and lo != hi
                          else fmt_number(hi))
    if kind == 'items':
        q = e.get('quality')
        slot = ref_name(e.get('slot'), lang)
        rows = [
            ('quality', QUALITY_NAMES[lang][q - 1] if isinstance(q, int) and 1 <= q <= 7 else ''),
            ('family', ref_name(e.get('family'), lang)),
            ('category', ref_name(e.get('category'), lang)),
            ('kind', ref_name(e.get('itemType'), lang)),
            ('slot', '' if slot.startswith('ItemSlot') else slot),
            ('required_level', fmt_number(e.get('required_level'))),
            ('item_level', fmt_number(e.get('effective_level'))),
            ('power', fmt_number(e.get('power'))),
            ('armor', fmt_number(e.get('cached_armor_value'))),
            ('weapon_damage', rng(e.get('weapon_damage_min'), e.get('weapon_damage_max'))
             if e.get('weapon_damage_min') else ''),
            ('assault_power', fmt_number(e.get('weapon_power'))),
            ('binding', enum_word('bind', e.get('binds_on'), lang)),
            ('stack', fmt_number(e.get('stacks')) if (dc_number(e.get('stacks')) or 0) > 1 else ''),
            ('durability', fmt_number(e.get('durability'))),
            ('sell_price', money(e.get('sold_for_amount'), e.get('sold_for_currency'), lang)),
            ('unique', yes if e.get('is_unique') else ''),
            ('classes', ', '.join(plain(loc(c, lang), 30) for c in e.get('classes') or [] if isinstance(c, dict))),
            ('game_id', game_id(e.get('id'))),
        ]
    elif kind == 'creatures':
        rows = [
            ('zone', ref_name(e.get('zone'), lang)),
            ('level', rng(e.get('level_min'), e.get('level_max')) if e.get('level_max') else ''),
            ('rank', enum_word('rank', e.get('rank'), lang)),
            ('group_size', enum_word('eliteness', e.get('eliteness'), lang)),
            ('health', rng(e.get('health_min'), e.get('health_max')) if e.get('health_max') else ''),
            ('shield', fmt_number(e.get('shield'))),
            ('interrupt_armor', fmt_number(e.get('interrupt_armor_max'))),
            ('assault_power', fmt_number(e.get('assault_power'))),
            ('support_power', fmt_number(e.get('support_power'))),
            ('affiliation', plain(e.get('affiliation'), 60)),
            ('object', yes if e.get('creature_or_object') in ('object', 2) else ''),
            ('vendor', yes if e.get('is_vendor') else ''),
            ('rare', yes if e.get('is_rare') else ''),
            ('game_id', game_id(e.get('game_id'))),
        ]
    elif kind == 'quests':
        rows = [
            ('level', fmt_number(e.get('level'))),
            ('min_level', fmt_number(e.get('min_level'))),
            ('category', ref_name(e.get('category'), lang)),
            ('episode', ref_name(e.get('episode'), lang)),
            ('faction', faction_word(e, L)),
            ('xp', fmt_number(e.get('reward_xp'))),
            ('reward', money(e.get('reward_cash'), 1, lang)),
            ('shareable', yes if e.get('shareable') else ''),
            ('game_id', game_id(e.get('game_id'))),
        ]
    elif kind == 'spells':
        rows = [
            ('class', enum_word('class', e.get('classid'), lang)),
            ('tier', fmt_number(e.get('tier'))),
            ('cast', plain(e.get('castinfo'), 60)),
            ('range', f"{fmt_number(e.get('rangemin') or 0)} – {fmt_number(e.get('rangemax'))} m"
             if dc_number(e.get('rangemax')) else ''),
            ('cooldown', plain(e.get('cooldown'), 60)),
            ('cost', plain(e.get('castcost'), 60) if isinstance(e.get('castcost'), str) else fmt_number(e.get('castcost'))),
            ('target', plain(e.get('target'), 60)),
            ('mobility', plain(e.get('mobility'), 60)),
            ('school', enum_word('school', e.get('school'), lang)),
            ('game_id', game_id(e.get('game_id'))),
        ]
    elif kind == 'schematics':
        rows = [
            ('tradeskill', ref_name(e.get('skill'), lang)),
            ('tier', fmt_number(e.get('tier'))),
            ('creates', ref_name(e.get('item'), lang)),
            ('count', fmt_number(e.get('create_count'))),
            ('base_schematic', ref_name(e.get('parent'), lang)),
            ('learn_xp', fmt_number(e.get('xp_learn'))),
            ('craft_xp', fmt_number(e.get('xp_craft'))),
            ('game_id', game_id(e.get('game_id'))),
        ]
    elif kind in ('decor', 'skies'):
        rows = [
            ('kind', ref_name(e.get('dtype'), lang)),
            ('price', money(e.get('cost'), e.get('currency_id'), lang)),
            ('item', ref_name(e.get('item'), lang)),
            ('game_id', game_id(e.get('game_id'))),
        ]
    else:
        zone = e.get('zone')
        group = e.get('group')
        parent = e.get('parent')
        rows = [
            ('zone', ref_name(zone, lang) if isinstance(zone, dict) else plain(zone, 60)),
            ('path', ref_name(e.get('path'), lang)),
            ('group', ref_name(group, lang) if isinstance(group, dict) else plain(group, 60)),
            ('quest', ref_name(e.get('quest'), lang)),
            ('spell', ref_name(e.get('spell'), lang)),
            ('points', fmt_number(e.get('points') if e.get('points') is not None else e.get('xp'))),
            ('tier', fmt_number(e.get('tier'))),
            ('needed', fmt_number(e.get('needed'))),
            ('goals', plain(e.get('goals'), 60)),
            ('quality', QUALITY_NAMES[lang][e['quality'] - 1]
             if kind == 'contracts' and isinstance(e.get('quality'), int) and 1 <= e['quality'] <= 7 else ''),
            ('faction', faction_word(e, L)),
            ('parent', ref_name(parent, lang) if isinstance(parent, dict) else plain(parent, 60)),
            ('required', fmt_number(e.get('num_required')) if (dc_number(e.get('num_required')) or 0) > 1 else ''),
            ('volume', plain(e.get('volume_name'), 60)),
            ('price', money(e.get('cost'), e.get('currency_id'), lang)),
            ('game_id', game_id(e.get('game_id'))),
        ]
    return [(k, v) for k, v in rows if v and v != '0']


# Extra texts shown as their own field (the main description is the embed's description).
EXTRA_TEXTS = (('done_text', 'completion'), ('unlock_text', 'unlock'), ('format', 'shown_as'),
               ('description_done', 'done'))
# The lists of related entries, in Datacube's order.
RELATIONS = ('drops', 'vendors', 'quests', 'craftedBy', 'containedIn', 'contains', 'challenges', 'factionRewards',
             'episodes', 'salvage', 'salvagedFrom', 'usedIn', 'effects', 'sells', 'spells', 'starts', 'finishes',
             'questTarget', 'events', 'missions', 'objectives', 'rewardItems', 'rewardCurrencies', 'rewardRep',
             'givers', 'finishers', 'targets', 'zones', 'rewards', 'creatures', 'materials', 'items', 'titles',
             'achievements', 'buys', 'costs')
EMBED_BUDGET = 5600          # Discord allows 6000 characters in an embed


def build_embed(kind, entry, lang, also=()):
    """One embed for a Datacube entry: every fact Datacube shows for its kind (inline fields), its texts, its stats,
    the related entries (a few names each), and other matches. Fields stop before Discord's limits."""
    L = LABELS[lang]
    ident = entry.get('id')
    title = plain(loc(entry, lang), 250) or kind
    embed = {'title': title, 'color': DATACUBE_COLOR, 'footer': {'text': L['footer']}}
    if isinstance(ident, int) and not isinstance(ident, bool) and kind in DATACUBE_ALL_TYPES:
        embed['url'] = datacube_link(kind, ident)
    q = entry.get('quality')
    if kind == 'items' and isinstance(q, int) and 1 <= q <= 7:
        embed['color'] = QUALITY_COLORS[q]
    desc = entry_text(entry, lang, 1500 if kind == 'datacubes' else 600)
    if desc:
        embed['description'] = desc
    fields = []
    size = len(title) + len(desc) + len(L['footer'])

    def add(name, value, inline=True):
        nonlocal size
        value = value.strip() if isinstance(value, str) else ''
        if not value or len(fields) >= 25:
            return
        value = value[:1000]
        if size + len(name) + len(value) > EMBED_BUDGET:
            return
        size += len(name) + len(value)
        fields.append({'name': name, 'value': value, 'inline': inline})

    for key, value in info_rows(kind, entry, lang):
        add(tr(key, lang), value)
    stats = []
    for a in entry.get('attrs') or []:
        v = dc_number(a.get('v')) if isinstance(a, dict) else None
        n = plain(loc(a, lang), 40)
        if n and v is not None:
            stats.append(f'{n} {fmt_number(round(v) if abs(v) >= 10 else round(v, 1))}')
    add(tr('stats', lang), '\n'.join(stats[:12]), inline=False)
    for key, label in EXTRA_TEXTS:
        add(tr(label, lang), plain(entry.get(key), 300), inline=False)
    for key in RELATIONS:
        items = entry.get(key)
        if key == 'zones' and kind == 'creatures' or not isinstance(items, list):
            continue
        if key == 'objectives':
            value = '\n'.join(f'• {o}' for o in (ref_name(o, lang, 160) for o in items[:4]) if o)
        else:
            value = ref_list(items, lang, 6, L['more'])
        label = 'quests_in' if key == 'quests' and kind != 'items' else key
        add(tr(label, lang), value, inline=False)
    if also:
        add(L['also'], '\n'.join(f'[{plain(name, 60)}]({datacube_link(k, i)})' for k, i, name in also[:4]),
            inline=False)
    if fields:
        embed['fields'] = fields
    return embed


class Datacube:
    """A small, polite client of Datacube's API: cached for ten minutes, a budget of requests per minute, and a
    pause after any failure so an outage costs the bot nothing. Thread safe."""

    def __init__(self, http, clock):
        self.http = http
        self.clock = clock
        self.cache = collections.OrderedDict()
        self.budget = RateLimiter(DATACUBE_BUDGET, DATACUBE_BUDGET, clock)
        self.paused_until = 0.0
        self.lock = threading.Lock()

    def get(self, path, params=None):
        url = DATACUBE_API + path + ('?' + urllib.parse.urlencode(params) if params else '')
        now = self.clock()
        with self.lock:
            hit = self.cache.get(url)
            if hit and now - hit[0] < DATACUBE_CACHE_SECONDS:
                self.cache.move_to_end(url)
                if hit[1] is None:
                    raise DatacubeError('missing')
                return hit[1]
            if now < self.paused_until:
                raise DatacubeError('down')
            if not self.budget.allow('datacube'):
                raise DatacubeError('busy')
        try:
            status, _h, body = self.http('GET', url, {'User-Agent': DATACUBE_USER_AGENT, 'Accept': 'application/json'},
                                         None, DATACUBE_TIMEOUT)
        except (OSError, ValueError, urllib.error.URLError):
            self._pause()
            raise DatacubeError('down')
        if status in (400, 404):
            self._store(url, None)
            raise DatacubeError('missing')
        if status == 429:
            self._pause()
            raise DatacubeError('busy')
        try:
            data = json.loads(body)['data'] if status == 200 and len(body) <= MAX_HEALTH_BYTES else None
        except (ValueError, KeyError, TypeError):
            data = None
        if not isinstance(data, dict):
            self._pause()
            raise DatacubeError('down')
        self._store(url, data)
        return data

    def _pause(self):
        with self.lock:
            self.paused_until = self.clock() + DATACUBE_BREAKER_SECONDS

    def _store(self, url, data):
        with self.lock:
            self.cache[url] = (self.clock(), data)
            self.cache.move_to_end(url)
            while len(self.cache) > DATACUBE_CACHE_MAX:
                self.cache.popitem(last=False)

    def search(self, query, kind=None, limit=5):
        params = {'q': query, 'limit': limit}
        if kind in DATACUBE_TYPES:
            params['type'] = kind
        rows = self.get('/search', params).get('results')
        out = []
        for r in rows if isinstance(rows, list) else []:
            if isinstance(r, dict) and r.get('type') in DATACUBE_ALL_TYPES and isinstance(r.get('id'), int) \
                    and not isinstance(r.get('id'), bool) and 0 <= r['id'] < 10 ** 9:
                out.append(r)
        return out

    def entry(self, kind, ident):
        if kind not in DATACUBE_ALL_TYPES:
            raise DatacubeError('missing')
        return self.get(f'/{kind}/{int(ident)}')


def option_values(data):
    """The string options of a command (query, type, language) as a dict; anything else is ignored."""
    out = {}
    for o in data.get('options') or []:
        if isinstance(o, dict) and o.get('name') in ('query', 'type', 'language') and isinstance(o.get('value'), str):
            out[o['name']] = o['value']
    return out


DATACUBE_COMMAND = {
    'name': 'datacube', 'type': 1,
    'description': 'Look up an item, quest, creature or spell in the Datacube WildStar database.',
    'options': [
        {'type': 3, 'name': 'query', 'description': 'What to look up', 'required': True, 'autocomplete': True,
         'min_length': 2, 'max_length': 100},
        {'type': 3, 'name': 'type', 'description': 'Only this kind of entry (default: any)', 'required': False,
         'choices': [{'name': t.capitalize(), 'value': t} for t in DATACUBE_TYPES]},
        {'type': 3, 'name': 'language', 'description': 'Reply language (default: English)', 'required': False,
         'choices': [{'name': n, 'value': c} for c, n in LANGUAGES.items()]},
        PUBLIC_OPTION,
    ],
}


def wants_public(data):
    """True when the command's `public` option is set (a boolean option, type 5)."""
    return any(isinstance(o, dict) and o.get('name') == 'public' and o.get('value') is True
               for o in data.get('options') or [])


def share_button(custom_id, lang='en'):
    """The components of a private answer: one grey "Post in channel" button."""
    return [{'type': 1, 'components': [{'type': 2, 'style': 2, 'label': SHARE_LABELS[lang], 'custom_id': custom_id}]}]


def custom_id(d):
    """The custom_id of a button press (interaction type 3, component type 2), or ''."""
    if not isinstance(d, dict):
        return ''
    data = d.get('data') if isinstance(d.get('data'), dict) else {}
    cid = data.get('custom_id')
    return cid if d.get('type') == 3 and data.get('component_type') == 2 and isinstance(cid, str) else ''


class RateLimiter:
    def __init__(self, user_limit, global_limit, clock):
        self.user_limit, self.global_limit, self.clock = user_limit, global_limit, clock
        self.users = {}
        self.all = collections.deque()

    @staticmethod
    def _prune(q, window, now):
        while q and q[0] <= now - window:
            q.popleft()

    def allow(self, user, cost=1):
        """`cost` counts against the user's limit (a /records is 2); the global limit counts attempts."""
        now = self.clock()
        self._prune(self.all, self.global_limit[1], now)
        if len(self.all) >= self.global_limit[0]:
            return False
        if len(self.users) > 10000:
            self.users = {u: q for u, q in self.users.items() if q and q[-1] > now - self.user_limit[1]}
        q = self.users.setdefault(user, collections.deque())
        self._prune(q, self.user_limit[1], now)
        if len(q) + cost > self.user_limit[0]:
            return False
        q.extend([now] * cost)
        self.all.append(now)
        return True


class Bot:
    """Decides whether an interaction is answered and answers it. `handle` returns the command answered, 'limited',
    or None when the interaction was ignored."""

    def __init__(self, cfg, http, clock=time.monotonic, verbose=False):
        self.cfg = cfg
        self.rest = http
        self.health_http = urllib_http
        self.datacube = Datacube(urllib_http, clock)
        self.dc_lock = threading.Lock()
        self.dc_counts = collections.Counter()
        self.dc_limiter = RateLimiter(cfg.user_limit, cfg.global_limit, clock)
        self.ac_limiter = RateLimiter(AUTOCOMPLETE_USER, AUTOCOMPLETE_GLOBAL, clock)
        self.admin_http = urllib_http
        self.clock = clock
        self.verbose = verbose
        self.application_id = None
        self.owner_id = None
        self.owner_tried = None
        self.limiter = RateLimiter(cfg.user_limit, cfg.global_limit, clock)
        self.cache = {}
        self.records = Records(cfg.records_psql, records_connection(cfg), clock)
        self.counts = collections.Counter()
        self.lock = threading.Lock()

    def set_application_id(self, app_id):
        self.application_id = app_id

    def snapshot(self, base_url):
        """(summary or None, came from the cache)."""
        hit = self.cache.get(base_url)
        if hit and self.clock() - hit[0] < CACHE_SECONDS:
            return hit[1], True
        snap = fetch_health(self.health_http, base_url)
        self.cache[base_url] = (self.clock(), snap)
        return snap, False

    def names(self, base_url):
        """The online character names of one instance (fetch_names), kept CACHE_SECONDS like the report."""
        key = base_url + '#names'
        hit = self.cache.get(key)
        if hit and self.clock() - hit[0] < CACHE_SECONDS:
            return hit[1]
        names = fetch_names(self.health_http, base_url)
        self.cache[key] = (self.clock(), names)
        return names

    def _cached(self, base_url):
        hit = self.cache.get(base_url)
        return bool(hit) and self.clock() - hit[0] < CACHE_SECONDS

    def envelope(self, d):
        """(command data, user id) when `d` is an interaction of this application in the configured guild with a
        well-formed id, token and member; otherwise None."""
        if not isinstance(d, dict) or d.get('type') not in (2, 3, 4):
            return None
        if d.get('guild_id') != self.cfg.guild_id:
            return None
        if self.application_id is not None and d.get('application_id') != self.application_id:
            return None
        if not SNOWFLAKE.fullmatch(str(d.get('id', ''))) or not ITOKEN.fullmatch(str(d.get('token', ''))):
            return None
        data = d.get('data') if isinstance(d.get('data'), dict) else {}
        if data.get('type', 1) != 1:
            return None
        user = ((d.get('member') or {}).get('user') or {}).get('id')
        if not isinstance(user, str) or not SNOWFLAKE.fullmatch(user):
            return None
        return data, user

    def accepts(self, d):
        """(command, user, public) for one of this bot's commands, or for a press of the "Post in channel" button
        under a private answer (which answers that command again, publicly); otherwise None."""
        env = self.envelope(d)
        if env is None:
            return None
        data, user = env
        if d.get('type') == 3:
            m = SHARE_ID.fullmatch(custom_id(d))
            return (m.group(1), user, True) if m and m.group(1) in self.command_names() else None
        if d.get('type') != 2 or data.get('name') not in self.command_names():
            return None
        return data['name'], user, wants_public(data)

    @staticmethod
    def is_datacube(d):
        """True for the /datacube command and its autocomplete; those are answered by `handle_datacube` on their
        own worker, so a slow health check never delays them."""
        data = d.get('data') if isinstance(d, dict) else None
        if custom_id(d).startswith('share:datacube:'):
            return True
        return isinstance(data, dict) and data.get('name') == 'datacube' and d.get('type') in (2, 4)

    def command_names(self):
        return set(COMMANDS) | (set(GM_COMMANDS) if self.cfg.admin_api_token else set())

    def guild_owner(self):
        """The guild's owner id, fetched once (GET /guilds/{id}) and kept. A failed fetch is retried at most every
        10 minutes; until it succeeds the owner is matched by the explicit lists only (fail closed)."""
        if self.owner_id:
            return self.owner_id
        now = self.clock()
        if self.owner_tried is not None and now - self.owner_tried < OWNER_RETRY_SECONDS:
            return None
        self.owner_tried = now
        try:
            status, body = rest_call(self.rest, 'GET', f'{API}/guilds/{self.cfg.guild_id}', token=self.cfg.token,
                                     timeout=2)
        except (OSError, urllib.error.URLError) as e:
            LOG.warning('guild owner lookup failed (%s); the explicit lists only', type(e).__name__)
            return None
        owner = body.get('owner_id') if isinstance(body, dict) else None
        if status != 200 or not isinstance(owner, str) or not SNOWFLAKE.fullmatch(owner):
            LOG.warning('guild owner lookup failed (HTTP %d); the explicit lists only', status)
            return None
        self.owner_id = owner
        return owner

    def authorized(self, d, user):
        """The bot's own check, whatever Discord's command permissions say: a role in DISCORD_ALLOWED_ROLE_IDS
        (from the interaction's member.roles), a user in DISCORD_ADMIN_USER_IDS, or the guild owner. Nobody when
        neither list is set."""
        cfg = self.cfg
        if not cfg.allowed_role_ids and not cfg.admin_user_ids:
            return False
        if user in cfg.admin_user_ids:
            return True
        roles = (d.get('member') or {}).get('roles')
        if isinstance(roles, list) and any(isinstance(r, str) and r in cfg.allowed_role_ids for r in roles):
            return True
        owner = self.guild_owner()
        return owner is not None and user == owner

    def handle(self, d):
        if self.is_datacube(d):
            return self.handle_datacube(d)
        with self.lock:
            accepted = self.accepts(d)
            if accepted is None:
                self.counts['ignored'] += 1
                return None
            name, user, public = accepted
            private = {} if public else {'flags': 64}
            callback = f"{API}/interactions/{d['id']}/{d['token']}/callback"
            if not self.limiter.allow(user, COMMAND_COST.get(name, 1)):   # denied attempts count too
                self.counts['limited'] += 1
                self._post(callback, {'type': 4, 'data': {'content': TOO_MANY, 'flags': 64,
                                                          'allowed_mentions': {'parse': []}}})
                return 'limited'
            if name in GM_COMMANDS:
                if d.get('type') != 2:
                    return None
                return self.handle_gm(d, name, user, callback)
            if not self.authorized(d, user):
                self.counts['denied'] += 1
                if self.verbose:
                    LOG.info('denied user id %s', user)
                self._post(callback, {'type': 4, 'data': {'content': DENIED, 'flags': 64,
                                                          'allowed_mentions': {'parse': []}}})
                return 'denied'
            if name == 'records':
                deferred = True                                # the queries may take more than Discord's 3 s
                self._post(callback, dict({'type': 5}, **({'data': private} if private else {})))
                text = self.records.text()
            else:
                urls = [self.cfg.health_url] + ([self.cfg.ptr_health_url] if self.cfg.ptr_health_url else [])
                keys = urls + ([u + '#names' for u in urls] if name == 'player-details' else [])
                deferred = not all(self._cached(u) for u in keys)
                if deferred:
                    self._post(callback, dict({'type': 5}, **({'data': private} if private else {})))
                live, _ = self.snapshot(self.cfg.health_url)
                ptr = self.snapshot(self.cfg.ptr_health_url)[0] if self.cfg.ptr_health_url else None
                ptr_on = bool(self.cfg.ptr_health_url)
                if name == 'status':
                    text = status_text(live, ptr, ptr_on)
                elif name == 'player-count':
                    text = players_text(live, ptr, ptr_on)
                else:
                    text = player_details_text(live, ptr, ptr_on, self.names(self.cfg.health_url),
                                               self.names(self.cfg.ptr_health_url) if ptr_on else None)
            data = {'content': text, 'allowed_mentions': {'parse': []}}
            if not public:
                data['components'] = share_button(f'share:{name}')
            if deferred:
                app = self.application_id or d.get('application_id')
                if not SNOWFLAKE.fullmatch(str(app or '')):
                    self.counts['errors'] += 1
                    return name
                self._call('PATCH', f"{API}/webhooks/{app}/{d['token']}/messages/@original", data)
            else:
                self._post(callback, {'type': 4, 'data': dict(data, **private)})
            self.counts[name] += 1
            return name

    def handle_gm(self, d, name, user, callback):
        """/rescue and /restore: only DISCORD_GM_USER_IDS (no role, not the guild owner by default), ephemeral
        answers built from the admin API's answer and fixed words, never the caller's text."""
        if user not in self.cfg.gm_user_ids:
            self.counts['denied'] += 1
            if self.verbose:
                LOG.info('denied user id %s', user)
            self._post(callback, {'type': 4, 'data': {'content': DENIED, 'flags': 64,
                                                      'allowed_mentions': {'parse': []}}})
            return 'denied'
        app = self.application_id or d.get('application_id')
        self._post(callback, {'type': 5, 'data': {'flags': 64}})       # the admin API may take a few seconds
        text = gm_answer(self.admin_http, self.cfg, name, (d.get('data') or {}).get('options'))
        if SNOWFLAKE.fullmatch(str(app or '')):
            self._call('PATCH', f"{API}/webhooks/{app}/{d['token']}/messages/@original",
                       {'content': text, 'allowed_mentions': {'parse': []}})
        else:
            self.counts['errors'] += 1
        self.counts[name] += 1
        LOG.info('%s answered', name)
        return name

    def handle_datacube(self, d):
        """Answer /datacube (type 2), its autocomplete (type 4) or the "Post in channel" button under a private card
        (type 3, which posts that entry's card publicly). Open to every member of the guild, rate limited per user
        and in all. Private unless `public` is set. Returns 'datacube', 'autocomplete', 'limited' or None."""
        env = self.envelope(d)
        if env is None:
            self.dc_count('ignored')
            return None
        data, user = env
        opts = option_values(data)
        lang = opts.get('language') if opts.get('language') in LANGUAGES else 'en'
        kind = opts.get('type') if opts.get('type') in DATACUBE_TYPES else None
        query = clean_query(opts.get('query'))
        public = wants_public(data)
        if d['type'] == 3:                # the share button: its custom_id names the entry and the language
            m = DC_SHARE_ID.fullmatch(custom_id(d))
            if not m or m.group(1) not in DATACUBE_ALL_TYPES:
                self.dc_count('ignored')
                return None
            query, lang, public = f'{m.group(1)}:{m.group(2)}', m.group(3), True
        callback = f"{API}/interactions/{d['id']}/{d['token']}/callback"
        if d['type'] == 4:
            return self._suggest(callback, user, query, lang, kind)
        with self.dc_lock:
            allowed = self.dc_limiter.allow(user)
        if not allowed:
            self.dc_count('limited')
            self._post(callback, {'type': 4, 'data': {'content': TOO_MANY, 'flags': 64,
                                                      'allowed_mentions': {'parse': []}}})
            return 'limited'
        app = self.application_id or d.get('application_id')
        if not SNOWFLAKE.fullmatch(str(app or '')):
            self.dc_count('errors')
            return 'datacube'
        self._post(callback, {'type': 5} if public else {'type': 5, 'data': {'flags': 64}})
        L = LABELS[lang]
        payload = {'allowed_mentions': {'parse': []}}
        try:
            ref = REFERENCE.fullmatch(query)
            also = []
            if ref and ref.group(1) in DATACUBE_ALL_TYPES:
                found = (ref.group(1), int(ref.group(2)))
            else:
                rows = self.datacube.search(query, kind) if len(query) >= 2 else []
                if not rows:
                    raise DatacubeError('missing')
                found = (rows[0]['type'], rows[0]['id'])
                also = [(r['type'], r['id'], loc(r, lang, row=True)) for r in rows[1:5]]
            entry = self.datacube.entry(*found)
            if ref:                       # a picked suggestion: list other entries of the same name
                also = self._same_name(entry, found, lang)
            payload['embeds'] = [build_embed(found[0], entry, lang, also)]
            if not public:
                payload['components'] = share_button(f'share:datacube:{found[0]}:{found[1]}:{lang}', lang)
        except DatacubeError as e:
            self.dc_count(e.kind)
            payload['content'] = L['none'] if e.kind == 'missing' else L['busy'] if e.kind == 'busy' else L['down']
        self._call('PATCH', f"{API}/webhooks/{app}/{d['token']}/messages/@original", payload)
        self.dc_count('datacube')
        return 'datacube'

    def _same_name(self, entry, found, lang):
        """Up to four other entries whose name matches this one's (another creature called the same, the item a
        schematic makes, ...). Best effort: a failure leaves the list empty."""
        name = clean_query(entry.get('n'))
        if len(name) < 2:
            return []
        try:
            rows = self.datacube.search(name, None, 5)
        except DatacubeError:
            return []
        return [(r['type'], r['id'], loc(r, lang, row=True)) for r in rows
                if (r['type'], r['id']) != tuple(found)][:4]

    def _suggest(self, callback, user, query, lang, kind):
        """The autocomplete choices for what is being typed: up to 10 `type:id` values named in the reply language.
        Any failure answers with no choices; the member can still submit what they typed."""
        with self.dc_lock:
            allowed = self.ac_limiter.allow(user)
        choices = []
        if allowed and len(query) >= 2:
            try:
                for r in self.datacube.search(query, kind, 10):
                    name = choice_text(loc(r, lang, row=True), 80)
                    if name:
                        choices.append({'name': f"{name} ({r['type']})"[:100], 'value': f"{r['type']}:{r['id']}"})
            except DatacubeError:
                pass
        self._post(callback, {'type': 8, 'data': {'choices': choices[:25]}})
        self.dc_count('autocomplete')
        return 'autocomplete'

    def dc_count(self, key):
        with self.dc_lock:
            self.dc_counts[key] += 1

    def _post(self, url, payload):
        self._call('POST', url, payload)

    def _call(self, method, url, payload):
        try:
            status, _ = rest_call(self.rest, method, url, payload=payload)
        except (OSError, urllib.error.URLError) as e:
            self.counts['errors'] += 1
            LOG.warning('answer failed (%s)', type(e).__name__)
            return
        if status >= 300:
            self.counts['errors'] += 1
            LOG.warning('answer refused by Discord (HTTP %d)', status)

    def log_counts(self):
        with self.lock:
            c = dict(self.counts)
            self.counts.clear()
        with self.dc_lock:
            dc = dict(self.dc_counts)
            self.dc_counts.clear()
        LOG.info('answered status %d, player-count %d, player-details %d, records %d, rescue %d, restore %d; denied %d, '
                 'limited %d, ignored %d, errors %d', c.get('status', 0), c.get('player-count', 0),
                 c.get('player-details', 0), c.get('records', 0),
                 c.get('rescue', 0), c.get('restore', 0), c.get('denied', 0), c.get('limited', 0),
                 c.get('ignored', 0), c.get('errors', 0))
        LOG.info('datacube: answered %d, suggestions %d; no match %d, busy %d, down %d, limited %d, ignored %d, errors %d',
                 dc.get('datacube', 0), dc.get('autocomplete', 0), dc.get('missing', 0), dc.get('busy', 0),
                 dc.get('down', 0), dc.get('limited', 0), dc.get('ignored', 0), dc.get('errors', 0))


class Worker:
    """Answers interactions off the gateway thread, so a slow health check never delays a heartbeat."""

    def __init__(self, bot, size=50):
        self.bot = bot
        self.queue = queue.Queue(size)
        self.thread = threading.Thread(target=self._loop, name='answers', daemon=True)

    def start(self):
        self.thread.start()

    def submit(self, d):
        try:
            self.queue.put_nowait(d)
        except queue.Full:
            self.bot.counts['dropped'] += 1

    def stop(self):
        if self.thread.is_alive():
            self.queue.put(None)
            self.thread.join(15)

    def _loop(self):
        while True:
            d = self.queue.get()
            if d is None:
                return
            try:
                self.bot.handle(d)
            except Exception as e:  # one bad interaction must not end the bot
                self.bot.counts['errors'] += 1
                LOG.warning('answer failed (%s)', type(e).__name__)


# -- commands --------------------------------------------------------------------------------------------------

def register(cfg, http):
    """Create (or replace) the guild's commands of this application with exactly /status, /player-count,
    /player-details, /records, /datacube and, with an admin API token, /rescue and /restore (the PUT replaces the
    whole list)."""
    status, me = rest_call(http, 'GET', f'{API}/applications/@me', token=cfg.token)
    if status != 200 or not isinstance(me, dict) or not SNOWFLAKE.fullmatch(str(me.get('id', ''))):
        raise GatewayError(f'GET /applications/@me answered {status}; check the token')
    # default_member_permissions "0" hides them from everyone but administrators until the owner allows a role in
    # Server Settings > Integrations. A convenience only: the bot's own check (Bot.authorized) is the authority.
    commands = [{'name': n, 'description': text, 'type': 1, 'default_member_permissions': '0',
                 'options': [PUBLIC_OPTION]} for n, text in COMMANDS.items()]
    if cfg.admin_api_token:
        commands += [dict(spec, name=n, type=1, default_member_permissions='0') for n, spec in GM_COMMANDS.items()]
    commands.append(DATACUBE_COMMAND)      # open to everyone: no default_member_permissions, the bot checks nothing
    status, body = rest_call(http, 'PUT', f"{API}/applications/{me['id']}/guilds/{cfg.guild_id}/commands",
                             token=cfg.token, payload=commands)
    if status != 200:
        raise GatewayError(f'registering the commands answered {status} (is the bot in the guild with the '
                           'applications.commands scope?)')
    print(f'registered {len(commands)} commands in the guild: ' + ', '.join('/' + c['name'] for c in commands))


def check(cfg, http=urllib_http):
    live = fetch_health(http, cfg.health_url)
    ptr = fetch_health(http, cfg.ptr_health_url) if cfg.ptr_health_url else None
    print('/status:\n' + status_text(live, ptr, bool(cfg.ptr_health_url)))
    print('\n/player-count:\n' + players_text(live, ptr, bool(cfg.ptr_health_url)))
    print('\n/player-details:\n' + player_details_text(
        live, ptr, bool(cfg.ptr_health_url), fetch_names(http, cfg.health_url),
        fetch_names(http, cfg.ptr_health_url) if cfg.ptr_health_url else None))
    print('\n/records:\n' + Records(cfg.records_psql, records_connection(cfg), time.monotonic).text())


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--env-file', default=None, help=f'default: $CREDENTIALS_DIRECTORY/{ENV_NAME}, else {DEFAULT_ENV}')
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument('--register', action='store_true', help='create the three slash commands in the guild, then exit')
    mode.add_argument('--check', action='store_true', help='print the answers (health API, /records when configured); no Discord')
    ap.add_argument('--counts-every', type=int, default=3600, help='seconds between count lines in the log')
    ap.add_argument('--verbose', action='store_true', help='also log the Discord user id of each denied attempt')
    args = ap.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format='%(levelname)s %(message)s', stream=sys.stderr)
    try:
        cfg = load_config(args.env_file or default_env_file())
    except ConfigError as e:
        print(f'error: {e}', file=sys.stderr)
        return 2
    redact = TokenFilter([cfg.token])
    for h in logging.getLogger().handlers:
        h.addFilter(redact)
    if args.check:
        check(cfg)
        return 0
    if args.register:
        try:
            register(cfg, urllib_http)
        except GatewayError as e:
            print(f'error: {e}', file=sys.stderr)
            return 2
        return 0

    log_access(cfg)
    bot = Bot(cfg, urllib_http, verbose=args.verbose)
    if cfg.allowed_role_ids or cfg.admin_user_ids:
        bot.guild_owner()
    worker = Worker(bot)
    worker.start()
    dc_worker = Worker(bot)        # /datacube and its autocomplete on their own thread
    dc_worker.start()
    gw = Gateway(cfg, urllib_http, lambda d: (dc_worker if bot.is_datacube(d) else worker).submit(d),
                 on_ready=bot.set_application_id)

    def on_signal(signum, frame):
        gw.stop()
    signal.signal(signal.SIGTERM, on_signal)
    signal.signal(signal.SIGINT, on_signal)

    def counts():
        while not gw._stop.wait(max(args.counts_every, 60)):
            bot.log_counts()
    threading.Thread(target=counts, name='counts', daemon=True).start()
    try:
        gw.run()
    except FatalGateway as e:
        LOG.error('%s', e)
        return 2
    finally:
        worker.stop()
        dc_worker.stop()
        bot.log_counts()
    return 0


if __name__ == '__main__':
    sys.exit(main())
