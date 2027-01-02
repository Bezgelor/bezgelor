defmodule BezgelorWorld.Quest.EmergencyJetpacksTest do
  @moduledoc """
  Rocket Rescue (7880, Exile) and Researcher Rescue (7881, Dominion) on Farside, played from the start to the hand-in
  (GitHub #923). Nobody gives them: a creature of the area drops the Emergency Jetpacks (`quest_starter_drops.json`),
  and the item starts the quest. Its step, "distribute jetpacks to the trapped researchers", is done with Toss Jetpack
  (Spell4 43968) on the quest tracker: no other spell can be cast at a researcher.

  Each asks for the two quests of the camp before it (Quest2 preq_quest0-1), and the client refuses the item while one
  of them is open: the jetpacks drop only once both are handed in (GitHub #4491).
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
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Zone.Instance

  @farside 1421
  @toss_jetpack 43_968
  @needed 7

  @runs [
    %{
      quest: 7881,
      faction: 166,
      before: [7869, 7871],
      # Who takes each of them: the two researchers of the Dominion's camp.
      takers: [{7869, 37_909}, {7871, 37_912}],
      item: 35_257,
      dropper: {38_170, {4431.0, -961.5, -1952.0}},
      # The step's marker, WorldLocation2 29870, and Researcher Prollos.
      researchers: {40_049, {4392.58, -964.78, -1935.16}},
      receiver: {37_912, {4168.0, -932.5, -1837.0}}
    },
    %{
      quest: 7880,
      faction: 167,
      before: [7868, 7870],
      takers: [{7868, 37_908}, {7870, 37_910}],
      item: 35_256,
      dropper: {43_564, {4436.0, -942.5, -1169.0}},
      # WorldLocation2 29869 and Researcher Starland.
      researchers: {38_850, {4402.54, -940.87, -1199.22}},
      receiver: {37_910, {4162.0, -939.5, -1258.0}}
    }
  ]

  for run <- @runs do
    @run run
    test "quest #{run.quest}: no jetpacks drop until the quests before it are handed in" do
      %{quest: quest, faction: faction, item: item, dropper: {dropper, at}} = run = @run
      zone = farside()

      {_account, %{id: id}} =
        account_with_character(level: 31, faction_id: faction, world_id: @farside)

      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      # Both are ready to hand in.
      for ready <- run.before do
        {:ok, info_q} = Info.get(ready)
        counts = Enum.map(info_q.objectives, & &1.count)

        MemoryStore.save_quest(id, %{
          id: ready,
          state: 2,
          flags: 0,
          objectives: counts,
          reset: nil
        })
      end

      guid =
        enter(zone, connection(),
          id: id,
          position: at,
          health: 1_000_000,
          character: [level: 31, faction_id: faction]
        )

      [first, second, third | _] =
        for %{entity: %{guid: foe}} <- creatures_of(zone, dropper, at, 200.0), do: foe

      kill = fn foe ->
        assert {:ok, :killed, _} = damage(zone, foe, guid, 10_000_000)
        # The zone gives the drops of a kill before it answers again.
        _ = Instance.info(zone)
      end

      [{one, taker_one}, {other, taker_other}] = run.takers

      kill.(first)
      assert held(id, item) == nil, "nothing is handed in yet"

      hand_in(zone, guid, id, one, taker_one)
      kill.(second)
      assert held(id, item) == nil, "quest #{other} is still open"

      hand_in(zone, guid, id, other, taker_other)
      kill.(third)
      assert %{slot: slot} = eventually(fn -> held(id, item) end, 5_000)

      Instance.quest_accept(zone, guid, quest, 1, slot)
      assert eventually(fn -> state(id, quest) == 1 end, 5_000), "the item starts the quest"
      assert script_errors(zone) == []
    end

    test "quest #{run.quest}: from the drop to the hand-in" do
      %{quest: quest, faction: faction, item: item} = run = @run

      # The zone first: `start_zone/1` gives this process and the zone a database connection of their own, and a
      # character made before it would not be there for the zone's writes.
      zone = farside()

      {_account, %{id: id}} =
        account_with_character(level: 31, faction_id: faction, world_id: @farside)

      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      for done <- run.before,
          do:
            MemoryStore.save_quest(id, %{
              id: done,
              state: 3,
              flags: 0,
              objectives: [],
              reset: nil
            })

      {dropper, at} = run.dropper

      guid =
        enter(zone, connection(),
          id: id,
          position: at,
          health: 1_000_000,
          character: [level: 31, faction_id: faction]
        )

      # A kill drops the jetpacks.
      [%{entity: %{guid: foe}} | _] = creatures_of(zone, dropper, at, 60.0)
      assert {:ok, :killed, _} = damage(zone, foe, guid, 10_000_000)
      assert %{slot: slot} = eventually(fn -> held(id, item) end, 5_000)

      # They start the quest.
      Instance.quest_accept(zone, guid, quest, 1, slot)
      assert eventually(fn -> state(id, quest) == 1 end, 5_000), "the item starts the quest"

      # One to each researcher.
      {researcher, marker} = run.researchers
      researchers = zone |> creatures_of(researcher, marker, 200.0) |> Enum.take(@needed)
      assert length(researchers) == @needed

      for {%{entity: %{guid: target, position: {x, y, z}}}, n} <- Enum.with_index(researchers, 1) do
        Instance.player_moved(zone, guid, {x + 3.0, y, z}, nil)

        # The foes around the researchers hit the player all the while, and nobody fights back here: whole again before
        # each one, or a dead player's seventh jetpack is not thrown.
        :ok = Instance.update_entity(zone, guid, &%{&1 | health: &1.max_health})

        # Pressed again until the spell's cooldown (2 s) is over.
        assert eventually(
                 fn ->
                   toss(zone, guid, target, n)
                   eventually(fn -> rescued(id, quest) == n end, 2_500)
                 end,
                 20_000
               ),
               "#{rescued(id, quest)} rescued after #{n}"
      end

      assert eventually(fn -> state(id, quest) == 2 end, 5_000), "ready to hand in"

      # The receiver takes it, and the jetpacks with it.
      {_receiver, place} = run.receiver
      Instance.player_moved(zone, guid, place, nil)
      Instance.quest_complete(zone, guid, quest, 0, false)
      assert eventually(fn -> state(id, quest) == 3 end, 5_000), "handed in"
      assert eventually(fn -> held(id, item) == nil end, 5_000)
      assert script_errors(zone) == []
    end
  end

  defp farside do
    start_zone(
      world_id: @farside,
      instance_id: 870_000 + System.unique_integer([:positive]),
      load_timeout: 60_000
    )
  end

  defp hand_in(zone, guid, id, quest, taker) do
    [%{entity: %{position: place}} | _] =
      creatures_of(zone, taker, {4200.0, -940.0, -1550.0}, 600.0)

    Instance.player_moved(zone, guid, place, nil)
    Instance.quest_complete(zone, guid, quest, 0, false)
    assert eventually(fn -> state(id, quest) == 3 end, 5_000), "quest #{quest} is handed in"
  end

  defp toss(zone, guid, target, cast_id) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @toss_jetpack,
      target_id: target,
      client_cast_id: cast_id
    })

    _ = Instance.info(zone)
  end

  defp held(id, item), do: id |> Inventory.get_items() |> Enum.find(&(&1.item_id == item))
  defp state(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :state])

  defp rescued(id, quest),
    do: MemoryStore.dump(id) |> get_in([:quests, quest, :objectives]) |> List.first()
end
