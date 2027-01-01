defmodule BezgelorWorld.Scripts.GuardianPyralos do
  @moduledoc """
  Guardian Pyralos (Creature2 59543) on top of the tower of Kel Ulgar, Wilderrun: the kill of "The Guardian's Pattern"
  (9478; GitHub #1545). He stands in a pit of lava with six extinguishers (59569) in a ring of 19.5 m round him.

  The client's tables hold a whole kit for the fight ("Raid Key - Fire Elemental", MBC), and no row that says when or in
  which order it is used: his Creature2 names no spell. From the tables (`derived`):

    * **Blaze** (69813): a cone of 40 m under a bar of 3 s, which burns four times from 1.5 s on, half a second apart
      (SpellPhase 17197 to 17203, the damage row's phases 3 to 6). Whoever steps aside is not hit.
    * **Mine Spew** (69832): throws a Lava Mine (59549, `BezgelorWorld.Scripts.GuardianPyralos.LavaMine`).
    * **Summon Heat Wave** (69842): the Heat Wave (59567), a unit whose spell of the same name (69831) burns everyone within
      20 m every 250 ms, without end.
    * **Open Valve** (69853), what an extinguisher does when used, and **Dispel Heat Wave** (69852). Both only signal retail's
      script, so the valve is what puts the Heat Wave out. The circle ends where the valves stand: the way out of the fire is
      the way to them.

  The Heat Wave and the mines burn with their own rows' stats, not with his. Designed (docs/design/designed-values.md,
  "Guardian Pyralos"): every time below, that one valve is enough, and where the Heat Wave stands.
  """
  use BezgelorWorld.Script.Encounter, creature: 59_543

  alias BezgelorWorld.Script.{Context, EncounterSpec}
  alias BezgelorWorld.Scripts.BossKit

  @pyralos 59_543
  @blaze 69_813
  @spew 69_832
  @summon 69_842

  @heat_wave 59_567
  @burn 69_831
  # (Spell4Effects 176273, tickTime)
  @burn_tick_ms 250
  # The middle of the pit, at the height of the extinguishers, where the players stand.
  @middle {3420.512, -555.534, -4242.24}

  @mine 59_549

  # From the Heat Wave's appearing to its fire: a player beside him needs 3 s to the ring of the extinguishers.
  @warning_ms 4_000
  # From the throw to the mine on the ground.
  @flight_ms 1_500

  @doc "His Creature2 id."
  def creature_id, do: @pyralos

  @doc "How long the Heat Wave stands there before it burns (ms)."
  def warning_ms, do: @warning_ms

  @doc "Where the Heat Wave stands."
  def middle, do: @middle

  @doc "His encounter (`BezgelorWorld.Script.EncounterSpec`), for the registry."
  def encounter do
    EncounterSpec.parse_encounter(%{
      name: "Guardian Pyralos",
      creature_id: @pyralos,
      abilities: [
        %{
          name: "Blaze",
          spell4_id: @blaze,
          target: "target",
          first_ms: 6_000,
          every_ms: 18_000,
          jitter_ms: 1_000
        },
        %{
          name: "Mine Spew",
          spell4_id: @spew,
          target: "random_player",
          first_ms: 13_000,
          every_ms: 30_000,
          jitter_ms: 1_000,
          burst: %{count: 3, every_ms: 1_500}
        },
        %{
          name: "Summon Heat Wave",
          spell4_id: @summon,
          target: "self",
          first_ms: 25_000,
          every_ms: 45_000,
          jitter_ms: 1_000
        }
      ]
    })
  end

  # (A round that comes while a Heat Wave burns is left out.)
  @impl true
  def on_timer({:ability, index} = name, data, ctx) do
    case Enum.at(Context.args(ctx).abilities, index) do
      %{spell4_id: @summon, every_ms: round_ms} ->
        if burning?(ctx),
          do: [{:timer, name, round_ms}],
          else: follow(super(name, data, ctx), ctx)

      _ ->
        follow(super(name, data, ctx), ctx)
    end
  end

  def on_timer({:burst, _index, _n} = name, data, ctx), do: follow(super(name, data, ctx), ctx)

  def on_timer(:burn, _data, _ctx) do
    [
      {:cast, {:spawned, :heat_wave}, @burn, {:spawned, :heat_wave},
       [repeat_ms: @burn_tick_ms, quiet_repeats: true]}
    ]
  end

  def on_timer({:mine, _n}, {_, _, _} = at, ctx) do
    [
      {:spawn, @mine, at, [tag: :mines, faction: faction(ctx), keep_height: true, credit: false]}
    ]
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # An extinguisher's valve was opened (`GuardianPyralos.Extinguisher`).
  @impl true
  def on_signal(:valve, _data, ctx) do
    if burning?(ctx),
      do: [{:cancel_timer, :burn}, {:despawn, {:spawned, :heat_wave}}],
      else: :ok
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  # The fight is over, lost or won: its fire and its mines go.
  @impl true
  def on_evade(ctx), do: Encounter.chain(super(ctx), ctx, fn _ctx -> cleared() end)

  @impl true
  def on_death(killer, ctx),
    do: Encounter.chain(super(killer, ctx), ctx, fn _ctx -> cleared() end)

  defp cleared, do: [{:despawn, {:spawned, :heat_wave}}, {:despawn, {:spawned, :mines}}]

  # What comes of a spell he has just cast: the tables' rows only signal it.
  defp follow(result, ctx) do
    Encounter.chain(result, ctx, fn ctx ->
      cond do
        BossKit.cast?(result, @summon) -> heat_wave(ctx)
        BossKit.cast?(result, @spew) -> mine(BossKit.aimed(result, @spew, ctx))
        true -> []
      end
    end)
  end

  defp heat_wave(ctx) do
    [
      {:spawn, @heat_wave, @middle,
       [tag: :heat_wave, faction: faction(ctx), keep_height: true, credit: false]},
      # (it is fire: nothing to fight)
      {:set_flags, {:spawned, :heat_wave},
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:auto_attack, {:spawned, :heat_wave}, false},
      {:timer, :burn, @warning_ms}
    ]
  end

  defp mine(%{position: {_, _, _} = at}),
    do: [{:timer, {:mine, System.unique_integer([:positive])}, @flight_ms, at}]

  defp mine(_nobody), do: []

  defp burning?(ctx),
    do: ctx |> Context.spawned(:heat_wave) |> Enum.any?(&(Context.creature(ctx, &1) != nil))

  defp faction(ctx), do: (Context.owner(ctx) || %{})[:faction]
end
