defmodule BezgelorWorld.Quest.FarsideSideQuestsTest do
  @moduledoc """
  The quests of Farside's two halves that are the same job for each side, each with units of its own (`FarsideTwinsTest`):
  "Traces of the Eldan" (7879) could not be done, because in the Scorched Expanse stood the Exiles' relics, and
  "Surveying Hotspots" (7869), "Scuttled Scanbots" (8001) and "Burning for Time" (8008) had only an invented ring of units.

  Each is played from the one who gives it to the one who takes it in, by a player of its side, and only with units the
  client offers that player the use of (`ClientGate`). The Exiles' quest beside it is played the same way: its units stay.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ClientGate

  import BezgelorWorld.ScriptCase,
    only: [
      connection: 0,
      creatures_of: 4,
      enter: 3,
      eventually: 2,
      script_errors: 1,
      start_zone: 1
    ]

  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 240_000

  @farside 1421
  @exile 167
  @dominion 166
  @patience 20_000

  # One zone for the module: Farside takes a while to load. Each test has a player of its own.
  setup_all do
    {:ok,
     zone:
       start_zone(
         world_id: @farside,
         instance_id: 880_000 + System.unique_integer([:positive]),
         load_timeout: 120_000
       )}
  end

  # {quest, side, the quests before it, who gives it and where, the step's unit, who takes it in and where}
  @quests [
    {7879, @dominion, [7869, 7871], {38_861, {4396.0, -931.5, -1834.0}}, 40_033,
     {37_912, {4168.0, -932.5, -1837.0}}},
    {7878, @exile, [7868, 7870], {38_861, {4616.0, -949.5, -1152.0}}, 38_862,
     {37_910, {4162.0, -939.5, -1258.0}}},
    {7869, @dominion, [], {37_909, {4167.0, -932.2, -1841.0}}, 40_040,
     {37_909, {4167.0, -932.2, -1841.0}}},
    {7868, @exile, [], {37_908, {4161.0, -939.4, -1253.0}}, 38_731,
     {37_908, {4161.0, -939.4, -1253.0}}},
    {8001, @dominion, [7993], {38_221, {1397.0, -886.5, -2031.0}}, 39_961,
     {38_212, {1762.5, -930.1, -1842.3}}},
    {7926, @exile, [7918], {38_220, {1278.0, -914.5, -1132.0}}, 38_555,
     {38_211, {1797.1, -929.3, -1213.1}}},
    # Its Human Prisoner has a namesake in the Dominion's camp.
    {6162, @exile, [6161], {27_404, {3491.1, -739.6, -5504.2}}, 27_982,
     {27_404, {3491.1, -739.6, -5504.2}}}
  ]

  for {quest, _, _, _, _, _} = row <- @quests do
    @row row
    test "#{quest} is done from the one who gives it to the one who takes it in", %{zone: zone} do
      {quest, faction, before, {giver, at}, unit, {taker, there}} = @row
      {id, guid} = player(zone, at, faction, before)

      assert creatures_of(zone, giver, at, 6.0) != [], "#{giver} does not stand at #{inspect(at)}"
      Instance.quest_accept(zone, guid, quest)

      assert eventually(fn -> state(id, quest) == 1 end, 5_000),
             "#{quest} is not taken at #{inspect(at)}"

      {:ok, %{objectives: [%{count: count}]}} = Info.get(quest)

      units =
        zone
        |> creatures_of(unit, place(quest), 260.0)
        |> Enum.sort_by(&distance(&1.entity.position, at))

      assert length(units) >= count, "#{length(units)} of #{unit} for the #{count} of #{quest}"

      used = use_units(zone, guid, id, quest, units)

      assert state(id, quest) == 2,
             "#{used} of #{unit} used, and #{quest} is not done: #{inspect(progress(id, quest))}"

      assert used <= count

      assert creatures_of(zone, taker, there, 6.0) != [],
             "#{taker} does not stand at #{inspect(there)}"

      Instance.player_moved(zone, guid, there, nil)
      Instance.quest_complete(zone, guid, quest, 0, false)

      assert eventually(fn -> state(id, quest) == 3 end, 5_000),
             "#{taker} does not take #{quest} in"

      assert script_errors(zone) == []
    end
  end

  # {quest, side, the step that uses them, unit, how many}: "Burning for Time" and "Fiery Distractions" burn four barrels
  # with a torch, in Flamewalker Hold's southern and northern part.
  @barrels [
    {8008, @dominion, 43_880, {4752.0, -989.0, -1647.0}},
    {7942, @exile, 43_817, {4800.0, -985.0, -1452.0}}
  ]

  for {quest, _, _, _} = row <- @barrels do
    @row row
    test "#{quest}: each of its four barrels can be burned", %{zone: zone} do
      {quest, faction, unit, at} = @row
      {id, guid} = player(zone, at, faction, [])

      # The torch is in hand: the second step is open.
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 0,
        objectives: [1000, 0, 0, 0],
        checklist: %{},
        reset: nil
      })

      guid = again(zone, guid, id, at, faction)
      barrels = creatures_of(zone, unit, at, 75.0)
      assert length(barrels) == 4, "#{length(barrels)} of #{unit} round #{inspect(at)}"

      for {barrel, n} <- Enum.with_index(barrels, 1) do
        use_unit(zone, guid, barrel, n)

        assert eventually(fn -> Enum.at(progress(id, quest), 1) >= n end, @patience),
               "barrel #{n}: #{inspect(progress(id, quest))}"
      end
    end
  end

  # {quest, side, the quest before it, its giver, the consoles it is done at, the giver's two places}
  @consoles [
    {7999, @dominion, 7993, 38_219, [39_940, 39_941],
     [{1282.0, -933.5, -2126.0}, {1779.0, -933.5, -2119.0}]},
    {7924, @exile, 7918, 38_554, [38_552, 38_553],
     [{1281.0, -933.5, -933.0}, {1785.0, -933.5, -934.0}]}
  ]

  for {quest, _, _, _, _, _} = row <- @consoles do
    @row row
    test "#{quest} is taken at the console by the ramp of each platform and done at the one in its middle",
         %{zone: zone} do
      {quest, faction, before, giver, consoles, places} = @row

      used =
        for at <- places do
          {id, guid} = player(zone, at, faction, [before])

          assert length(creatures_of(zone, giver, at, 3.0)) == 1,
                 "no giver of #{quest} at #{inspect(at)}"

          Instance.quest_accept(zone, guid, quest)
          assert eventually(fn -> state(id, quest) == 1 end, 5_000)

          # One console stands in the middle, 27 m on, and it is this side's.
          assert [console] =
                   Enum.flat_map(38_552..38_553, &creatures_of(zone, &1, at, 40.0)) ++
                     Enum.flat_map(39_940..39_941, &creatures_of(zone, &1, at, 40.0))

          assert distance(console.entity.position, at) > 20.0
          Instance.player_moved(zone, guid, console.entity.position, nil)
          _ = Instance.info(zone)
          assert_offered(zone, guid, console)
          console.entity.creature_id
        end

      assert Enum.sort(used) == consoles, "the two consoles of #{quest} are #{inspect(used)}"
    end
  end

  defp player(zone, at, faction, before) do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for quest <- before,
        do:
          MemoryStore.save_quest(id, %{id: quest, state: 3, flags: 0, objectives: [], reset: nil})

    {id, again(zone, nil, id, at, faction)}
  end

  # The player comes in, or comes in again with the quest log just written.
  defp again(zone, guid, id, at, faction) do
    if guid, do: Instance.leave(zone, guid)

    enter(zone, connection(),
      id: id,
      position: at,
      health: 5_000_000,
      character: [level: 50, faction_id: faction]
    )
  end

  # Every unit once, until the quest is ready to hand in. Returns how many that took.
  defp use_units(zone, guid, id, quest, units) do
    Enum.reduce_while(units, 0, fn unit, n ->
      before = progress(id, quest)
      use_unit(zone, guid, unit, n + 1)

      assert eventually(
               fn -> progress(id, quest) != before or state(id, quest) == 2 end,
               @patience
             ),
             "the use of #{unit.entity.creature_id} at #{inspect(unit.entity.position)} did not count (#{inspect(before)})"

      if state(id, quest) == 2, do: {:halt, n + 1}, else: {:cont, n + 1}
    end)
  end

  defp use_unit(zone, guid, unit, n) do
    Instance.player_moved(zone, guid, unit.entity.position, nil)
    _ = Instance.info(zone)
    assert_offered(zone, guid, unit)
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, n)
  end

  defp place(quest) do
    {:ok, %{objectives: [%{id: step}]}} = Info.get(quest)
    {:ok, row} = BezgelorData.Store.get_quest_objective(step)

    spots =
      for k <- 0..3,
          {:ok, l} <- [
            BezgelorData.Store.get_world_location(Map.get(row, :"worldLocationsIdIndicator0#{k}"))
          ],
          do: l

    mean = fn key -> Enum.sum(Enum.map(spots, &Map.get(&1, key))) / length(spots) end
    {mean.(:position0), mean.(:position1), mean.(:position2)}
  end

  defp distance({x, _, z}, {a, _, c}), do: :math.sqrt((x - a) ** 2 + (z - c) ** 2)
  defp state(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :state])
  defp progress(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])
end
