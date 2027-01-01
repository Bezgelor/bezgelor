defmodule BezgelorWorld.Quest.AreaToolsTest do
  @moduledoc """
  Area tools of quest steps, cast at a point as the client's button does: each takes the units of the area group its
  Spell4Base names (`Spell.AoeTargets`, `@aoe_groups`), all of them in its circle, and nobody else.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore

  @at {0.0, 0.0, 0.0}

  test "the Vortex Bomb 40913 (7925) takes its elementals away and leaves another foe in the circle" do
    {zone, guid, _character} = play(7925, 167)
    Instance.zone_entered(zone, guid, 2035)

    elemental = foe(zone, 38_109, {15.0, 0.0, 0.0})

    # An Embodiment of Endurance: hostile, not in TargetGroup 4763, placed beside the elementals in Farside.
    other = foe(zone, 62_014, {16.0, 0.0, 0.0})

    cast(zone, guid, 40_913, elemental, {15.0, 0.0, 0.0})

    assert eventually(fn -> gone?(zone, elemental) end, 10_000), "the elemental stays"
    refute gone?(zone, other), "a foe that is not the bomb's went as well"
  end

  # {quest, objective, spell, a unit of the step, the player's faction, how far off the three stand}
  @areas [
    {8214, 15_133, 42_792, 41_486, 167, 4.0},
    {7722, 14_106, 41_754, 38_096, 167, 20.0},
    {7723, 14_107, 41_754, 38_100, 166, 20.0},
    {9376, 17_912, 65_242, 57_168, 166, 20.0}
  ]

  for {quest, _, spell, _, _, _} = area <- @areas do
    @area area
    test "#{quest}: one use of #{spell} counts each of three units in its circle" do
      {quest, id, spell, creature, faction, x} = @area
      {:ok, info} = BezgelorWorld.Quest.Info.get(quest)
      at = Enum.find_index(info.objectives, &(&1.id == id))
      {zone, guid, character} = play(quest, faction)

      [first | _] = for z <- [-1.5, 0.0, 1.5], do: foe(zone, creature, {x, 0.0, z})
      cast(zone, guid, spell, first, {x, 0.0, 0.0})

      count = fn -> Enum.at(progress(character, quest), at) end
      assert eventually(fn -> count.() == 3 end, 10_000), "counted #{count.()} of 3"
    end
  end

  defp play(quest, faction) do
    character = 98_000 + 100 * System.unique_integer([:positive])
    MemoryStore.reset(character)
    on_exit(fn -> MemoryStore.reset(character) end)

    {:ok, info} = BezgelorWorld.Quest.Info.get(quest)
    {objectives, _} = Enum.map_reduce(info.objectives, false, fn o, open? -> start(o, open?) end)

    MemoryStore.save_quest(character, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    zone = start_zone()

    guid =
      enter(zone, connection(),
        id: character,
        position: @at,
        health: 1_000_000,
        character: [level: 50, faction_id: faction]
      )

    {zone, guid, character}
  end

  # The steps before the one under test are done.
  @tested [14_156, 15_133, 14_106, 14_107, 17_912]
  defp start(o, open?) do
    if open? or o.id in @tested,
      do: {0, true},
      else: {BezgelorWorld.Quest.Info.max_progress(o), false}
  end

  defp foe({world_id, 1}, creature, at) do
    {:ok, row} = Store.get_creature_full(creature)

    spawn_creature(world_id, at,
      creature_id: creature,
      faction: row.factionId,
      level: 20,
      health: 1_000_000
    )
  end

  defp cast(zone, guid, spell, target, at) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: spell,
      target_id: target,
      client_cast_id: 7,
      ground_position: at
    })

    _ = Instance.info(zone)
  end

  defp gone?(zone, unit) do
    case Instance.get_creature(zone, unit) do
      nil -> true
      creature -> Map.get(creature, :despawned, false)
    end
  end

  defp progress(character, quest),
    do: character |> MemoryStore.dump() |> get_in([:quests, quest, :objectives])
end
