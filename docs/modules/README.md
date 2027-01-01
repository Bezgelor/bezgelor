# Server modules

A module is a Mix app that changes how the server behaves without patching core: an XP multiplier, a scaling
rule, a bot. Operators compile the modules they want into their build and switch them on per realm from the
admin portal. A module that is switched off is never called, and a call site that no module uses costs one
`:persistent_term` read.

This page covers what exists today (hook API 1.2.0). It grows with the hooks. To write a module, start with
[Writing a server module](authoring.md).

## What is there

| App | What |
|---|---|
| `apps/bezgelor_module_api` | `Bezgelor.Module` (the behaviour), the hook payload structs, `Bezgelor.Hooks` (the dispatch the game calls) and the settings schema. A module depends on this app. |
| `apps/bezgelor_modules` | The registry `Bezgelor.Modules`: which modules are compiled in, which a realm has enabled, their settings, and the dispatch table. |
| `apps/bezgelor_mod_*` | The modules themselves. The official ones are described below. |
| `config/modules.exs` | The manifest: the modules compiled into this build. |

Hooks in 1.2.0. A **filter** changes a value, a **check** answers whether something may happen, an **event** tells
what happened:

| Hook | Kind | Called from |
|---|---|---|
| `xp_award` | filter, warm | `PlayerQuests.grant_xp/4`, before the entitlement and rested bonuses; GM grants are never offered. The award says its `source`, the creature of a kill, the kind of place and which living characters are near (`Bezgelor.Hooks.XpAward`); `rested: false` leaves the rested bonus out |
| `progress_loaded` | filter, cold | `BezgelorWorld.Progress.Tracker`, once per login, after the character's progression is read. A filter may add `grants`: achievements the character is given as completed (`Bezgelor.Hooks.ProgressLoaded`) |
| `instance_created` | filter, cold | `BezgelorWorld.Instances.Manager`, when an instanced map is created, before anyone is in it. A filter may set the capacity, a health and damage scale and the level scaling flag (`Bezgelor.Hooks.InstanceCreated`); core never asks again for that instance |
| `creature_spawn_stats` | filter, warm | `BezgelorWorld.Zone.Creatures`, as a creature is created from a spawn definition; a filter multiplies its health and damage (`Bezgelor.Hooks.SpawnStats`). `instance` says which instanced map and its scale; creatures a script spawns after the map has loaded carry none |
| `vendor_stock` | filter, warm | `BezgelorWorld.Vendor.open/2`, as a vendor's shop opens; a filter adds or removes entries (`Bezgelor.Hooks.VendorStock`). Core then drops entries the client has no item row for, retired items and repeats, keeps at most 200 and renumbers; prices stay the client's |
| `market_listed` | event | `BezgelorWorld.Marketplace.after_commit/4`, when an auction is listed or a commodity order rests on the book after matching (`Bezgelor.Hooks.MarketListed`: `kind`, `item_id`, `character_id`, `quantity`, `price`, `side`, `order_id` or `auction_id`, `min_bid`, `buyout`) |
| `market_traded` | event | the same, when a commodity trade fills or an auction sells (`Bezgelor.Hooks.MarketTraded`: `kind`, `item_id`, `quantity`, `amount`, `fee`, `buyer_character_id`, `seller_character_id`) |
| `may_equip` | check, warm | `ItemMoveHandler` and `ItemSplitHandler`, before an item is worn. Bags are not asked about, and what is worn already stays on; `runes` is how many runes are in the item (`Bezgelor.Hooks.MayEquip`) |
| `may_install_rune` | check, warm | `BezgelorWorld.Runecrafting.install/2`, for the runes that are new in the item (`Bezgelor.Hooks.MayInstallRune`) |
| `may_interact` | check, warm | `kind` says what: `:trade`, `:group`, `:mail` (credits and items; letters always go), `:market`, `:group_finder` (`Bezgelor.Hooks.MayInteract`) |
| `player_death` | filter, cold, and event | `BezgelorWorld.Zone.DeathHooks.for_modules/3`, as a character dies. A filter may take experience (`xp_loss`, a share of the level, never below its start) and say a line (`message`). The event has the death as the filters left it (`Bezgelor.Hooks.PlayerDeath`) |
| `rest_accrual` | filter, warm | `BezgelorProtocol.RestedXp.allowed/3`, before rested experience goes into the pool: the time offline, a rest tick at home, an item. A filter can only give less (`Bezgelor.Hooks.RestAccrual`) |
| `character_deleted` | event | `BezgelorDb.Characters`, once a character's deletion is stored (`Bezgelor.Hooks.CharacterDeleted`) |
| `player_login` | event | `BezgelorWorld.Progress.Tracker`, once for each time a player signs in with a character, as it enters its first world (`Bezgelor.Hooks.PlayerLogin`) |
| `character_level_up` | event | the same, when a character's level is higher than the last one; `from` and `level` may be more than one apart (`Bezgelor.Hooks.CharacterLevelUp`) |
| `quest_completed` | event | the same, when a quest is handed in (`Bezgelor.Hooks.QuestCompleted`) |
| `zone_explored` | event | the same, when the last piece of a zone's map is uncovered (`Bezgelor.Hooks.ZoneExplored`) |
| `reputation_changed` | event | the same, when a reputation rises or falls, with the standing before and after, 0 to 10 (`Bezgelor.Hooks.ReputationChanged`) |
| `achievement_completed` | event | `BezgelorWorld.Progress.Engine`, when a character completes an achievement by play, a GM grant or the portal (`Bezgelor.Hooks.AchievementCompleted`) |

## Writing a module

```elixir
defmodule BezgelorMod.XpRates do
  use Bezgelor.Module,
    id: :xp_rates,
    name: "XP rates",
    version: "1.0.0",
    hook_api: "~> 1.0",
    summary: "Multiplies the experience a realm hands out.",
    url: "https://dred.bezgelor.com/modules/xp_rates"

  @impl true
  def hooks, do: [filter: [xp_award: 50]]        # lower priority runs first

  @impl true
  def settings, do: [realm_rate: [type: :float, default: 1.0, min: 1.0, max: 10.0, doc: "..."]]

  @impl true
  def filter(:xp_award, %Bezgelor.Hooks.XpAward{} = award, %{settings: settings}), do: ...
end
```

1. Run `mix bezgelor.gen.module <name>`, which creates `apps/bezgelor_mod_<name>` (it depends on
   `bezgelor_module_api` and `bezgelor_core`).
2. Add it to `config/modules.exs`, and to the `applications` of the release in the root `mix.exs`.
3. Enable it in the admin portal, or from a console: `Bezgelor.Modules.enable(:xp_rates)`.

Optional callbacks: `settings/0`, `filter/3`, `check/3`, `handle_event/3`, `commands/0` with `command/3`, `migrations_path/0`,
`on_enable/1`, `on_disable/1`, `on_settings_changed/2`, and `child_spec/1` for a module's own processes (started under
`Bezgelor.Modules.Supervisor`).

## Events

A module that lists `event: [hook]` in `hooks/0` and defines `handle_event/3` gets its own process
(`Bezgelor.Modules.EventServer`). `Bezgelor.Hooks.emit/2` sends it the event and returns at once: the game never
waits for a module.

```elixir
def hooks, do: [filter: [progress_loaded: 50], event: [:achievement_completed]]

@impl true
def handle_event(:achievement_completed, %Bezgelor.Hooks.AchievementCompleted{} = event, state) do
  # anything: database writes, calls to other processes
  {:ok, state}
end
```

* `state` is a map the module owns; it starts as `%{id: module_id}`. Read the module's settings with
  `Bezgelor.Hooks.settings(id)`.
* A raise is caught and counted like a filter's: ten in a minute switch the module off for that hook.
* A module whose process has 10,000 messages waiting misses further events, counted as
  `[:bezgelor, :module, :event_dropped]`.
* Events never change what happened. A module that wants to act afterwards writes to its own tables, or uses the
  contexts GM commands use.

## Checks

A module that lists `check: [hook: priority]` in `hooks/0` and defines `check/3` is asked before the game lets
something happen. It answers `:ok` or `{:deny, text}`; the first refusal wins, the text is told to the player in the
chat, and nothing is changed.

```elixir
def hooks, do: [check: [may_equip: 50]]

@impl true
def check(:may_equip, %Bezgelor.Hooks.MayEquip{quality: quality}, %{settings: settings}) do
  if quality > settings.best, do: {:deny, "This item is too good."}, else: :ok
end
```

* The rules for filters hold: pure, fast, no database. Who a rule applies to has to be in memory.
* A check that raises, or answers anything else, counts as an error and as `:ok`. A broken module never stops a
  player.
* A check between two characters is asked once per pair. A module that binds one of the two looks at both ids.
* Every call emits `[:bezgelor, :module, :check]` telemetry, with `denied?` beside what a filter's has.

## Chat commands

A module that defines `commands/0` and `command/3` answers `/c word` for every player:

```elixir
def commands, do: [{"ruleset", "Rules you can take on for a new character"}]

@impl true
def command("ruleset", args, %Bezgelor.Module.Caller{} = caller), do: ["Hello, #{caller.name}."]
```

* The lines it returns are told to the player. A command of the server with the same word comes first, so a module
  cannot take one over. `/c help` names the modules' commands after the server's.
* It runs in the player's own connection, and may use the database and the module API. `caller` says who typed it: the
  character, its level and group, and whether it is in the world, dead or in combat. `Caller.worn/1` lists what it wears.
* A form for staff asks `Caller.can?(caller, "characters.revive")`: the permission is looked up in the roles of the
  account, and the line is written to the admin audit log, whatever the answer.
* A command that raises tells the player that it did not work, and counts as an error: ten in a minute switch the
  module's commands off. Every call emits `[:bezgelor, :module, :command]` telemetry.

## A module's own tables

`migrations_path/0` (default `priv/migrations` of the module's app) names a directory of Ecto migrations. They run
when the module is enabled, in the Postgres schema `mod_<id>` (created if missing), which also holds the module's
`schema_migrations`. Give the module's Ecto schemas `@schema_prefix "mod_<id>"`. A module reads core data through the
`bezgelor_db` contexts and never changes a core table; removing a module's data is dropping its schema.

## Rules for filters

A filter takes the value core is about to use and returns it, changed or not, in the caller's process:

* It must be **pure and fast**: no `GenServer.call`, no database, no logging per call. Read what you need from
  `ctx.settings` (the module's settings, already resolved) and the payload. `xp_award` is a warm hook: aim for
  well under 50 microseconds.
* A raise, a throw or a result that is not the payload's own struct is caught: core keeps the value from before
  your module and counts the error. After **10 errors in a minute** the module is switched off for that hook
  until someone enables it again (the registry marks it in `Bezgelor.Modules.list/0`).
* Core clamps the result to the payload's bounds (XP stays a non-negative integer).
* Record what you changed in the payload's `modifiers` (`{:xp_rates, 3.0}`), so reports can tell modified play
  from retail-rate play.
* Every call emits `[:bezgelor, :module, :filter]` telemetry (`duration` in native units; `module`, `hook` and
  `ok?` in the metadata).

## Settings and enabling

Settings are declared by `settings/0` (`type`: `:float`, `:integer`, `:boolean`, `:string`; `default`, `min`,
`max`, `doc`), stored in `module_settings` and checked against the schema when they are set; a stored value
that no longer fits the schema is ignored, so changing a bound never breaks a boot. Which modules a realm runs
is `module_realms`. Both take effect at once, with no restart. A module for a newer hook API than the server
has is listed as failed and cannot be enabled.

## Not yet

The admin page and the player portal's list of active modules, the contributions hook
kind, `Bezgelor.ModuleCase.zone/2` (zone checks use `BezgelorWorld.TestHelpers`), payload fixtures recorded from
real play (the fixtures are written by hand), and the other hooks. See the
issue [#2252](https://github.com/jrimmer/bezgelor/issues/2252) for the stage plan.

## Account-wide achievements

`bezgelor_mod_account_achievements`: a completion on one character counts for every character of the account on the
realm. It shares completions only, not progress towards an achievement. Settings: `exclude` (categories never
shared: `realm_first`, `class`, `path`, `pvp`; all four by default), `share_titles` (on) and `backfill_on_enable`
(on: the completions already on the realm are read once, the first time the module is enabled). A character that is
online when another completes something has it at its next login. The shared rows are stored with the source
`account`, so a realm-first check does not count them.

## Dungeon and raid scaling

`bezgelor_mod_dungeon_scaling`: an instance's creatures follow the size of the group that creates it. The scale is
fixed when the instance is created, from the group's size (every member, in or out of the instance), and the
instance admits that many: a player who joins the group later cannot enter, and nothing rescales mid-run. Settings:
`kinds` (`dungeon`, `adventure`, `expedition`, `raid`; all four by default), `worlds` (empty: every world of those
kinds), `health_curve` and `damage_curve` (group size to multiplier, written for five players; a larger map counts a
group as its share of the map's size, out of five), `scale_players_level` (off). A script's own health or damage
tuning of a scaled creature is multiplied by the scale. Rewards are not scaled.

## Rune broker

`bezgelor_mod_rune_broker`: the vendors the realm names also sell runes, after their own items. Settings: `vendors`
(creature ids, comma separated; empty: no vendor), `elements` (`air`, `water`, `earth`, `fire`, `logic`, `life`,
`fusion`; empty: all), `min_level`, `max_level`, `min_quality`, `max_items`. A rune costs what the client's tables
say; the module does not change prices. The module is one filter and no process.

## Rulesets

`bezgelor_mod_rulesets`: rules a player takes on for one new character. Nobody has one without asking for it, and the
module offers none until its owner turns one on, each with a setting of its own.

| Ruleset | Setting | What it does | Ends |
|---|---|---|---|
| Hardcore | `offer_hardcore` | One life. Trade, group and mail with valuables only between Hardcore characters within `hardcore_level_range` (5) levels; no market, no group finder | at the first death |
| Slow & Steady | `offer_slow_and_steady` | A kill gives `slow_kill_share` (0.5) of its experience; a death costs `slow_death_share` (0.05) of the level's, never a level | at level 50 |
| Exhaustion | `offer_exhaustion` | No rested experience is stored or used | at level 50 |
| Vagrant | `offer_vagrant` | Only grey and white gear without runes can be put on; costumes, bags and gathering tools are free | at level 50 |
| Lunatic | `offer_lunatic` | No experience; milestones for `lunatic_quests` (100) quests, `lunatic_zones` (11) explored zones and the highest standing with a faction | never |
| Trial of Heroism | `offer_trial_of_heroism` | A kill gives experience only when the enemy is 3 or more levels above; quests give theirs, places found and matches none | at level 48 |
| Boaring Adventure | `offer_boaring_adventure` | From level 6, experience only from kills of boar-adjacent wildlife: for Exiles buzzbings, canimids, chompacabras and pumeras, for the Dominion cuboars, warpigs, razortails and pumeras | at level 50 |
| Together Forever | `offer_together_forever` | In a fellowship, a kill or a match gives experience only when every member is near (100 m, in the same place) and alive. Battlegrounds and arenas are not asked about | at level 50 |

To start:

1. Enable the module: `Bezgelor.Modules.enable(:rulesets)`.
2. Offer a ruleset: `Bezgelor.Modules.put_setting(:rulesets, :offer_hardcore, true)`.
3. In the game, `/c ruleset` lists what is offered.

What a player types:

| Command | What it does |
|---|---|
| `/c ruleset` | the rulesets offered, and the character's own |
| `/c ruleset hardcore` | its rules, its rewards and how this character stands |
| `/c ruleset hardcore confirm` | take it on: up to level `join_level` (3), alive; Lunatic at level 1 only |
| `/c ruleset hardcore leave confirm` | leave it for good. Hardcore is left after `hardcore_leave_minutes` (10), not in combat, and a death before that counts |
| `/c ruleset hardcore top` | the leaderboard, with the characters whose players said yes |
| `/c ruleset public on`, `off` | may this character be on the leaderboards? No, until its player says so |
| `/c ruleset restore NAME` | for staff with `characters.revive`: give back a Hardcore run that a fault of the server ended |
| `/c fellowship` | the members of the character's fellowship (Together Forever) |
| `/c fellowship invite NAME`, `accept` | ask somebody, and join under the rulesets the invitation names |
| `/c fellowship remove NAME` | the founder takes out a member who has been away for `fellowship_absent_days` (14); any member a founder who has |
| `/c fellowship leave confirm` | leave the fellowship, and Together Forever with it |

* Rulesets combine, and every rule applies. Only Lunatic excludes those about experience (Slow & Steady,
  Exhaustion, Trial of Heroism, Boaring Adventure, Together Forever). Each can be had once by a character.
* A death to another player, in a battleground or an arena, by Stuck or by a Game Master counts for no ruleset.
* However a run ends, the character keeps its levels, its items and the rewards it has, and plays on.
* Rewards are settings (`rewards_hardcore` and so on): `10=item:29208;50=title:78,item:77729x2`. Items come by mail. Each
  is given once, and one that could not be given is tried again at the next login or level. A change of the list holds
  for what has not been earned yet.
* Two combinations have rewards of their own: a Trial of Heroism with Hardcore (`rewards_trial_combined`), and a Boaring
  Adventure with Slow & Steady and Exhaustion (`rewards_boaring_combined`).
* Taking a ruleset off offer stops new characters only. Disabling the module suspends every rule, and enabling it again
  brings the runs back; what happens in between is not seen.
* A fellowship has room for `fellowship_size` (5) characters of one faction, and is formed up to level `join_level`. Who
  accepts takes on Together Forever and those of Slow & Steady, Exhaustion, Trial of Heroism and Boaring Adventure that
  the one who asked has. Without a fellowship a character of Together Forever gets no experience from kills. Its members
  can always group, whatever Hardcore says; who has completed the ruleset is not waited for. When the founder leaves, the
  member who joined first after them takes the place.
* The runs are in the schema `mod_rulesets`: `runs`, `rewards`, `steps` (toward milestones) and `listed`; the fellowships
  are in `fellowships` and `members`.

## What a module may do: `Bezgelor.Module.Api`

A module acts on the game through a narrow API, carried out by the world server (`BezgelorWorld.ModuleApi`), never
through game state. Every call takes the module's context, `%{module: id, settings: settings}`.

* `character(ctx, name)`: a character the module owns, made on first use on an account of kind `module` that nobody
  can sign in to. A name is letters and single spaces, 3 to 24 characters.
* `mint(:credits, %{character_id: id, amount: n}, ctx)`: credits for a module character, counted against the setting
  `mint_credits_per_day`; `{:error, :cap}` when it would pass it. A module with no cap in its settings mints nothing.
* `mail_reward(ctx, character_id, %{key: key, subject: text, message: text, items: [{item_id, count}], credits: n})`:
  a reward for a player's character by system mail, exactly once per `key`. The key is stored in the transaction that
  sends the mail (`module_rewards`), so a second call, a restart or two calls at once give `{:ok, :already_sent}`, and
  a mail that fails can be tried again. Rewards do not count against the daily caps. Call it from an event or the
  module's own process, never from a filter or a check.
* `grant_title(ctx, character_id, title_id)`: a title for a player's character, online or not. A character that has it
  keeps it, so the call may be repeated. Not from a filter or a check either.
* `tell(ctx, character_id, text)`: a line in a character's chat. Nothing happens when it is not in the world.
* `Bezgelor.Module.Api.Market`: `place_order/3` (commodity exchange), `post_auction/3`, `buy/3` and `bid/3`
  (auction house) as a module character. They are the transactions a player's request is, so fees, mail, expiry, the
  `market.*` events and the admin market pages work unchanged. Selling mints the item, counted against
  `mint_items_per_day`.

What a module mints shows in the economy events as `source: module`, `module: <id>`.

## Auction bot

`bezgelor_mod_auction_bot`: for realms where the market is empty. Both markets are shared between the factions, so
the bot is one module character, "Exchange Agent". The seller keeps the commodities named in `commodities`
(`item:count`, comma separated; empty: it sells nothing) on the commodity exchange, at the item's value times
`price_multiplier`, topping up `listings_per_cycle` of them every `cycle_seconds`. The buyer answers `market_listed`:
with `buyer` set to `fair` it buys what a player lists at or under the fair price, with `stingy` at 60% of it (an
auction at its buyout, a commodity sell order in full); `off` buys nothing. `markets` limits the buyer to
`commodity`, `auction` or both. What it sells and the credits it buys with are minted, counted against
`mint_items_per_day` and `mint_credits_per_day`, so it is an economy faucet by design and every event it causes
carries `module: auction_bot`. It does not list gear.
