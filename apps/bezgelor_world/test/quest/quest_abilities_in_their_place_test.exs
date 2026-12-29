defmodule BezgelorWorld.Quest.QuestAbilitiesInTheirPlaceTest do
  @moduledoc """
  Four quest abilities work where their quest is and on whom it is about: the flamethrowers of And Don't Come Back (6941)
  and Tinder (6904) in the quest's zone (`BezgelorWorld.Quest.Abilities.fires_in?/2`), the club of Survival of the Fittest
  (3295) and the device of Abandoned Tech (6540) at the units of the client's cast group (`BezgelorWorld.Spell.CastGroups`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3, view: 2]

  alias BezgelorData.{Paths, ZoneMap}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, QuestLog, StepForms}
  alias BezgelorWorld.Spell.CastGroups
  alias BezgelorWorld.ZoneMapFixture

  @at {2783.8, -986.4, -1663.6}
  @exile 167
  @dominion 166
  # QuestTestIsland: a small real world with no creature spawns.
  @island 625

  # {quest, progress, ability, {a creature it burns, its faction}, side, an area of the quest's zone, the zone}
  @flames [
    {6941, [0, 0], 36_077, {32_659, 537}, @dominion, 1668, 1664},
    {6904, [1, 0], 39_991, {32_497, 740}, @exile, 1757, 1675}
  ]

  # The map markers of the steps with the two abilities (WorldLocation2 25132; 25478, 25479, 25480) and their areas.
  @markers [
    {36_077, 1629, {1046.6, -843.3, 974.8}, 1668},
    {39_991, 51, {3809.8, -844.2, -2452.6}, 1757},
    {39_991, 51, {3618.1, -844.2, -2563.9}, 1743},
    {39_991, 51, {3373.7, -899.3, -2756.3}, 1741}
  ]

  # {quest, progress, ability, TargetGroup, {a unit of it, its faction}, side}
  @aimed [
    {3295, [0], 8_298, 890, {10_125, 377}, @dominion},
    {6540, [1, 0], 33_961, 3353, {27_857, 233}, @dominion}
  ]
  # The mutated Cuboar, no unit of either step.
  @stranger {26_252, 409}

  test "the flamethrowers fire in their quest's zone and the areas inside it only" do
    for {_quest, _progress, spell, _creature, _side, area, zone} <- @flames do
      assert Abilities.fires_in?(spell, zone)
      assert Abilities.fires_in?(spell, area)
      # Thayd, Southern Grimvault, all of Celestion, and nobody knows where.
      for other <- [122, 2067, 248, nil],
          do: refute(Abilities.fires_in?(spell, other), "#{spell} in #{inspect(other)}")
    end
  end

  test "every marker of their steps is inside" do
    for {spell, world, position, area} <- @markers do
      assert Abilities.fires_in?(spell, area)
      # (the area as the zone works it out: its own map first, else what the client told)
      assert Abilities.fires_in?(spell, StepForms.area(ZoneMap.zone_at(world, position), area))
    end
  end

  # One zone a test, here and below: the second zone a test starts has no database.
  for {_, _, spell, _, _, _, _} = flame <- @flames do
    @flame flame

    test "the flamethrower #{spell} burns a creature of its step in its zone" do
      {quest, progress, spell, creature, side, area, _zone} = @flame
      hit = stand(quest, progress, side, [creature], world_zone_id: area)
      [target] = hit.units
      press(hit, spell, target)
      assert eventually(fn -> health(hit, target) < 100_000 end, 8_000)
    end

    test "elsewhere the press of #{spell} is refused and nobody is hurt" do
      {quest, progress, spell, creature, side, _area, _zone} = @flame
      hit = stand(quest, progress, side, [creature], world_zone_id: 122)
      [target] = hit.units
      press(hit, spell, target)
      assert refused?()
      collect_packets_for(5_000)
      assert health(hit, target) == 100_000
    end

    test "on ground the map has no area for, #{spell} fires for a player who came from the quest's zone" do
      a_map_with_a_gap()
      {quest, progress, spell, creature, side, area, _zone} = @flame
      hit = stand(quest, progress, side, [creature], [world_zone_id: area], world_id: @island)
      assert ZoneMap.zone_at(@island, @at) == :none
      [target] = hit.units
      press(hit, spell, target)
      assert eventually(fn -> health(hit, target) < 100_000 end, 8_000)
    end

    test "and #{spell} is refused there to one who came from another" do
      a_map_with_a_gap()
      {quest, progress, spell, creature, side, _area, _zone} = @flame
      hit = stand(quest, progress, side, [creature], [world_zone_id: 122], world_id: @island)
      [target] = hit.units
      press(hit, spell, target)
      assert refused?()
      collect_packets_for(5_000)
      assert health(hit, target) == 100_000
    end
  end

  test "the club and the device have the client's cast groups" do
    for {_quest, _progress, spell, group, unit, _side} <- @aimed do
      assert CastGroups.groups()[spell] == group
      for id <- Paths.target_group_creatures(group), do: assert(CastGroups.allows?(spell, id))
      assert CastGroups.allows?(spell, elem(unit, 0))
      refute CastGroups.allows?(spell, elem(@stranger, 0))
    end
  end

  # No unit of the club's step is a foe of the player, so the club deals it no damage: its use counts for the step,
  # and the unit goes from the player's view.
  test "the club counts for its step on a unit of it and is refused at another beside it" do
    {hit, spell, target, stranger} = refused_beside(8_298)
    press(hit, spell, target)
    assert eventually(fn -> step(hit) == [1] end, 8_000)
    assert MapSet.member?(Instance.hidden_units(hit.zone, hit.player), target)
    collect_packets_for(2_000)
    assert health(hit, stranger) == 100_000
  end

  test "the device hurts a unit of its step and is refused at another beside it" do
    {hit, spell, target, stranger} = refused_beside(33_961)
    press(hit, spell, target)
    assert eventually(fn -> health(hit, target) < 100_000 end, 8_000)
    collect_packets_for(2_000)
    assert health(hit, stranger) == 100_000
  end

  # A unit of the ability's step and a stranger beside it, at whom the ability has just been refused.
  defp refused_beside(ability) do
    {quest, progress, spell, _group, unit, side} = List.keyfind(@aimed, ability, 2)
    hit = stand(quest, progress, side, [unit, @stranger], [])
    [target, stranger] = hit.units
    press(hit, spell, stranger)
    assert refused?()
    collect_packets_for(3_500)
    assert health(hit, stranger) == 100_000
    assert step(hit) == progress
    {hit, spell, target, stranger}
  end

  # The counts of the player's quest.
  defp step(%{character: id, quest: quest}), do: MemoryStore.dump(id).quests[quest].objectives

  # The map of the island has one area, far from `@at`, and nothing anywhere else.
  defp a_map_with_a_gap do
    dir = Path.join(System.tmp_dir!(), "gap_#{System.unique_integer([:positive])}")
    ZoneMapFixture.write(dir, "QuestTestIsland", %{{64, 64} => %{0 => 29}})
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, dir)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(dir)
    end)
  end

  # A zone with `creatures` (`{creature, faction}`, 100,000 health) 2 m in front of a player (who faces -Z) on `quest`.
  defp stand(quest, progress, side, creatures, character, zone \\ []) do
    {:ok, info} = Info.get(quest)
    assert length(info.objectives) == length(progress)
    id = 74_900_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: progress,
      reset: nil
    })

    {world, 1} = zone = start_zone([scripts: []] ++ zone)
    {x, y, z} = @at

    units =
      for {{creature, faction}, i} <- Enum.with_index(creatures) do
        guid =
          spawn_creature(world, {x + i * 1.0, y, z - 2.0},
            creature_id: creature,
            faction: faction,
            level: 11,
            health: 100_000
          )

        # (no lucky deflect: neither the rating's nor the base chance)
        Instance.update_creature(zone, guid, fn c ->
          %{c | entity: Map.put(c.entity, :properties, %{33 => 0.0, 101 => 0.0})}
        end)

        guid
      end

    conn = connection()
    character = [class: 3, level: 30, faction_id: side] ++ character
    player = enter(zone, conn, id: id, position: @at, character: character, health: 200_000)
    for guid <- units, do: view(guid, conn)
    collect_packets(200)
    %{zone: zone, player: player, units: units, character: id, quest: quest}
  end

  defp press(hit, spell, target),
    do:
      Instance.cast_objective_ability(hit.zone, hit.player, %{
        spell4_id: spell,
        target_id: target,
        client_cast_id: 7
      })

  # The refusal names the press (client_cast_id 7).
  defp refused? do
    match?(
      {:ok, 7, _},
      :server_spell_cast_result
      |> await_packet()
      |> PacketReader.new()
      |> PacketReader.read_bits(32)
    )
  end

  # The health of a unit, 0 when it is dead. (None is found when the zone itself has ended.)
  defp health(hit, guid) do
    case Enum.find(
           Instance.creatures_in_range(hit.zone, @at, 30.0, true),
           &(&1.entity.guid == guid)
         ) do
      nil -> flunk("unit #{guid} is not in the zone")
      %{ai: %{state: :dead}} -> 0
      %{entity: entity} -> entity.health
    end
  end
end
