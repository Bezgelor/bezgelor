defmodule BezgelorWorld.Zone.AggroScanCacheTest do
  @moduledoc """
  The idle tick's aggro scan keeps what it learns of a creature that does not change while the creature
  stands there (`CreatureCombat.with_aggro_scan/1`: its attack, whether it is a scene unit, a still unit or a
  unit that holds its fire, its hit radius), and it no longer builds the creature's full spell unit (every
  property of its level) to read six fields of it (`Spell.Unit.aggro_fields/1`).

  Zone 51/1 on production, 2026-12-07: the once-a-second tick of about 28,000 creatures took 90 to 240 ms
  with 9 to 15 players in the zone.

  These tests hold the scan's decisions IDENTICAL with and without the kept facts: for a table of cases with
  known answers, for every third creature of world 51 as the zone spawns it against seven groups of players,
  with script flags, and after a kept fact goes stale.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{CorpseFall, CreatureCombat, Creatures}

  @exile 167
  @dominion 166
  @celestion 51
  @ellevar 22
  @everstar 990

  defp player(faction, offset, opts \\ []) do
    %{
      position: offset,
      hit_radius: 1.0,
      faction: faction,
      level: Keyword.get(opts, :level, 11),
      alive?: true,
      stealthed?: Keyword.get(opts, :stealthed?, false),
      connection: nil,
      world_id: Keyword.get(opts, :world_id)
    }
  end

  defp shift({x, y, z}, dx), do: {x + dx, y, z}

  # The groups of players set around a creature standing at `p`.
  defp groups(p) do
    w = [world_id: @celestion]

    [
      exile_close: %{10 => player(@exile, shift(p, 3.0), w)},
      dominion_close: %{10 => player(@dominion, shift(p, 3.0), w)},
      exile_at_notice_edge: %{10 => player(@exile, shift(p, 11.5), w)},
      exile_far: %{10 => player(@exile, shift(p, 30.0), w)},
      exile_level_50: %{10 => player(@exile, shift(p, 3.0), [level: 50] ++ w)},
      both_sides: %{10 => player(@exile, shift(p, 9.0), w), 11 => player(@dominion, shift(p, -4.0), w)},
      exile_stealthed: %{10 => player(@exile, shift(p, 3.0), [stealthed?: true] ++ w)}
    ]
  end

  defp decisions(c) do
    p = c.entity.position
    for {name, players} <- groups(p), do: {name, CreatureCombat.aggro_target(c, players, p)}
  end

  # The captured spawn of `creature_id` in `world_id`, as an idle creature's state.
  defp captured(world_id, creature_id) do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(world_id)
    spawn = Enum.find(spawns, &(&1.creature_id == creature_id))
    assert spawn, "no captured spawn of #{creature_id} in world #{world_id}"

    %{
      entity: %Entity{
        guid: 1,
        type: :creature,
        creature_id: creature_id,
        display_info: spawn.display_info,
        faction: spawn.faction1,
        level: 11,
        position: {0.0, 0.0, 0.0},
        health: 1000,
        max_health: 1000
      },
      ai: AI.new({0.0, 0.0, 0.0}, wander_enabled: false),
      spawn_def: %{faction1: spawn.faction1, faction2: spawn.faction2, entity_type: 0}
    }
  end

  defp scripted(c, flags), do: Map.put(c, :script_flags, flags)

  # World 51 as the zone spawns it: every third creature, by guid.
  setup_all do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@celestion))

    sample =
      cs.creatures
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.take_every(3)
      |> Enum.map(&elem(&1, 1))

    %{sample: sample}
  end

  describe "a table of cases" do
    # {what, creature, players, expected}
    defp table do
      shellback = captured(@ellevar, 30_149)
      dummy = captured(@everstar, 30_006)
      striker = captured(@celestion, 23_679)
      at = {0.0, 0.0, 0.0}

      [
        {"model-less hostile, player close", shellback, %{10 => player(@dominion, {3.0, 0.0, 0.0})}, 10},
        {"model-less hostile, player out of range", shellback, %{10 => player(@dominion, {40.0, 0.0, 0.0})}, nil},
        {"model-less, own faction's player", shellback, %{10 => player(@exile, {3.0, 0.0, 0.0})},
         if(BezgelorWorld.Faction.disposition(shellback.spawn_def.faction1, @exile) == :hostile, do: 10)},
        {"model-less, trivial to the player", shellback, %{10 => player(@dominion, {3.0, 0.0, 0.0}, level: 50)}, nil},
        {"model-less, stealthed player", shellback, %{10 => player(@dominion, {3.0, 0.0, 0.0}, stealthed?: true)}, nil},
        {"nearest of two", shellback,
         %{10 => player(@dominion, {9.0, 0.0, 0.0}), 11 => player(@dominion, {4.0, 0.0, 0.0})}, 11},
        {"still unit (target dummy)", dummy, %{10 => player(@exile, {3.0, 0.0, 0.0})}, nil},
        {"still unit, scripted", scripted(dummy, %{}), %{10 => player(@dominion, {3.0, 0.0, 0.0})},
         CreatureCombat.aggro_target(scripted(dummy, %{}), %{10 => player(@dominion, {3.0, 0.0, 0.0})}, at)},
        {"scene unit (Stormwing Striker)", striker, %{10 => player(@exile, {3.0, 0.0, 0.0})}, nil},
        {"scene unit, scripted", scripted(striker, %{}), %{10 => player(@exile, {3.0, 0.0, 0.0})}, 10},
        {"scripted passive", scripted(shellback, %{passive: true}), %{10 => player(@dominion, {3.0, 0.0, 0.0})}, nil},
        {"scripted range", scripted(shellback, %{aggro_range: 30.0}), %{10 => player(@dominion, {25.0, 0.0, 0.0})}, 10},
        {"corpse", put_in(shellback, [:spawn_def, :corpse], true), %{10 => player(@dominion, {3.0, 0.0, 0.0})}, nil},
        {"line of sight in world 51", striker |> scripted(%{}),
         %{10 => player(@exile, {3.0, 0.0, 0.0}, world_id: @celestion)}, 10}
      ]
    end

    test "each case has its known answer, with and without the kept facts" do
      for {what, c, players, expected} <- table() do
        at = {0.0, 0.0, 0.0}
        assert CreatureCombat.aggro_target(c, players, at) == expected, "#{what}: uncached"
        assert CreatureCombat.aggro_target(CreatureCombat.with_aggro_scan(c), players, at) == expected, "#{what}: kept"
      end
    end
  end

  describe "world 51 as the zone spawns it" do
    test "every decision is the same with the kept facts", %{sample: sample} do
      results =
        for c <- sample do
          kept = CreatureCombat.with_aggro_scan(c)
          assert decisions(kept) == decisions(c), "creature #{c.entity.creature_id} at #{inspect(c.entity.position)}"
          {c, decisions(c)}
        end

      # Not a vacuous sweep: creatures aggro, model-less ones among them, and the sample holds flyers.
      aggroed = for {c, ds} <- results, Enum.any?(ds, fn {_, t} -> t != nil end), do: c
      assert length(aggroed) > 100

      assert Enum.any?(aggroed, fn c ->
               match?({:ok, %{model_info_id: 0}}, Store.get(:creatures, c.entity.creature_id))
             end)

      assert Enum.any?(sample, &CorpseFall.flyer?(&1.entity.creature_id))
    end

    test "scripted variants decide the same with the kept facts", %{sample: sample} do
      for c <- Enum.take_every(sample, 5),
          flags <- [%{}, %{aggressive: true}, %{passive: true}, %{aggro_range: 25.0}] do
        c = scripted(c, flags)
        assert decisions(CreatureCombat.with_aggro_scan(c)) == decisions(c)
      end
    end

    test "a spawn's own hit radius is the light view's too, as in the full unit", %{sample: sample} do
      for c <- Enum.take(sample, 3) do
        c = Map.update!(c, :spawn_def, fn sd -> Map.put(sd || %{}, :hit_radius, 8.0) end)
        light = Unit.aggro_fields(c)
        assert light.hit_radius == 8.0
        assert light == Map.take(Unit.from_creature(c), Map.keys(light))
        assert Unit.aggro_fields(c, 1.5).hit_radius == 8.0
      end
    end

    test "the light view of a creature equals the same fields of its full spell unit", %{sample: sample} do
      for c <- Enum.take_every(sample, 4) do
        light = Unit.aggro_fields(c)
        assert light == Map.take(Unit.from_creature(c), Map.keys(light))
      end
    end
  end

  describe "a kept fact that goes stale" do
    test "is worked out again when the creature's faction, display, script or spawn changes" do
      c = CreatureCombat.with_aggro_scan(captured(@ellevar, 30_149))
      players = %{10 => player(@dominion, {3.0, 0.0, 0.0}), 11 => player(@exile, {5.0, 0.0, 0.0})}
      at = {0.0, 0.0, 0.0}

      for changed <- [
            # Friendly to the Dominion now.
            put_in(c, [:spawn_def, :faction1], @dominion) |> put_in([:spawn_def, :faction2], @dominion),
            put_in(c.entity.display_info, 0),
            scripted(c, %{}),
            scripted(c, %{passive: true}),
            put_in(c, [:spawn_def, :stand_in], true),
            put_in(c, [:spawn_def, :corpse], true),
            put_in(c.entity.creature_id, 30_006),
            Map.put(c, :pet_attack, 0)
          ] do
        fresh = Map.delete(changed, :aggro_scan)
        assert CreatureCombat.aggro_target(changed, players, at) == CreatureCombat.aggro_target(fresh, players, at)
        assert CreatureCombat.combatant?(changed) == CreatureCombat.combatant?(fresh)
      end
    end
  end
end
