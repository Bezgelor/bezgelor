defmodule BezgelorWorld.Quest.SearchAndRescueDatachronsTest do
  @moduledoc """
  "Search and Rescue" (7672, Dominion, Grimvault, level 46; report 2665, GitHub #2123): four Low-Powered Datachrons, one
  after the other, lead through the Ethereal Cavity to the Shivering Box Cales hides in. Each step has the same map marker,
  the cave's mouth (WorldLocation2 31567), and a QuestDirection of its own (780 to 783) whose first entry is where the
  client's arrow points a player inside the cave. The capture has the second, third and fourth datachron there. The first
  (39422) is in no capture and stood at the mouth: a player inside followed the arrow to an empty spot, went on to Cales,
  and nothing counted.

  The Exiles' twin (8129, `Quest.SearchAndRescueHandInTest`) has all its units captured.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore

  @quest 7672
  @grimvault 1061
  @mouth 31_567
  @cales 39_406
  @box 39_421

  # Step, its datachron, and where its QuestDirection points a player inside.
  @datachrons [
    {14_412, 39_422, 31_568},
    {14_422, 39_423, 31_569},
    {14_430, 39_424, 31_570},
    {14_431, 39_425, 31_571}
  ]

  setup do
    id = 72_600 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @grimvault,
        instance_id: 852_000 + System.unique_integer([:positive]),
        load_timeout: 120_000
      )

    {:ok, id: id, zone: zone}
  end

  test "each datachron stands where the client's arrow leads a player inside the cave", %{
    zone: zone
  } do
    for {step, creature, inside} <- @datachrons do
      {:ok, row} = Store.get_quest_objective(step)
      assert row.worldLocationsIdIndicator00 == @mouth
      assert [^inside | _] = Store.quest_direction_locations(row.questDirectionId)

      assert [_] = creatures_of(zone, creature, place(inside), 6.0),
             "no datachron #{creature} at WorldLocation2 #{inside}"

      assert length(creatures_of(zone, creature, place(@mouth), 1_000.0)) == 1
    end
  end

  test "a player who follows the arrow from datachron to datachron finds Cales and hands the quest in",
       %{id: id, zone: zone} do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    {x, y, z} = place(@mouth)

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 30.0, y, z + 20.0},
        character: [level: 50, faction_id: 166],
        health: 100_000_000,
        luck: false
      )

    # Into the cave.
    Instance.player_moved(zone, guid, place(@mouth), nil)
    assert eventually(fn -> objectives(id) == [1, 0, 0, 0, 0, 0] end, 5_000)

    for {{_step, creature, inside}, n} <- Enum.with_index(@datachrons, 1) do
      # To where the arrow points, and to the datachron in sight there.
      Instance.player_moved(zone, guid, place(inside), nil)
      assert [unit] = creatures_of(zone, creature, place(inside), 6.0), "no #{creature}"
      refute MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid)

      assert use_until(zone, guid, unit, fn -> Enum.at(objectives(id), n) == 1 end),
             "datachron #{n} did not count: #{inspect(objectives(id))}"
    end

    assert [box] = creatures_of(zone, @box, place(31_572), 10.0)
    achieved? = fn -> match?(%{state: 2}, quest(id)) end
    assert use_until(zone, guid, box, achieved?), inspect(quest(id))

    assert [_ | _] = creatures_of(zone, @cales, box.entity.position, 20.0)
    Instance.quest_complete(zone, guid, @quest, 0, false)
    assert eventually(fn -> match?(%{state: 3}, quest(id)) end, 5_000)
  end

  # The cave's creatures attack, and a hit can break a use off: a player tries again.
  defp use_until(zone, guid, unit, done?) do
    Enum.any?(1..4, fn _ ->
      use_unit(zone, guid, unit)
      eventually(done?, 4_000)
    end)
  end

  # Step up to the unit and press it; a client-side interaction (the datachrons' "Dusting Off") is answered as done.
  defp use_unit(zone, guid, unit) do
    {x, y, z} = unit.entity.position
    Instance.player_moved(zone, guid, {x + 0.5, y, z}, nil)
    _ = Instance.info(zone)
    collect_packets(200)
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> :instant
    end
  end

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])
  defp objectives(id), do: quest(id).objectives

  defp place(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end
end
