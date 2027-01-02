defmodule BezgelorWorld.Scripts.PoppinPustules do
  @moduledoc """
  The Parasitic Pustules (Creature2 50462) of Poppin' Pustules (challenge 992, "Kill Parasitic Pustules in the Phagelabs
  without getting blinded"), Western Grimvault.

  A pustule is part of the growth on the labs' floor: it stays where it is, does not fight and drops no loot. When it is
  killed it pops: "Popped Pustule" (Spell4 49984) fills a circle of 6 m round it in 1 s, and whoever still stands in it is
  blinded for 5 s (all from the client's tables). A retail recording shows the white screen after each pop
  (https://www.youtube.com/watch?v=_tJ8lKW15zE&t=1559).

  The dead cast nothing, so an invisible unit (Creature2 56572) casts it on the pustule's spot. Where the 48 pustules
  stand is our choice (`designed_scenery.json`; docs/design/designed-values.md, "Poppin' Pustules").
  """
  use BezgelorWorld.Script, creature: [50_462], name: "PoppinPustules"

  alias BezgelorWorld.Script.Context

  @popped 49_984
  @invisible 56_572
  @faction 1303
  # (the cast's 1 s, and a second for the client to draw its end)
  @gone_ms 2_000

  @doc "Popped Pustule (Spell4)."
  def popped, do: @popped

  @impl true
  def on_add_to_map(_ctx) do
    [
      {:set_flags, :self, %{passive: true, stationary: true, no_loot: true}},
      {:auto_attack, :self, false}
    ]
  end

  @impl true
  def on_death(_killer, ctx) do
    case Context.owner(ctx) do
      %{position: position, level: level} ->
        burst = {:spawned, tag(ctx)}

        [
          {:spawn, @invisible, position,
           %{tag: tag(ctx), level: level, faction: @faction, keep_height: true}},
          {:set_flags, burst,
           %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
          {:auto_attack, burst, false},
          {:cast, burst, @popped, burst},
          {:timer, :burst_gone, @gone_ms}
        ]

      _ ->
        :ok
    end
  end

  @impl true
  def on_timer(:burst_gone, _data, ctx), do: [{:despawn, {:spawned, tag(ctx)}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # Two pustules that die together have a unit each.
  defp tag(ctx), do: {:pustule_burst, ctx.owner}
end
