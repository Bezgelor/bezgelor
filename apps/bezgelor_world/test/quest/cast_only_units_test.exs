defmodule BezgelorWorld.Quest.CastOnlyUnitsTest do
  @moduledoc """
  Steps on units the client lets the player neither press nor cast anything at but the quest's own spell (GitHub
  #923): no activate spell, and Creature2 flags bit 0 (Spell4CastResult 89 unless the spell's cast group holds the
  unit). Their spell is on the quest tracker (`tools/quest_zone_abilities.py`, twelfth rule); no table gives it to
  the player. One quest of each shape is played in its own zone:

    * Freebot Refuel (8166, Murkmire): the spell activates the freebot and also advances the quest 3 s later;
    * Due Process (5386, Whitevale, Dominion): only server signals, a range of 1 m, `data` an unrelated creature;
    * Researcher Rescue (7881, Farside, Dominion): only server signals, an instant cast at 30 m;
    * Last Man Standing (5026, Whitevale, Exile): a stun, server signals and the quest's own advance, no tooltip;
    * Survival of the Fittest (3295, Deradune, Dominion; report 1675): a blow that damages its unit, count 1;
    * Rocket Rescue (7880, Exile), 7881's twin with researchers of its own (both from the drop to the hand-in:
      `BezgelorWorld.Quest.EmergencyJetpacksTest`);
    * Overgrowth (7858, Exile) and Taming The Forest (7859, Dominion), Farside: a plant (EntityType Simple), a 1.5 s
      cast at 25 m with a cooldown of 10 s.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, QuestLog, ZoneAbilities}

  # {quest, objective, spell, reach in metres}
  @links [
    {3295, 4282, 8298, 5.0},
    {5026, 7180, 29_093, 5.0},
    {5386, 7942, 30_042, 5.0},
    {6215, 9447, 32_541, 5.0},
    {7658, 13_944, 40_662, 10.0},
    {7858, 14_227, 43_886, 25.0},
    {7859, 14_383, 43_886, 25.0},
    {7880, 14_283, 43_968, 30.0},
    {7881, 14_502, 43_968, 30.0},
    {8166, 14_953, 42_691, 10.0}
  ]

  # {quest, world, spell, faction, units of the step and their spawn places}
  @played [
    {3295, 22, 8298, 166, [{10_125, {-5871.352, -999.2026, -913.2273}}]},
    {5026, 51, 29_093, 167,
     [
       {20_444, {4626.848, -936.5137, -636.7623}},
       {20_444, {4685.923, -936.0375, -632.6235}}
     ]},
    {8166, 51, 42_691, 167,
     [{41_906, {3495.688, -928.625, 2847.703}}, {41_906, {3511.396, -928.625, 2836.29}}]},
    {5386, 51, 30_042, 166,
     [{22_875, {1724.5, -997.09, -141.5}}, {22_581, {1724.5, -996.94, -147.5}}]},
    {7881, 1421, 43_968, 166,
     [{40_049, {4381.772, -964.782, -1940.364}}, {40_049, {4400.066, -964.782, -1925.775}}]},
    {7880, 1421, 43_968, 167,
     [{38_850, {4465.0, -938.5, -1210.0}}, {38_850, {4293.0, -939.5, -1251.0}}]},
    {7858, 1421, 43_886, 167,
     [{44_283, {1925.0, -922.5, -1426.0}}, {44_283, {1934.0, -920.5, -1453.0}}]},
    {7859, 1421, 43_886, 166,
     [{44_283, {1925.0, -922.5, -1426.0}}, {44_283, {1934.0, -920.5, -1453.0}}]}
  ]

  test "every link names a step whose units only its spell can be cast at" do
    for {quest, objective, spell, reach} <- @links do
      assert ZoneAbilities.spell_for(objective) == spell, "objective #{objective}"
      assert ZoneAbilities.radius(spell) == reach, "spell #{spell}"

      {:ok, info} = Info.get(quest)
      assert %{type: 5, target_group: group} = Enum.find(info.objectives, &(&1.id == objective))
      units = BezgelorData.Paths.target_group_creatures(group)
      assert units != [], "objective #{objective}"

      for id <- units do
        {:ok, creature} = Store.get_creature_full(id)
        assert (creature.flags &&& 1) == 1, "creature #{id}"

        for i <- 0..3,
            do: assert((Map.get(creature, :"spell4IdActivate0#{i}") || 0) == 0, "creature #{id}")
      end
    end
  end

  test "a step whose units the player fights is no such step: its tool leaves the unit in view" do
    # Conservation Efforts (5881), Nanite Negation (5395), Get Along Little Dawngrazer (7191): the rule for units the
    # player can fight (`BezgelorWorld.Quest.ToolOnlyStepsTest`). Those of this file go as they are used, but for the
    # specialist of Outing the Mole (7658): scanned, he stays to be killed (`BezgelorWorld.Quest.OutingTheMoleTest`).
    for objective <- [8855, 8965, 8966, 7961, 13_189] do
      refute ZoneAbilities.spends_unit?(ZoneAbilities.spell_for(objective)),
             "objective #{objective}"
    end

    for {quest, objective, spell, _reach} <- @links do
      assert ZoneAbilities.spends_unit?(spell) == (quest != 7658), "objective #{objective}"
    end

    # Insult to Injury (9308): insult, then kill.
    assert ZoneAbilities.spell_for(17_793) == nil
  end

  test "a spell that advances its own step too leaves the count to the unit" do
    for quest <- [5026, 8166], do: assert(ZoneAbilities.counted_by_unit?(quest, 0))
    refute ZoneAbilities.counted_by_unit?(8166, 1)
    for quest <- [5386, 7881], do: refute(ZoneAbilities.counted_by_unit?(quest, 0))
  end

  for {{quest, _world, _spell, _faction, _units} = played, index} <- Enum.with_index(@played) do
    @case played
    @index index
    test "#{quest}: a cast at a unit counts that unit, once" do
      {quest, world, spell, faction, units} = @case
      id = 75_900 + @index + 10 * System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      {:ok, info} = Info.get(quest)
      none = Enum.map(info.objectives, fn _ -> 0 end)
      entry = %{id: quest, state: 1, flags: 2, objectives: none, reset: nil}
      MemoryStore.save_quest(id, entry)
      assert Abilities.allowed?(QuestLog.new([entry]), spell)

      zone =
        start_zone(
          world_id: world,
          instance_id: 860_000 + System.unique_integer([:positive]),
          load_timeout: 60_000
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: units |> hd() |> elem(1),
          health: 1_000_000,
          character: [level: 50, faction_id: faction]
        )

      # Looked up at once, near their places: the captives are hostile to the Dominion and may move.
      targets = Enum.map(units, &unit(zone, &1))
      assert targets == Enum.uniq(targets)
      count = fn -> id |> MemoryStore.dump() |> get_in([:quests, quest, :objectives]) |> hd() end

      for {{target, {_creature, at}}, n} <- targets |> Enum.zip(units) |> Enum.with_index(1) do
        # Pressed again until the spell's cooldown is over.
        assert eventually(
                 fn ->
                   stand_by(zone, guid, target, at)
                   cast(zone, guid, spell, target, n)
                   eventually(fn -> count.() == n end, 4_000)
                 end,
                 20_000
               ),
               "#{quest}: #{count.()} after unit #{n}"

        # Refuel's own advance comes 3 s after its cast: the freebot has counted already.
        refute eventually(fn -> count.() != n end, 4_500), "#{quest}: #{count.()} after unit #{n}"
      end

      assert script_errors(zone) == []
    end
  end

  # The ability marks the unit it was cast at, and its target condition refuses a marked one (GitHub #4034: the mark
  # stayed for good, so each unit was used once, by the first player, and by nobody after). The hooligans of 5026 have a
  # script that takes them away and back (`bar_hooligans_test.exs`).
  for quest <- [7880] do
    @case List.keyfind(@played, quest, 0)
    test "#{quest}: a unit one player has used is there for the next, and counts once for each" do
      {quest, world, spell, faction, [{_creature, at} = place | _]} = @case

      assert is_integer(Map.get(Store.get_spell4_casting(spell), :prerequisiteIdTargetCast)),
             "Spell4Casting.json is an old extraction without the cast conditions: extract the tables again"

      zone =
        start_zone(
          world_id: world,
          instance_id: 860_000 + System.unique_integer([:positive]),
          load_timeout: 60_000
        )

      [first, second, third] = for _ <- 1..3, do: holder(zone, quest, faction, at)
      target = unit(zone, place)

      assert use_until_counted(zone, first, spell, target, at)

      for {player, which} <- [{second, "second"}, {third, "third"}] do
        assert use_until_counted(zone, player, spell, target, at),
               "the #{which} player cannot use the unit"
      end

      # Once for each player, also when the unit is free again.
      assert eventually(fn -> marks(zone, target) == [] end, 30_000), "the mark stayed"
      stand_by(zone, first.guid, target, at)
      cast(zone, first.guid, spell, target, 90)
      refute eventually(fn -> first.count.() != 1 end, 4_000), "it counted twice for one player"

      assert script_errors(zone) == []
    end
  end

  # A player on the quest, and what the step has counted.
  defp holder(zone, quest, faction, at) do
    id = 77_900 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, info} = Info.get(quest)
    none = Enum.map(info.objectives, fn _ -> 0 end)
    MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: none, reset: nil})

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        health: 1_000_000,
        character: [level: 50, faction_id: faction]
      )

    count = fn -> id |> MemoryStore.dump() |> get_in([:quests, quest, :objectives]) |> hd() end
    %{guid: guid, count: count}
  end

  # Pressed again until it counts: the spell has a cooldown and the unit may still lie there.
  defp use_until_counted(zone, player, spell, target, at) do
    eventually(
      fn ->
        stand_by(zone, player.guid, target, at)
        cast(zone, player.guid, spell, target, System.unique_integer([:positive]))
        eventually(fn -> player.count.() == 1 end, 1_500)
      end,
      12_000
    )
  end

  # The lasting rows the ability has left on the unit.
  defp marks(zone, target) do
    auras = zone |> Instance.get_creature(target) |> Map.get(:auras, %{})

    for {_, %{type: 0x11, spell4_id: spell}} <- auras,
        spell in [29_093, 43_968],
        do: spell
  end

  defp cast(zone, guid, spell, target, cast_id) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: spell,
      target_id: target,
      client_cast_id: cast_id
    })

    _ = Instance.info(zone)
  end

  # The creature nearest its spawn place.
  defp unit(zone, {creature, at}) do
    assert [_ | _] = found = creatures_of(zone, creature, at, 6.0)
    Enum.min_by(found, &distance(&1.entity.position, at)).entity.guid
  end

  # 3 m from the unit, wherever it is now: inside the shortest reach (5 m), outside the Shock Collar's own 1 m.
  defp stand_by(zone, guid, target, at) do
    %{entity: %{position: {x, y, z}}} =
      zone
      |> Instance.creatures_in_range(at, 60.0, true)
      |> Enum.find(&(&1.entity.guid == target))

    Instance.player_moved(zone, guid, {x + 3.0, y, z}, nil)
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
