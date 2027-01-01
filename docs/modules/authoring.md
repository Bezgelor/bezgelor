# Writing a server module

This guide takes a module from nothing to a checked, tested app. The reference for what exists (the hooks, the
module API, the official modules) is [the modules page](README.md).

## Steps

1. Generate the skeleton:

   ```
   mix bezgelor.gen.module my_bonus
   ```

   This writes `apps/bezgelor_mod_my_bonus` with one filter, one event handler, a settings schema, a migration, a
   test and a README, and prints the two lines that connect it.
2. Add the module to `config/modules.exs` and to the release in the root `mix.exs`, as printed.
3. Run its tests and the checks:

   ```
   cd apps/bezgelor_mod_my_bonus && mix test
   mix bezgelor.module.check my_bonus
   ```

4. Build, deploy, and enable it per realm in the admin portal (or `Bezgelor.Modules.enable(:my_bonus)`).

## What a module is

`use Bezgelor.Module` with five facts (`id`, `name`, `version`, `hook_api`, `summary`) and the callbacks it needs.
`hooks/0` declares what it uses: `filter: [hook: priority]` and `check: [hook: priority]` (lower priority runs first)
and `event: [hook]`.

* **A filter** receives a payload struct and returns the same struct. It runs in the caller's process, so it is
  pure and fast: no process calls, no database, no logging per call. A raise, or a result of the wrong struct, is
  caught and the previous value kept; core clamps what is left (`sanitize/1` of the payload). Ten errors in a minute
  switch the module off for that hook. Budgets: 50 µs for warm hooks, 5 ms for cold ones.
* **A check** (`check/3`) answers `:ok` or `{:deny, text}` under the same rules and the same budgets. A check that
  breaks counts as `:ok`.
* **An event handler** (`handle_event/3`) runs in the module's own process and returns `{:ok, state}`. It may
  call the module API (`Bezgelor.Module.Api`) and the database.
* **Chat commands** (`commands/0`, `command/3`) answer `/c word` with lines of text. They run in the player's
  connection and may use the database; what is for staff asks `Bezgelor.Module.Caller.can?/2`.
* **Settings** are declared in `settings/0` (`:float`, `:integer`, `:boolean`, `:string`, with `default`, `min`,
  `max`, `doc`), set by the owner per realm, and passed to a filter as `ctx.settings`. A module adds new settings
  to its own schema only.
* **Tables.** Migrations in `priv/migrations` run in the Postgres schema `mod_<id>`. A module never changes a
  core table; it reads core data through the `bezgelor_db` contexts.
* **Processes.** `child_spec/1` starts a process under `Bezgelor.Modules.Supervisor` while the module is enabled.
* **Honest data.** A filter that changes a value records itself in the payload (`modifiers`), so reports can tell
  modified play from retail-rate play.
* **Dependencies.** A module depends on `bezgelor_module_api` and `bezgelor_core`, never the other way round;
  core never calls a module.

## Testing

A module's pure logic is tested by calling `filter/3`, `check/3` and `handle_event/3` directly with the payloads of
`Bezgelor.Hooks.Fixtures` (typical examples of every hook payload of the hook API version) and your own.

To test it as the server runs it, `use Bezgelor.ModuleCase, module: MyModule` in a test of `bezgelor_modules` or
`bezgelor_world`:

```elixir
defmodule BezgelorMod.MyBonusTest do
  use Bezgelor.ModuleCase, module: BezgelorMod.MyBonus
  alias Bezgelor.Hooks.Fixtures

  test "a bonus of 50 raises a kill" do
    enable_module(bonus_percent: 50)
    [kill | _] = Fixtures.payloads(:xp_award)
    assert filter(:xp_award, kill).amount == round(kill.amount * 1.5)
  end

  test "disabled, it changes nothing" do
    [kill | _] = Fixtures.payloads(:xp_award)
    assert_unchanged(:xp_award, kill)
  end
end
```

Each test starts with the module compiled in and disabled, in a sandboxed database transaction; what it did to the
registry is undone afterwards. `check(hook, payload)` asks as the game does. `emit(hook, payload)` delivers an event and waits until the module's process has
handled it, returning the process's state. For a check in a running zone ("a solo player's boss has the scaled
health") use `BezgelorWorld.TestHelpers`, as `apps/bezgelor_world/test/bezgelor_world/modules` does.

Show that a test can fail: plant the bug it claims to catch, see it fail, remove the plant.

## `mix bezgelor.module.check <id>`

Checks the manifest, that the server's hook API satisfies the module's, that every declared hook exists and has its
callback and is declared as the kind it is, that every chat command is one word with a line of help, that every setting has a known type and a default inside its own bounds, that the migrations apply and
roll back in a scratch schema, and that the p99 of each filter and check is inside its budget over the fixture payloads. Before
the budgets it brings the module's own schema up to date, as enabling the module does. It fails with the reasons. `scripts/test_all.sh` runs the official modules' tests after `bezgelor_dev` and before the world
suite.
