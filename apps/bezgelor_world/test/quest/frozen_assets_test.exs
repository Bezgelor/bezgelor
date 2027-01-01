defmodule BezgelorWorld.Quest.FrozenAssetsTest do
  @moduledoc """
  Frozen Assets (7081 Dominion, 7082 Exile; Northern Wastes; GitHub #2486, reports 2978 and 3239): "Freeze Spybots
  and Beacons in Ghostpyre Plains" (ActivateTargetGroup, count 8) stayed at 0/8. The units have no activate spell;
  the quest's squirt gun is Spell4 38083 (Exile 38065) "Water Spout", which no table gives the player and whose cast
  group holds the same creatures. It is the step's ability on the quest tracker (`tools/quest_zone_abilities.py`,
  eleventh rule).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}

  @world 1658
  # {quest, objective, spell, faction, a bot and its place, a beacon and its place} (creature_spawns_jabbithole.json)
  @sides [
    {7081, 12_978, 38_083, 166, {34_020, {-28_286.0, -731.5, -28_968.0}},
     {34_022, {-28_228.0, -727.5, -28_947.0}}},
    {7082, 12_979, 38_065, 167, {34_021, {-28_300.0, -740.5, -29_167.0}},
     {34_023, {-28_268.0, -739.5, -29_077.0}}}
  ]

  test "the squirt gun is on the tracker while the step is open" do
    for {quest, objective, spell, _faction, _bot, _beacon} <- @sides do
      assert ZoneAbilities.spell_for(objective) == spell
      assert ZoneAbilities.radius(spell) == 10.0

      log = &QuestLog.new([%{id: quest, state: 1, flags: 2, objectives: [&1], reset: nil}])
      assert {spell, objective} in Abilities.wanted(log.(0))
      refute Abilities.allowed?(log.(8), spell)
    end
  end

  test "a spell for the dead is no ability of a step on living units" do
    # Spell4 33888 "Q6515 - Moodie Device" has the rule's shape and asks for a dead target (its
    # spell4ConditionsIdTarget is 16; our extracted spells don't carry that column, the generator reads the client's).
    assert {:ok, %{base_spell_id: 19_864}} = Store.get(:spells, 33_888)

    assert {:ok, %{conditionMask: mask, conditionValue: value}} =
             Store.get_spell4_conditions(16)

    assert Bitwise.band(Bitwise.band(mask, value), 1) == 1
    assert ZoneAbilities.objectives_of(33_888) == []
  end

  for {{quest, _objective, _spell, _faction, _bot, _beacon} = side, index} <-
        Enum.with_index(@sides) do
    @side side
    @index index
    test "#{quest}: a spout on a bot and one on a beacon both count, and each is seen frozen before it goes" do
      {quest, _objective, spell, faction, bot, beacon} = @side
      id = 75_500 + @index + 10 * System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0], reset: nil})

      zone =
        start_zone(
          world_id: @world,
          instance_id: 850_000 + System.unique_integer([:positive]),
          load_timeout: 60_000
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: beside(bot),
          health: 1_000_000,
          character: [level: 50, faction_id: faction]
        )

      stored = fn -> get_in(MemoryStore.dump(id), [:quests, quest, :objectives]) end

      for {{creature, at} = unit, count} <- [{bot, 1}, {beacon, 2}] do
        Instance.player_moved(zone, guid, beside(unit), nil)
        assert [%{entity: %{guid: target}} | _] = creatures_of(zone, creature, at, 5.0)

        # The spell has a 5 s cooldown: press until the cast goes off.
        assert eventually(
                 fn ->
                   Instance.cast_objective_ability(zone, guid, %{
                     spell4_id: spell,
                     target_id: target,
                     client_cast_id: count
                   })

                   stored.() == [count]
                 end,
                 15_000
               ),
               "#{creature}: #{inspect(stored.())}"

        # The spell's ice stays on the unit until its DespawnUnit, 5 s later.
        assert ZoneAbilities.leaves_after_ms(spell) == 5_000
        refute gone?(zone, target)
        refute_received {:connection_message, {:hide_creature, ^target}}
        assert eventually(fn -> gone?(zone, target) end, 15_000), "#{creature} leaves"
      end

      assert script_errors(zone) == []
    end
  end

  defp gone?(zone, unit), do: match?(%{despawned: true}, Instance.get_creature(zone, unit))

  defp beside({_creature, {x, y, z}}), do: {x + 3.0, y, z}
end
