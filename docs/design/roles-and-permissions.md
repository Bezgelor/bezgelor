# Roles and permissions

How the server decides who may run a GM chat command or open an admin page, and how a server owner hands out
those powers. The community page for server owners is
[Admin commands](../community/self-hosting/admin-commands.md#roles-and-permissions); this page is the design.

## The model

**Every permission declares three things,** in one place, `BezgelorDb.Authorization.Registry`
(`apps/bezgelor_db/lib/bezgelor_db/authorization/registry.ex`):

* a **key**, `area.action` (`characters.teleport`, `economy.grant_currency`);
* a **domain**, the part of the game it touches;
* a **risk tier**, how much harm it can do in the wrong hands.

| Tier | What it covers |
|---|---|
| `read` | look only: accounts, reports, logs, positions, the read-only forms of commands |
| `assist` | help a player without changing game state: teleport, revive, enter an instance, whisper, kick |
| `character` | change one character: level, XP, quests, titles, reputation, paths, lore, mutes |
| `economy` | create value: currency, items from nothing, mounts and costumes, the store, reward tracks |
| `world` | change everyone's world: public events, scripts, instances, loot pinatas, the death rules, guilds |
| `admin` | accounts, bans, server settings, the event stream's debug and export |

The domains are `accounts`, `characters`, `quests`, `items`, `economy`, `world`, `housing`, `guilds`, `social`,
`mail`, `server` and `portal`. A key's first part is a name, not its domain: `users.ban` is in `social`, because
banning is moderation.

A permission can also be **restricted**. Tiers and domains never match a restricted key; only a rule that grants
everything, or one that names the key in its include list, does:

* `super_admin`: role management (`admin.manage_roles`, `admin.assign_roles`, `roles.*`), view-only
  impersonation, rolling back transactions, system mail to everyone, maintenance mode, zone restarts and
  Grafana administration (`server.manage_monitoring`).
* `entitlement`: `account.signature`, the Signature tier account features. It is not a staff power; every account
  has it through the Player role.
* `tester`: `tester.tools`, the tester tools on your own character (see "Testers" below). It is not a staff power
  either; the Tester role holds it.
* `bots`: `bots.run`, running bots of your own, and `bots.companions`, supplying companions. Not staff powers: the
  Bot User and Bot Companions roles hold them.

In all there are 117 permissions: 29 `read`, 11 `assist`, 25 `character`, 14 `economy`, 12 `world` and 26 `admin`.

## Roles are rules

A role is a rule, stored on the role (`roles.rule`, a JSON map) and evaluated by `BezgelorDb.Authorization.Rules`:

* `tiers`: the tiers it gets in every domain;
* `domains`: the domains it gets at every tier;
* `include`: keys it gets whatever the tiers and domains say (the only way, short of `all`, to give a restricted
  key);
* `exclude`: keys it never gets; an exclude beats everything;
* `all`: everything, restricted keys included.

A key is in the role's effective set when its tier or its domain is in the rule (and it is not restricted), or it
is included, and it is not excluded.

The server seeds ten roles. They are protected (they cannot be deleted, and the portal shows their rule without
editing it):

| Role | Rule | Permissions |
|---|---|---|
| Player | include `account.signature` | 1 |
| Tester | include `tester.tools` | 1 |
| PTR Tester | include `testing.enter` | 1 |
| Bot User | include `bots.run` | 1 |
| Bot Companions | include `bots.companions`, `bots.run` | 2 |
| Moderator | tier `read`, domain `social` | 39 |
| Game Master | tiers `read`, `assist`, `character` | 61 |
| Senior GM | tiers `read`, `assist`, `character`, `economy`, `world` | 85 |
| Admin | all six tiers | 100 |
| Super Admin | all | 117 |

So a Moderator can look at everything and do everything in the social domain (mute, kick, ban, chat logs,
announcements, bug reports, player ideas and player memories), but cannot teleport. A Game Master can teleport, revive, set
levels and run quests, but cannot create currency or items or change the world. A Senior GM can. An Admin can do
everything except manage roles and the few super-admin switches.

## Where the keys are checked

* **Chat commands.** `BezgelorWorld.CommandPermissions` names the key of every verb the chat handler dispatches
  and of the forms that need another one (`/c death` is `read`, `/c death revive` is `assist`, `/c death mode` is
  `world`). A verb's default is its most powerful key, so a new or misspelt sub-command never needs less than the
  rest. `ClientChatHandler.access/2` checks the key; the forms anyone may use (the player commands, `/c bank`,
  `/c bank buyslot`, `/c durability`, `/c bindpoint`) need none. Keys are checked when the command is typed, so a
  new role works at once.
* **Admin pages.** `BezgelorPortalWeb.AdminPages` names the key each route under `/admin` needs (a page with tabs
  can take any of several keys); the `:require_admin_page` hook enforces it. Any staff permission (every key but
  the entitlement and the tester tools, `Registry.staff_keys/0`) opens the panel itself. The pages check their finer actions (a teleport button,
  `characters.teleport`) against the same keys.
* **Admin page actions.** `BezgelorPortalWeb.AdminEvents` names the key of every event a listed page handles (the
  user and character pages, Economy, Duels, Chat, Zone Instances), and `:require_admin_page` checks it on the server before the
  page's handler runs; a hidden button is not the check. View-only events (a tab, a dialog) are `:open`, and an
  event a listed page does not declare is refused. A test keeps each list equal to the events the page handles.
  Events sent to a LiveComponent go to the component, which checks its own key. Whatever ends a
  session also disconnects or ends its open pages.
* **Actions on another staff account.** On an account's page the key is not enough: the staff member must also hold
  every staff permission that account holds (`Authorization.may_act_on?/2`, asked by `AdminEvents` for each action),
  or the page shows no buttons and says why. See "Who may act on whom" below.
* **Open pages.** A page that checks its own actions reads the account's keys when it opens. An account that loses
  a role, or whose role loses a permission, has its open pages disconnected (`BezgelorPortal.SessionEnd`); they
  come back through the checks above with the keys it has now.
* The tables name keys from the registry; a key that is not declared fails the compile.

## Who may act on whom

On an account's page a staff member may act only on an account that holds no staff permission they lack. With the
built-in roles:

| Role | May act on |
|---|---|
| Moderator | players, Moderators |
| Game Master | players, Game Masters |
| Senior GM | players, Game Masters, Senior GMs |
| Admin | everyone but Super Admins |
| Super Admin | everyone |

The action still needs its own key: a Game Master holds none to ban or close an account. Roles made by hand follow the
same rule, because it compares permissions and not names. Permissions that are no staff power (the Tester, Bot User and
similar roles) protect nobody. A role that an account holds on another realm only protects it here too, since the
account is the same there; it gives no power here.

Lifting a ban and restoring an account follow the rule as well, so only a Super Admin can undo what was done to another
Super Admin. If nobody is left who can, a ban is lifted in the server's shell:

```elixir
account = BezgelorDb.Accounts.get_by_email("you@example.com")
account |> BezgelorDb.Accounts.get_active_suspension() |> BezgelorDb.Accounts.remove_suspension()
```

A lost authenticator and a closed account are undone there too:

```elixir
BezgelorDb.TwoFactor.admin_reset(account)
BezgelorDb.Accounts.restore_account(account)
```

The rule covers the account's page. A kick, a mute and the actions on a character's page do not ask it: staff help and
test on each other's characters.

## Testers

A tester checks quests on their own character: sets a quest up, teleports to it, raises their level, revives. The
**Tester** role holds one restricted key, `tester.tools`, and `BezgelorWorld.CommandPermissions.tester_forms/0` lists
the command forms it opens: `/c quest info|list|add|prep|complete|finish|reset|step|setup`, `/c teleport quest|next|npc`,
`/c character level|xp`, `/c death revive|kill`, `/c loot pinata kill` and `/c store coins`, the Field Kit's tester
requests and the steps of a quest setup. Each acts on the typing character only, or on the creature it targets (the target
kill hits creatures only, for testing loot and kill objectives), or on the tester's own account (`store coins`: capped
premium coins, refused on production). `ClientChatHandler.access/2` grants a tester form to an account that
lacks the form's own key but holds `tester.tools`, and the audit log records `tester.tools` as the permission
used. The target kill's own key stays `loot.pinata` (`world`): a Game Master still does not hold it; only the
Tester role's form opens it to testers.

The tester key is not staff: `Registry.staff_keys/0` leaves it out, so a tester gets no admin panel, no admin page
and no other command. Nothing in moderation or chat reads it (the chat `gm` flag is never set from roles).

**Default roles per instance.** An instance's configuration names roles every account holds there without an
assignment (`config :bezgelor_world, :instance, default_roles: [:tester]`, or `INSTANCE_DEFAULT_ROLES=Tester`;
read by `BezgelorCore.Realm.default_roles/0`). `BezgelorDb.Authorization` counts them in `has_permission?/2`,
`has_any_permission?/2` and `get_account_permissions/1`; nothing is written to `account_roles`, so a reset or a
change of configuration leaves nothing to clean up. The testing instance gives everyone Tester; production gives
nothing, and a Super Admin can still assign the Tester role to one account there. Default roles may grant tester
or staff permissions only on an instance labelled `testing` or `staging`; on any other a node whose default roles
grant them refuses to start (`BezgelorWorld.InstanceGuard`), and a change that would make a default role grant them
is refused (`BezgelorDb.Authorization.DefaultRoles`). See [Server instances](instances.md).

## The development switch

The development switch `config :bezgelor_world, gm_commands_for_all: true` still lets every account run every
command, in development only; a release refuses to start with it on (`BezgelorWorld.GmGuard`).

## Adding a permission

1. Declare it in `BezgelorDb.Authorization.Registry`: key, domain, tier, description (and `:super_admin` if only
   the Super Admin should have it).
2. Name it where it is checked: a form in `BezgelorWorld.CommandPermissions`, a page in
   `BezgelorPortalWeb.AdminPages`, an action in `BezgelorPortalWeb.AdminEvents`, or the page's own check.
3. Document a new command in `docs/community/self-hosting/admin-commands.md`, with its permission.

Nothing else: at the next boot (or `BezgelorDb.Release.seed/0`) the permission is written to the database and every
role whose rule matches its tier or domain gets it. Tests fail when a dispatched command or an admin route has no
declared key, when a key the portal checks is not declared, or when the command reference shows a different key
from the registry.

## Seeding and boot

`BezgelorDb.Authorization.Sync` writes the registry and the rules to the database:

1. every declared permission is upserted, with its domain as the `category`;
2. the six built-in roles are created or brought up to date (description, protected, rule);
3. every role with a rule gets exactly its effective permissions in `role_permissions` (only the differences are
   written).

`priv/repo/seeds/permissions.exs` and `roles.exs` (and so `BezgelorDb.Release.seed/0`, which every deploy runs)
call it, and a task started with `bezgelor_db` runs it at every boot, so a new permission reaches the roles
without a seed run. `config :bezgelor_db, sync_permissions_at_boot: false` turns the boot task off (the tests do).
Both are idempotent. Permission checks still read `role_permissions`, so a check is one query.

## The audit log

Every privileged chat command, run or refused, is written to the admin audit log (`admin_audit_log`, the table the
portal's own actions already use) by `BezgelorDb.Authorization.log_gm_command/2`:

* `admin_account_id`: who typed it;
* `action`: `gm_command.<verb>` (`gm_command.teleport` for `/c tp`);
* `target_type` and `target_id`: `character` and the character that typed it;
* `details`: the command line, its arguments, the character's name, the permission it needs, how it came
  (`chat` or `slash`) and the outcome: `ran`, `denied` or `failed` (it raised).

Refusals are collapsed so a player cannot bury the staff entries by repeating a request they may not make
(typed or from the Field Kit, which share this code): the first refusal of a verb for an account is a row of its
own, and further refusals of that verb for that account within 60 seconds of it add to that row (`details` gains
`count`, `last_at` and `last_command`) instead of writing new ones.

The Audit Log page (`/admin/audit-log`, filter `gm_command.*`) shows them to anyone with
`admin.view_audit_log`, which is `read`: moderators and game masters can see what the staff did. Exporting needs
`admin.export_audit_log` (`admin`). Its Result column and filter show Granted (`ran` or `failed`) or Denied
(`denied`); entries without an outcome, such as the portal's own actions, show a dash.
Commands let through only by the development switch are not audited (everyone is an administrator there), and
neither are the public forms. The event stream keeps its own `gm.command` event (the verb only, never the
arguments, and whether it was allowed).

The audit log was chosen over the event stream because it is where the portal's own GM actions already are, with
the arguments: the event stream deliberately records no command arguments.

## Migration from the roles before

Before this, one key, `characters.teleport`, gated every chat command, and the four seeded roles (Player,
Moderator, Admin, Super Admin) were hand-written lists in `roles.exs`. The `20261025090000_add_role_rule`
migration adds `roles.rule`; the next seed (or boot):

* gives the four roles their rules, adds Game Master and Senior GM, and rewrites each role's permissions from its
  rule. Who holds which role does not change.
* re-files the permissions under their domains (the `category` column) and adds the new keys (`quests.modify`,
  `characters.revive`, `characters.kill`, `characters.set_resources`, `characters.manage_challenges`,
  `instances.enter`, `matching.queue`, `loot.pinata`, `world.scripts`, `world.creatures`, `world.death_rules`,
  `economy.grant_rewards`, `accounts.grant_entitlements`, `users.delete`, `users.restore`).
* leaves a role made by hand on the portal (no rule) with its list. Editing it on the portal turns the list into
  the rule's include list.

What changes for people:

* An **Admin** keeps every command, and gains the `pvp`, event stream debug and export, log level and audit export
  keys, which the old list left out; role management stays with the Super Admin.
* A **Moderator** gains the `read` keys it lacked and the social domain's `bugs.manage`, `memories.review`,
  `pvp.*`; it still has no chat commands but the read-only forms.
* An account that had `characters.teleport` through a custom role now has only the teleport commands (and
  `/c house` travel), not every command. Give it Game Master, or add keys to its rule.
* Admin pages that any staff member could open now need their own key (the one the sidebar already used).
