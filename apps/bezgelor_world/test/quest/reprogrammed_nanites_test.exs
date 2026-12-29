defmodule BezgelorWorld.Quest.ReprogrammedNanitesTest do
  @moduledoc """
  "Nanite Negation" (Quest2 5395, Whitevale; GitHub #3726): the Reprogrammed Nanites (Spell4 29724) were never given, so
  their step (7961) could only be done by killing Truthbound Converts.

  In a recording of the live game (https://www.youtube.com/watch?v=cnv2cPwj3ow&t=231) a convert the nanites are used on turns
  on the player as the 3 s cast ends, and the use counts; one killed without them (5:17) does not.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Faction

  alias BezgelorWorld.Quest.{
    Abilities,
    Info,
    MemoryStore,
    ObjectiveRules,
    QuestLog,
    Relations,
    ZoneAbilities
  }

  alias BezgelorWorld.Scripts.ReprogrammedNanites

  # (the first load of the world takes long on a busy machine)
  @moduletag timeout: 300_000

  @quest 5395
  @step 7961
  @nanites 29_724
  @converts [22_456, 23_656, 23_657]
  @dominion 166
  # Captured converts of the Truthbound Encampment.
  @encampment {2453.2, -1027.0, 88.0}

  test "the nanites are on the tracker while their step is open" do
    assert ZoneAbilities.spell_for(@step) == @nanites
    assert ZoneAbilities.radius(@nanites) == 13.0
    refute ZoneAbilities.spends_unit?(@nanites)
    assert {@nanites, @step} in Abilities.wanted(QuestLog.new([log_row([5])]))
    refute Abilities.allowed?(QuestLog.new([log_row([6], 2)]), @nanites)
    assert {ReprogrammedNanites, nil} in BezgelorWorld.Script.Registry.lookup(:spell, @nanites)
  end

  test "a use of a convert counts, its death does not, and it can still be fought" do
    {:ok, info} = Info.get(@quest)
    objective = Enum.find(info.objectives, &(&1.id == @step))

    for id <- @converts do
      groups = Relations.target_groups(id)
      assert ObjectiveRules.matches?(objective, {:activate, id}, groups)
      refute ObjectiveRules.matches?(objective, {:kill, id}, groups)
      assert Faction.kill_target?(id)
    end
  end

  test "each captured convert has the two others of its group in range, and nobody else's" do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(51)
    places = for %{creature_id: id, position: [x, y, z]} <- spawns, id in @converts, do: {x, y, z}
    assert length(places) == 51

    for place <- places do
      near = Enum.count(places, &(distance(&1, place) <= ReprogrammedNanites.group_range()))
      assert near == 3, "#{near - 1} others near #{inspect(place)}"
    end
  end

  describe "in the encampment" do
    setup do
      id = 76_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, log_row([0]))

      zone =
        start_zone(
          world_id: 51,
          instance_id: 866_000 + System.unique_integer([:positive]),
          load_timeout: 240_000,
          scripts: [{:spell, [@nanites], ReprogrammedNanites, nil}]
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: @encampment,
          character: [level: 23, faction_id: @dominion, race: 5]
        )

      {:ok, id: id, zone: zone, guid: guid}
    end

    test "the convert turns on the player as the cast ends, stays, and its death counts nothing more",
         %{
           id: id,
           zone: zone,
           guid: guid
         } do
      pid = pid(zone)
      [unit | _] = converts(zone)
      use_nanites(zone, guid, unit)
      # (the spell runs in phases: at its start, 1 ms later and as the bar runs out)
      Process.sleep(1_500)
      assert objectives(id) == [0], "nothing before the cast ends: #{inspect(objectives(id))}"
      assert creature(zone, unit).ai.state != :combat

      assert eventually(fn -> objectives(id) == [1] end, 4_000), inspect(objectives(id))
      assert %{ai: %{state: :combat, target_guid: ^guid}} = creature(zone, unit)
      assert creature(zone, unit).entity.health == creature(zone, unit).entity.max_health

      damage(zone, unit, guid, 10_000_000)
      assert eventually(fn -> creature(zone, unit).ai.state == :dead end, 3_000)
      Process.sleep(500)
      assert objectives(id) == [1]
      assert pid(zone) == pid
    end

    test "the rest of its group joins it, and no other group", %{id: id, zone: zone, guid: guid} do
      [unit | _] = converts(zone)
      at = creature(zone, unit).entity.position
      others = Enum.reject(converts(zone), &(&1 == unit))
      {group, far} = Enum.split_with(others, &(distance(creature(zone, &1).entity.position, at) < ReprogrammedNanites.group_range()))
      assert length(group) == 2
      use_nanites(zone, guid, unit)

      assert eventually(fn -> Enum.all?(group, &match?(%{ai: %{target_guid: ^guid}}, creature(zone, &1))) end, 5_000)
      assert Enum.all?(far, &(creature(zone, &1).ai.state != :combat))
      assert objectives(id) == [1], "only the one the nanites were used on counts"
    end

    test "a convert killed without the nanites counts nothing", %{id: id, zone: zone, guid: guid} do
      [unit | _] = converts(zone)
      damage(zone, unit, guid, 10_000_000)
      assert eventually(fn -> creature(zone, unit).ai.state == :dead end, 3_000)
      Process.sleep(500)
      assert objectives(id) == [0]
    end
  end

  defp log_row(progress, state \\ 1),
    do: %{id: @quest, state: state, flags: 2, objectives: progress, reset: nil}

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp converts(zone) do
    for id <- @converts,
        c <- creatures_of(zone, id, @encampment, 40.0),
        c.ai.state != :dead,
        do: c.entity.guid
  end

  defp use_nanites(zone, guid, unit) do
    {x, y, z} = creature(zone, unit).entity.position
    Instance.player_moved(zone, guid, {x + 4.0, y, z}, nil)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @nanites,
      target_id: unit,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  defp distance(a, b), do: BezgelorWorld.Script.Context.distance(a, b)
  defp creature(zone, unit), do: Instance.get_creature(zone, unit)
  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
end
