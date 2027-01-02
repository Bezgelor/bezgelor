# Server modules

A module is a Mix app that changes how the server behaves without patching core: an XP multiplier, a scaling
rule, a bot. Operators compile the modules they want into their build and switch them on per realm from the
admin portal. A module that is switched off is never called, and a call site that no module uses costs one
`:persistent_term` read.

This page covers what exists today (hook API 1.0.0). It grows with the hooks.

## What is there

| App | What |
|---|---|
| `apps/bezgelor_module_api` | `Bezgelor.Module` (the behaviour), the hook payload structs, `Bezgelor.Hooks` (the dispatch the game calls) and the settings schema. A module depends on this app. |
| `apps/bezgelor_modules` | The registry `Bezgelor.Modules`: which modules are compiled in, which a realm has enabled, their settings, and the dispatch table. |
| `apps/bezgelor_mod_*` | The modules themselves. `bezgelor_mod_xp_rates` is the first. |
| `config/modules.exs` | The manifest: the modules compiled into this build. |

Hooks in 1.0.0: **`xp_award`** (a filter, called from `PlayerQuests.grant_xp/3` before the entitlement and
rested bonuses; GM grants are never offered).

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

1. Create `apps/bezgelor_mod_<name>` with a `mix.exs` like the XP rates module's (it depends on
   `bezgelor_module_api` and `bezgelor_core`).
2. Add it to `config/modules.exs`, and to the `applications` of the release in the root `mix.exs`.
3. Enable it in the admin portal, or from a console: `Bezgelor.Modules.enable(:xp_rates)`.

Optional callbacks: `settings/0`, `filter/3`, `on_enable/1`, `on_disable/1`, `on_settings_changed/2`, and
`child_spec/1` for a module's own processes (started under `Bezgelor.Modules.Supervisor`).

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

The admin page and the player portal's list of active modules, the command registry, the events and
contributions hook kinds, the module test kit and `mix bezgelor.module.check`, and the other hooks. See the
issue [#2252](https://github.com/jrimmer/bezgelor/issues/2252) for the stage plan.
