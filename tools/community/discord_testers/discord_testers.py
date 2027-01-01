#!/usr/bin/env python3
"""Make the holders of a Discord role testers on the PTR, and only them; and keep the Linked role on the members
whose Discord account is linked to a live Bezgelor account. README.md in this folder is the runbook.

    python3 discord_testers.py                      # dry run: print what would change
    python3 discord_testers.py --apply              # make the changes
    python3 discord_testers.py --apply --verbose    # also print the Discord ids of members with no linked account

Discord side: the members of one guild holding one role, read with a bot token over the REST API
(GET /guilds/{guild}/members, paged; needs the Server Members intent; read-only, no gateway).

Bezgelor side: an account is matched by the Discord account linked on the portal (`accounts.discord_id`). A
matched account gets one dedicated role (BEZGELOR_TESTER_ROLE, default "PTR Tester") assigned for the PTR realm
only (`account_roles.realm_id` = BEZGELOR_PTR_REALM_ID), so it never counts on production. The sync's own
assignments are those with no assigner (`assigned_by` nil) and that realm: it never removes any other, never
touches any other role, and never revokes from the owner's account or from staff. Changes go through
`bezgelor-release --instance <instance> eval` with the functions the portal's user page uses
(`BezgelorDb.Authorization.assign_role/4`, `remove_role/2`, `log_action/6`), so each one is in the audit log
under the owner's account.

Refuses (exit 1, nothing changed) when more than --max-changes accounts would change (default 25; --force-large
overrides), when Discord shows nobody with the role while accounts hold the sync's assignment (an outage or a
permission error looks like that), when the role is missing or holds a staff permission, or when the PTR realm is
the instance's own realm. Exit 2 on a configuration, Discord or eval error. Standard library only.

The Linked role (DISCORD_LINKED_ROLE_ID set; issue #2048): a guild member gets it when their Discord id is linked
(`accounts.discord_id`) to an account that is not closed, not permanently banned, and has the badge shown
(`accounts.discord_badge_hidden` false); every other member holding it loses it. The accounts are read with the
same eval; the role is changed on Discord (PUT and DELETE /guilds/{guild}/members/{user}/roles/{role}, which need
Manage Roles and the bot's role above Linked). Its own refusals: more than --max-changes changes, nobody on Discord
holding the role while more than one member would get it (a wrong role id, or the first run: --force-large), and
no qualifying account while members hold it (a database read problem). Either job's refusal leaves the other.
"""
import argparse
import json
import os
import re
import shlex
import stat
import subprocess
import sys
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field

API = 'https://discord.com/api/v10'
PAGE = 1000
MAX_RETRIES = 5
USER_AGENT = 'DiscordBot (https://github.com/Bezgelor/bezgelor, 1.0) bezgelor-discord-testers'
DEFAULT_ENV = os.path.expanduser('~/.config/bezgelor/discord-testers.env')
DEFAULT_ROLE = 'PTR Tester'
AUDIT_REASON = 'Bezgelor linked account sync'
MARK = 'DISCORD_TESTERS_JSON '


class ConfigError(Exception):
    pass


class DiscordError(Exception):
    pass


class StoreError(Exception):
    pass


# -- configuration ---------------------------------------------------------------------------------------------

@dataclass
class Config:
    token: str = field(repr=False)
    guild_id: str
    discord_role_id: str
    ptr_realm_id: int
    owner_account_id: int
    role_name: str = DEFAULT_ROLE
    instance: str = 'production'
    release_cmd: str = 'bezgelor-release'
    max_changes: int = 25
    linked_role_id: str = None


def check_role_name(name):
    """The role name goes into Elixir source as a string literal: letters, digits, spaces and ._- only."""
    if not re.fullmatch(r'[A-Za-z0-9 ._-]{1,100}', name or ''):
        raise ConfigError('BEZGELOR_TESTER_ROLE may hold only letters, digits, spaces and ._-')
    return name


def _snowflake(name, value):
    if not re.fullmatch(r'\d{1,20}', value or ''):
        raise ConfigError(f'{name} must be a Discord id (digits)')
    return value


def _int(name, value):
    if not re.fullmatch(r'\d{1,9}', value or ''):
        raise ConfigError(f'{name} must be a whole number')
    return int(value)


def read_env_file(path):
    try:
        st = os.stat(path)
    except OSError:
        raise ConfigError(f'no env file at {path} (README.md, "Token and ids")')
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
    instance = v.get('BEZGELOR_INSTANCE', 'production')
    if not re.fullmatch(r'[a-z0-9_-]{1,32}', instance):
        raise ConfigError('BEZGELOR_INSTANCE must be an instance name')
    return Config(
        token=v['DISCORD_BOT_TOKEN'],
        guild_id=_snowflake('DISCORD_GUILD_ID', v.get('DISCORD_GUILD_ID')),
        discord_role_id=_snowflake('DISCORD_TESTER_ROLE_ID', v.get('DISCORD_TESTER_ROLE_ID')),
        ptr_realm_id=_int('BEZGELOR_PTR_REALM_ID', v.get('BEZGELOR_PTR_REALM_ID')),
        owner_account_id=_int('BEZGELOR_OWNER_ACCOUNT_ID', v.get('BEZGELOR_OWNER_ACCOUNT_ID')),
        role_name=check_role_name(v.get('BEZGELOR_TESTER_ROLE', DEFAULT_ROLE)),
        instance=instance,
        release_cmd=v.get('BEZGELOR_RELEASE_CMD', 'bezgelor-release'),
        max_changes=_int('MAX_CHANGES', v.get('MAX_CHANGES', '25')),
        linked_role_id=_linked_role(v),
    )


def _linked_role(v):
    """DISCORD_LINKED_ROLE_ID, or None when the Linked role is not kept. Never the tester role or @everyone."""
    value = v.get('DISCORD_LINKED_ROLE_ID')
    if not value:
        return None
    _snowflake('DISCORD_LINKED_ROLE_ID', value)
    if value in (v.get('DISCORD_TESTER_ROLE_ID'), v.get('DISCORD_GUILD_ID')):
        raise ConfigError('DISCORD_LINKED_ROLE_ID must be its own role, not the tester role or @everyone')
    return value


# -- Discord ---------------------------------------------------------------------------------------------------

def urllib_http(method, url, headers):
    """(status, headers, body) for one request; HTTP errors are returned, not raised. Never logs headers."""
    # A PUT or DELETE carries an empty body, so it is sent with Content-Length: 0.
    data = None if method == 'GET' else b''
    req = urllib.request.Request(url, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.status, dict(resp.headers), resp.read()
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers or {}), e.read() or b''
    except (urllib.error.URLError, OSError) as e:
        raise DiscordError(f'cannot reach Discord: {getattr(e, "reason", e)}') from None


class DiscordClient:
    def __init__(self, token, http=urllib_http, sleep=time.sleep):
        self._headers = {'Authorization': 'Bot ' + token, 'User-Agent': USER_AGENT}
        self._http = http
        self._sleep = sleep

    def _send(self, method, url, headers):
        """(status, body) after waiting out 429s; the caller judges the status."""
        for _ in range(MAX_RETRIES + 1):
            status, resp_headers, body = self._http(method, url, headers)
            if status == 429:
                self._sleep(_retry_after(resp_headers, body))
                continue
            if str(resp_headers.get('X-RateLimit-Remaining', '1')) == '0':
                self._sleep(float(resp_headers.get('X-RateLimit-Reset-After', '1')))
            return status, body
        raise DiscordError(f'Discord kept rate limiting after {MAX_RETRIES} retries')

    def _get(self, url):
        status, body = self._send('GET', url, self._headers)
        if status != 200:
            raise DiscordError(f'Discord answered {status} for the member list ({_message(body)}); '
                               'check the bot token, that the bot is in the guild and that the Server '
                               'Members intent is on')
        return json.loads(body)

    def members(self, guild_id):
        """{user id: set of role ids} for every member of the guild, over every page."""
        roles, after = {}, 0
        while True:
            page = self._get(f'{API}/guilds/{guild_id}/members?limit={PAGE}&after={after}')
            for m in page:
                roles[str(m['user']['id'])] = set(m.get('roles') or [])
            if len(page) < PAGE:
                return roles
            after = max(int(m['user']['id']) for m in page)

    def members_with_role(self, guild_id, role_id):
        """The user ids of the guild's members holding role_id, over every page."""
        return {uid for uid, roles in self.members(guild_id).items() if role_id in roles}

    def set_role(self, guild_id, user_id, role_id, present):
        """Add (PUT) or remove (DELETE) one role of one member; Discord answers 204."""
        method = 'PUT' if present else 'DELETE'
        url = f'{API}/guilds/{guild_id}/members/{int(user_id)}/roles/{int(role_id)}'
        headers = dict(self._headers, **{'X-Audit-Log-Reason': AUDIT_REASON})
        status, body = self._send(method, url, headers)
        if status != 204:
            raise DiscordError(f'Discord answered {status} to a role change ({_message(body)}); the bot needs '
                               'Manage Roles and its own role above the Linked role (README.md)')


def _retry_after(headers, body):
    try:
        return float(json.loads(body).get('retry_after'))
    except (ValueError, TypeError, AttributeError):
        return float(headers.get('Retry-After', '5'))


def _message(body):
    try:
        return str(json.loads(body).get('message', ''))[:120]
    except (ValueError, AttributeError):
        return ''


# -- Bezgelor --------------------------------------------------------------------------------------------------

_PRELUDE = ('Application.load(:bezgelor_db); Enum.each([:bezgelor_core, :bezgelor_realm, :bezgelor_world], '
            '&Application.load/1); import Ecto.Query; alias BezgelorDb.{Repo, Authorization}; '
            'alias BezgelorDb.Authorization.Registry; '
            'alias BezgelorDb.Schema.{Account, AccountRole, Role, RolePermission, Permission}; ')

_ROLE_KEYS = ('keys = if role, do: Repo.all(from p in Permission, join: rp in RolePermission, '
              'on: rp.permission_id == p.id, where: rp.role_id == ^role.id, select: p.key), else: []; '
              'staff = Registry.staff_keys(); ')

_SNAPSHOT = (
    'role = Repo.get_by(Role, name: {role}); ' + _ROLE_KEYS +
    'linked = Repo.all(from a in Account, where: not is_nil(a.discord_id) and is_nil(a.deleted_at), '
    'select: %{{id: a.id, discord_id: a.discord_id}}); '
    'holders = if role, do: Repo.all(from ar in AccountRole, where: ar.role_id == ^role.id, '
    'select: %{{account_id: ar.account_id, realm_id: ar.realm_id, assigned_by: ar.assigned_by}}), else: []; '
    'staff_ids = Repo.all(from ar in AccountRole, join: rp in RolePermission, on: rp.role_id == ar.role_id, '
    'join: p in Permission, on: p.id == rp.permission_id, where: p.key in ^staff, distinct: true, '
    'select: ar.account_id); '
    '%{{role: role && %{{id: role.id, name: role.name, protected: role.protected, '
    'staff_keys: Enum.filter(keys, &(&1 in staff))}}, linked: linked, holders: holders, staff_ids: staff_ids, '
    'realm_id: BezgelorCore.Realm.id(), label: BezgelorCore.Realm.label(), '
    'owner_exists: Repo.get(Account, {owner}) != nil}}'
)

# The accounts whose Discord user gets the Linked role (`linked`): linked, not closed, not permanently banned (a
# suspension with no end, as Accounts.check_suspension/1 reads it), and the badge not hidden by the player. The
# other linked accounts (`unqualified`) only name the account in the report when the role is taken away.
_LINKED_SNAPSHOT = (
    'banned = from s in BezgelorDb.Schema.AccountSuspension, where: is_nil(s.end_time), select: s.account_id; '
    'linked = Repo.all(from a in Account, where: not is_nil(a.discord_id) and is_nil(a.deleted_at) and '
    'a.discord_badge_hidden == false and a.id not in subquery(banned), '
    'select: %{id: a.id, discord_id: a.discord_id}); '
    'ids = Enum.map(linked, & &1.id); '
    'unqualified = Repo.all(from a in Account, where: not is_nil(a.discord_id) and a.id not in ^ids, '
    'select: %{id: a.id, discord_id: a.discord_id}); '
    '%{linked: linked, unqualified: unqualified}'
)

# One transaction. A grant is skipped when the account already holds the role in any form; a revoke happens only
# while the row is still the sync's own (no assigner, the PTR realm) and never for the owner's account.
_APPLY = (
    'Repo.transaction(fn -> role = Repo.get_by!(Role, name: {role}); ' + _ROLE_KEYS +
    'if Enum.any?(keys, &(&1 in staff)), do: Repo.rollback(:role_has_staff_permissions); '
    'owner = Repo.get!(Account, {owner}); '
    'info = %{{role_name: role.name, realm_id: {realm}, via: "discord_tester_sync"}}; '
    'granted = Enum.flat_map({grants}, fn id -> '
    'held = Repo.exists?(from ar in AccountRole, where: ar.account_id == ^id and ar.role_id == ^role.id); '
    'case {{held, Repo.get(Account, id)}} do {{false, %Account{{}} = a}} -> '
    '{{:ok, _}} = Authorization.assign_role(a, role, nil, realm_id: {realm}); '
    '{{:ok, _}} = Authorization.log_action(owner, "user.assign_role", "account", id, info); [id]; '
    '_ -> [] end end); '
    'revoked = Enum.flat_map({revokes}, fn id -> '
    'ours = Repo.all(from ar in AccountRole, where: ar.account_id == ^id and ar.role_id == ^role.id and '
    'is_nil(ar.assigned_by) and ar.realm_id == ^{realm}, lock: "FOR UPDATE", select: ar.account_id); '
    'if ours == [] or id == owner.id, do: [], else: ('
    '{{:ok, _}} = Authorization.remove_role(%Account{{id: id}}, role); '
    '{{:ok, _}} = Authorization.log_action(owner, "user.remove_role", "account", id, info); [id]) end); '
    '%{{granted: granted, revoked: revoked}} end)'
)


def _wrap(body):
    return (_PRELUDE + '{:ok, out, _} = Ecto.Migrator.with_repo(Repo, fn _ -> ' + body + ' end); '
            'out = case out do {:ok, m} -> m; {:error, e} -> %{error: inspect(e)}; m -> m end; '
            f'IO.puts({json.dumps(MARK)} <> Jason.encode!(out))')


def _ids(ids):
    return '[' + ', '.join(str(int(i)) for i in ids) + ']'


class ReleaseStore:
    """The production database, through `bezgelor-release --instance <i> eval` (never `remote`)."""

    def __init__(self, cfg, run=subprocess.run):
        self.cfg = cfg
        self._run = run

    def _eval(self, code):
        argv = shlex.split(self.cfg.release_cmd) + ['--instance', self.cfg.instance, 'eval', code]
        r = self._run(argv, capture_output=True, text=True, timeout=300, stdin=subprocess.DEVNULL)
        for line in (r.stdout or '').splitlines():
            if line.startswith(MARK):
                out = json.loads(line[len(MARK):])
                if isinstance(out, dict) and 'error' in out:
                    raise StoreError(f'eval refused: {out["error"]}')
                return out
        tail = ((r.stderr or '') + (r.stdout or '')).strip().splitlines()[-5:]
        raise StoreError(f'eval exited {r.returncode} without a result: ' + ' | '.join(tail))

    def snapshot(self):
        role = json.dumps(check_role_name(self.cfg.role_name))
        return self._eval(_wrap(_SNAPSHOT.format(role=role, owner=int(self.cfg.owner_account_id))))

    def linked_snapshot(self):
        return self._eval(_wrap(_LINKED_SNAPSHOT))

    def apply(self, grants, revokes):
        role = json.dumps(check_role_name(self.cfg.role_name))
        return self._eval(_wrap(_APPLY.format(role=role, owner=int(self.cfg.owner_account_id),
                                              realm=int(self.cfg.ptr_realm_id), grants=_ids(grants),
                                              revokes=_ids(revokes))))


# -- the plan --------------------------------------------------------------------------------------------------

@dataclass
class Plan:
    grants: list
    revokes: list
    kept_protected: list
    by_hand: int
    linked_members: int
    unlinked: list
    ours: int


def make_plan(snap, member_ids, cfg):
    linked = {}
    for a in snap['linked']:
        linked.setdefault(str(a['discord_id']), []).append(int(a['id']))
    desired = {acc for d in member_ids for acc in linked.get(d, [])}
    holders = {int(h['account_id']) for h in snap['holders']}
    ours = {int(h['account_id']) for h in snap['holders']
            if h['assigned_by'] is None and h['realm_id'] == cfg.ptr_realm_id}
    protected = set(map(int, snap['staff_ids'])) | {cfg.owner_account_id}
    leaving = ours - desired
    return Plan(
        grants=sorted(desired - holders),
        revokes=sorted(leaving - protected),
        kept_protected=sorted(leaving & protected),
        by_hand=len(holders - ours),
        linked_members=sum(1 for d in member_ids if d in linked),
        unlinked=sorted(d for d in member_ids if d not in linked),
        ours=len(ours),
    )


def refusals(snap, plan, member_ids, cfg, force_large):
    out = []
    role = snap.get('role')
    if not role:
        out.append(f'the role "{cfg.role_name}" does not exist on {cfg.instance}; create it first (README.md)')
    elif role.get('staff_keys'):
        out.append(f'the role "{cfg.role_name}" holds staff permissions ({", ".join(role["staff_keys"])}); '
                   'this sync manages only a role without them')
    if snap.get('realm_id') == cfg.ptr_realm_id:
        out.append(f'BEZGELOR_PTR_REALM_ID {cfg.ptr_realm_id} is the realm of {cfg.instance} itself; '
                   'the role would count there')
    if not snap.get('owner_exists', False):
        out.append(f'BEZGELOR_OWNER_ACCOUNT_ID {cfg.owner_account_id} is not an account on {cfg.instance}')
    if not member_ids and plan.ours:
        out.append(f'Discord returned zero members with the role while {plan.ours} accounts hold it from this '
                   'sync: likely an outage or a permission problem, so nothing is revoked (remove them by hand '
                   'on the portal if the role really is empty)')
    n = len(plan.grants) + len(plan.revokes)
    if n > cfg.max_changes and not force_large:
        out.append(f'{n} accounts would change, more than the limit of {cfg.max_changes}; '
                   'rerun with --force-large if that is right')
    return out


def report(plan, member_ids, verbose, out):
    print(f'Discord: {len(member_ids)} members hold the role; {plan.linked_members} linked to an account, '
          f'{len(plan.unlinked)} not linked.', file=out)
    if verbose:
        for d in plan.unlinked:
            print(f'  not linked: discord id {d}', file=out)
    for a in plan.grants:
        print(f'+ grant  account {a}', file=out)
    for a in plan.revokes:
        print(f'- revoke account {a}', file=out)
    if plan.kept_protected or plan.by_hand:
        print(f'= {len(plan.kept_protected)} kept (owner or staff), {plan.by_hand} held by hand (left alone)',
              file=out)


# -- the Linked role -------------------------------------------------------------------------------------------

@dataclass
class LinkedPlan:
    adds: list
    removes: list
    accounts: dict
    qualifying: int
    holders: int


def make_linked_plan(snap, members, role_id):
    """Members (by Discord id) to give the role and to take it from. Only guild members are touched."""
    qualifying = {str(a['discord_id']): int(a['id']) for a in snap['linked']}
    accounts = {str(a['discord_id']): int(a['id']) for a in snap.get('unqualified', [])}
    accounts.update(qualifying)
    holders = {uid for uid, roles in members.items() if role_id in roles}
    desired = {uid for uid in members if uid in qualifying}
    return LinkedPlan(adds=sorted(desired - holders, key=int), removes=sorted(holders - desired, key=int),
                      accounts=accounts, qualifying=len(desired), holders=len(holders))


def linked_refusals(plan, cfg, force_large):
    out = []
    if plan.holders == 0 and len(plan.adds) > 1 and not force_large:
        out.append(f'nobody holds the Linked role on Discord while {len(plan.adds)} members would get it: a wrong '
                   'DISCORD_LINKED_ROLE_ID, or the first run after creating the role (then rerun with --force-large)')
    if plan.qualifying == 0 and plan.holders:
        out.append(f'no account qualifies for the Linked role while {plan.holders} members hold it: likely a '
                   'database read problem, so nothing is removed (remove the role on Discord if that is right)')
    n = len(plan.adds) + len(plan.removes)
    if n > cfg.max_changes and not force_large:
        out.append(f'{n} Linked role changes, more than the limit of {cfg.max_changes}; '
                   'rerun with --force-large if that is right')
    return out


def linked_report(plan, verbose, out):
    print(f'Linked role: {plan.qualifying} members qualify, {plan.holders} hold it.', file=out)
    for sign, uids in (('+', plan.adds), ('-', plan.removes)):
        for uid in uids:
            who = f'account {plan.accounts[uid]}' if uid in plan.accounts else '(no linked account)'
            print(f'{sign} linked role  {who}' + (f'  discord id {uid}' if verbose else ''), file=out)


def run_linked(cfg, client, members, store, args):
    """The Linked role job: 0 done or nothing to do, 1 refused, 2 a Discord or eval error."""
    try:
        snap = store.linked_snapshot()
    except StoreError as e:
        print(f'error: Linked role: {e}', file=sys.stderr)
        return 2
    plan = make_linked_plan(snap, members, cfg.linked_role_id)
    linked_report(plan, args.verbose, sys.stdout)
    refused = linked_refusals(plan, cfg, args.force_large)
    if refused:
        for r in refused:
            print(f'refused: {r}', file=sys.stderr)
        return 1
    if not plan.adds and not plan.removes:
        print('Linked role: no changes.')
        return 0
    if not args.apply:
        print(f'Dry run: Linked role to {len(plan.adds)} members, from {len(plan.removes)}. '
              'Run with --apply to make these changes.')
        return 0
    done = 0
    try:
        for uid in plan.adds:
            client.set_role(cfg.guild_id, uid, cfg.linked_role_id, True)
            done += 1
        for uid in plan.removes:
            client.set_role(cfg.guild_id, uid, cfg.linked_role_id, False)
            done += 1
    except DiscordError as e:
        print(f'error: {e} ({done} of {len(plan.adds) + len(plan.removes)} changes made)', file=sys.stderr)
        return 2
    print(f'Linked role: given to {len(plan.adds)}, taken from {len(plan.removes)}.')
    return 0


# -- main ------------------------------------------------------------------------------------------------------

def main(argv=None, http=urllib_http, store_factory=ReleaseStore, sleep=time.sleep):
    p = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    p.add_argument('--env-file', default=DEFAULT_ENV, help=f'token and ids (default {DEFAULT_ENV}, mode 600)')
    p.add_argument('--apply', action='store_true', help='make the changes (default: dry run)')
    p.add_argument('--force-large', action='store_true', help='allow more than --max-changes changes')
    p.add_argument('--max-changes', type=int, help='refuse above this many changes (default MAX_CHANGES or 25)')
    p.add_argument('--verbose', action='store_true',
                   help='print the Discord ids of members with no linked account and of Linked role changes')
    args = p.parse_args(argv)

    try:
        cfg = load_config(args.env_file)
        if args.max_changes is not None:
            cfg.max_changes = args.max_changes
        client = DiscordClient(cfg.token, http=http, sleep=sleep)
        members = client.members(cfg.guild_id)
        member_ids = {uid for uid, roles in members.items() if cfg.discord_role_id in roles}
        store = store_factory(cfg)
        snap = store.snapshot()
    except (ConfigError, DiscordError, StoreError) as e:
        print(f'error: {e}', file=sys.stderr)
        return 2

    code = run_testers(snap, member_ids, cfg, store, args)
    if cfg.linked_role_id:
        code = max(code, run_linked(cfg, client, members, store, args))
    return code


def run_testers(snap, member_ids, cfg, store, args):
    """The tester job: 0 done or nothing to do, 1 refused, 2 an eval error."""
    plan = make_plan(snap, member_ids, cfg)
    report(plan, member_ids, args.verbose, sys.stdout)

    refused = refusals(snap, plan, member_ids, cfg, args.force_large)
    if refused:
        for r in refused:
            print(f'refused: {r}', file=sys.stderr)
        return 1
    if not plan.grants and not plan.revokes:
        print('No changes.')
        return 0
    if not args.apply:
        print(f'Dry run: {len(plan.grants)} to grant, {len(plan.revokes)} to revoke. '
              'Run with --apply to make these changes.')
        return 0
    try:
        done = store.apply(plan.grants, plan.revokes)
    except StoreError as e:
        print(f'error: {e}', file=sys.stderr)
        return 2
    print(f'Applied: {len(done["granted"])} granted, {len(done["revoked"])} revoked.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
