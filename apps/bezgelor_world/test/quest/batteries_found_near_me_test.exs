defmodule BezgelorWorld.Quest.BatteriesFoundNearMeTest do
  @moduledoc """
  Batteries Found Near Me (6166, Exile, and 6498, Dominion) on Shatter Ledge, Farside, played from the drop to the
  hand-in (GitHub #4491). Nobody gives them: a Darktide Ikthian drops the Ikthian Weapon Charging Cell, each side its own
  (`quest_starter_drops.json`), and using it starts the quest. No earlier quest is asked for. A recording of the live
  game shows the same: the cell from the first Ikthians of the ledge, the offer on its use, and the cell still in the bag
  with the quest open (Kirsti, "Let's Play WildStar [Part 86]", 2015, 15:50 and 34:27, and [Part 87], 27:47).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase,
    only: [
      connection: 0,
      creatures_of: 4,
      damage: 4,
      enter: 3,
      eventually: 2,
      script_errors: 1,
      start_zone: 1
    ]

  alias BezgelorDb.Inventory
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @farside 1421
  # The step's marker, WorldLocation2 21180.
  @ledge {3334.7, -722.1, -5238.2}
  # Darktide Engulfer, Obstructer, Destructor and Cryomancer.
  @droppers [27_769, 27_770, 28_398, 61_844]
  @cells 22

  @runs [
    # Meloll Goldglade
    %{quest: 6166, faction: 167, item: 16_037, other_item: 16_227, receiver: 28_738},
    # Scientist Balani Rizz
    %{quest: 6498, faction: 166, item: 16_227, other_item: 16_037, receiver: 28_785}
  ]

  for run <- @runs do
    @run run
    test "quest #{run.quest}: from the drop to the hand-in" do
      %{quest: quest, faction: faction, item: item} = run = @run

      zone =
        start_zone(
          world_id: @farside,
          instance_id: 880_000 + System.unique_integer([:positive]),
          load_timeout: 60_000
        )

      {_account, %{id: id}} =
        account_with_character(level: 34, faction_id: faction, world_id: @farside)

      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      guid =
        enter(zone, connection(),
          id: id,
          position: @ledge,
          health: 10_000_000,
          character: [level: 34, faction_id: faction]
        )

      darktide =
        for creature <- @droppers,
            %{entity: %{guid: foe}} <- creatures_of(zone, creature, @ledge, 250.0),
            do: foe

      assert length(darktide) > @cells
      [first | rest] = darktide

      # The first kill drops the cell of the player's own side.
      assert {:ok, :killed, _} = damage(zone, first, guid, 10_000_000)
      assert %{slot: slot} = eventually(fn -> held(id, item) end, 5_000)
      assert held(id, run.other_item) == nil

      # Using it starts the quest, and it stays in the bag.
      Instance.quest_accept(zone, guid, quest, 1, slot)
      assert eventually(fn -> state(id, quest) == 1 end, 5_000), "the cell starts the quest"
      assert held(id, item)

      # One cell or more from each Ikthian (a tougher one gives more), until there are enough.
      Enum.reduce_while(rest, 0, fn foe, _ ->
        assert {:ok, :killed, _} = damage(zone, foe, guid, 10_000_000)
        _ = Instance.info(zone)
        if state(id, quest) == 2, do: {:halt, :ready}, else: {:cont, :open}
      end)

      assert eventually(fn -> state(id, quest) == 2 end, 5_000),
             "ready to hand in, #{inspect(progress(id, quest))}"

      assert progress(id, quest) == [@cells]

      [%{entity: %{position: place}} | _] = creatures_of(zone, run.receiver, @ledge, 500.0)
      Instance.player_moved(zone, guid, place, nil)
      Instance.quest_complete(zone, guid, quest, 0, false)
      assert eventually(fn -> state(id, quest) == 3 end, 5_000), "handed in"
      assert eventually(fn -> held(id, item) == nil end, 5_000), "the cell goes with the quest"
      assert script_errors(zone) == []
    end
  end

  defp held(id, item), do: id |> Inventory.get_items() |> Enum.find(&(&1.item_id == item))
  defp state(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :state])
  defp progress(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])
end
