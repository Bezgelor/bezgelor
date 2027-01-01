defmodule BezgelorWorld.Zone.FirestormTankAttackTest do
  @moduledoc """
  The Firestorm Tank of Fort Firestorm (Everstar Grove, Creature2 27575, public event 252) fights.

  Report 3555 (issue 3122): it did nothing at all. Its Creature2 row names no model info, and its
  display (24662) draws a model of the Prop folder, so it was an object that never fights, although
  its reference ability list names "[AUTO-ATTACK](ct) Dominion Tank - Bombardment" (35716). A creature
  with a model info already fired its listed auto-attack in that case (the Exile Turret, issue 1065).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.CreatureCombat

  @everstar_grove 990
  @tank 27_575
  @bombardment 35_716
  @spawn {620.2628, -948.4663, -3428.38}
  @exile 167
  @dominion 166
  @player 10

  # The tank's captured spawn, or a unit of `creature_id` with the display its Creature2 row draws.
  defp unit(creature_id, spawn \\ %{}) do
    {:ok, row} = Store.get(:creatures, creature_id)

    display =
      Map.get(spawn, :display_info) ||
        Store.display_info_for_group(Map.get(row, :display_group_id) || 0)

    %{
      entity: %Entity{
        guid: 1,
        type: :creature,
        creature_id: creature_id,
        display_info: display,
        faction: Map.get(spawn, :faction1, 170),
        level: 6,
        position: {0.0, 0.0, 0.0},
        health: 1000,
        max_health: 1000
      },
      ai: AI.new({0.0, 0.0, 0.0}, wander_enabled: false),
      spawn_def: %{
        faction1: Map.get(spawn, :faction1, 170),
        faction2: Map.get(spawn, :faction2, 170),
        entity_type: 0
      }
    }
  end

  defp tank do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(@everstar_grove)
    assert [spawn] = Enum.filter(spawns, &(&1.creature_id == @tank))
    unit(@tank, spawn)
  end

  # 10.5 m from its centre is within its notice (12 m) and its reach (5 m from body to body: 11 m).
  defp players(faction, distance \\ 10.5),
    do: %{
      @player => %{
        position: {distance, 0.0, 0.0},
        hit_radius: 1.0,
        faction: faction,
        level: 6,
        alive?: true,
        connection: nil
      }
    }

  test "it attacks an Exile who comes near, and leaves the Dominion alone" do
    assert CreatureCombat.combatant?(tank())
    assert CreatureCombat.aggro_target(tank(), players(@exile), {0.0, 0.0, 0.0}) == @player
    assert CreatureCombat.aggro_target(tank(), players(@dominion), {0.0, 0.0, 0.0}) == nil
  end

  test "a player 13 m from its centre, 1 m from touching it, is left alone" do
    assert CreatureCombat.aggro_target(tank(), players(@exile, 13.0), {0.0, 0.0, 0.0}) == nil
  end

  # The spell reaches 50 m, but a creature that shoots comes as close as its shortest-ranged ability needs, and its
  # Pulse Burst (34967) reaches 5 m (`CreatureCombat.standoff/5`).
  test "it does not bombard from afar: it drives to a player 30 m away" do
    c = tank()
    c = CreatureCombat.entered_combat(%{c | ai: AI.enter_combat(c.ai, @player)}, {0.0, 0.0, 0.0})
    {c, casts} = CreatureCombat.tick(c, players(@exile, 30.0), 100_000)

    assert casts == []
    assert %{to: {x, _, _}} = c.move
    assert x > 15.0
  end

  test "it swings its Bombardment, no more often than every 2.5 s" do
    c = tank()
    c = CreatureCombat.entered_combat(%{c | ai: AI.enter_combat(c.ai, @player)}, {0.0, 0.0, 0.0})

    # 10 s in steps of the zone's combat tick.
    {_c, casts} =
      Enum.reduce(0..40, {c, []}, fn i, {c, acc} ->
        now = 100_000 + i * 250
        {c, casts} = CreatureCombat.tick(c, players(@exile), now)
        {c, acc ++ for({_, %{spell4_id: @bombardment}} <- casts, do: now)}
      end)

    assert length(casts) >= 2
    assert casts |> Enum.chunk_every(2, 1, :discard) |> Enum.all?(fn [a, b] -> b - a >= 2_500 end)
  end

  test "no other creature drawn as an object starts to fight" do
    objects =
      for id <- Map.keys(CreatureAbilities.index()),
          {:ok, %{model_info_id: 0} = row} <- [Store.get(:creatures, id)],
          display = Store.display_info_for_group(Map.get(row, :display_group_id) || 0),
          Store.get_display_auto_attack(display) == 0,
          do: id

    # Eggs, hazards, spawners, invisible units, a turret to repair...
    assert length(objects) > 40
    assert Enum.filter(objects, &CreatureCombat.combatant?(unit(&1))) == [@tank]
  end

  test "in Everstar Grove the tank bombards a player who comes near" do
    zone =
      start_zone(
        world_id: @everstar_grove,
        instance_id: 914_000 + System.unique_integer([:positive])
      )

    assert [%{entity: %{guid: tank}}] = creatures_of(zone, @tank, @spawn, 30.0)

    conn = connection()
    CreatureViewers.add(tank, conn)
    on_exit(fn -> CreatureViewers.remove(tank, conn) end)

    player =
      enter(zone, conn,
        position: {900.0, -948.4, -3402.8},
        health: 100_000,
        character: [level: 6]
      )

    {x, y, z} = @spawn
    Instance.player_moved(zone, player, {x + 10.5, y, z}, {0.0, 0.0, 0.0})

    await_spell_start(@bombardment, 10_000)
  end
end
