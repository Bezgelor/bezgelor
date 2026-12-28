defmodule BezgelorWorld.Quest.GenesisKeyLineTest do
  @moduledoc """
  The five quests that give a level 50 player the Genesis Key, walked from the first call to the worn key and the
  end of the last quest, for each side: Just the Beginning (10491 Exile, 10492 Dominion), Experience Expeditions
  (10493, 10494), A Thirst for Adventure (10495, 10497), The Genesis Key (10498, 10499), Attuning the Key (10500,
  10501). Drusera calls with each of them (CommunicatorMessages 7956 to 7965). The fourth is handed in to her in
  person, in the Secret Ops Center (Creature2 73126) or the Enigma Chamber (73125), and nobody stood there.
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.ScriptCase,
    only: [
      connection: 0,
      enter: 3,
      collect_packets: 1,
      await_packet: 1,
      await_packet: 2,
      eventually: 2,
      activity: 2,
      creatures_of: 4,
      script_errors: 1
    ]

  alias BezgelorData.Store
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{Communicator, Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 600_000

  @mentioned 5
  @accepted 1
  @achieved 2
  @completed 3
  # EquippedItem 9 (ArmorAugment)
  @key_slot 9
  # Her daily quest asks for no newer key (Prerequisites 40409 and 40410, through 40392: 83765 and 83766 among
  # them). The two keys of the first attunement, 42222 and 42223, are not in that condition.
  @first_key 42_223

  @exile %{
    faction: 167,
    race: 1,
    world: 51,
    zone: 122,
    quests: [10_491, 10_493, 10_495, 10_498, 10_500],
    again: 10_507,
    ship: 45_569,
    # Darkstone's Landing, the start of Take Back the Isle
    episode: 26_515,
    runes: 42_656,
    drusera: 73_126,
    spot: 45_986,
    key: 83_766,
    # {unit, about where, where it leads}
    ways: [{62_142, {3871.6, -892.5, -3067.9}, 45_985}]
  }
  @dominion %{
    faction: 166,
    race: 5,
    world: 22,
    zone: 2191,
    quests: [10_492, 10_494, 10_497, 10_499, 10_501],
    again: 10_508,
    ship: 32_541,
    # Camp Icefury
    episode: 26_512,
    runes: 42_774,
    drusera: 73_125,
    spot: 46_200,
    key: 83_765,
    ways: [
      {62_188, {-3458.5, -879.9, -1054.0}, 45_956},
      {62_186, {-3153.8, -1034.4, -1781.6}, 46_291}
    ]
  }

  setup context do
    side = Map.get(%{exile: @exile, dominion: @dominion}, context[:side], @exile)

    {_account, character} =
      account_with_character(%{race: side.race, faction_id: side.faction, level: 50})

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    {:ok, id: character.id, side: side}
  end

  # -- the player ----------------------------------------------------------------------

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp marker_world(id) do
    {:ok, l} = Store.get_world_location(id)
    l.worldId
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # (Not `ScriptCase.start_zone/1`: it takes a database connection of its own, and the zone would not see the
  # character of this test, which stands in the connection `DataCase` shares.)
  defp open_world(world, extra \\ %{}) do
    instance = 880_000 + System.unique_integer([:positive])
    data = Map.merge(%{id: world, name: "World #{world}", scripts: []}, extra)
    {:ok, _pid} = InstanceSupervisor.start_instance(world, instance, data)
    on_exit(fn -> InstanceSupervisor.stop_instance(world, instance) end)
    loaded({world, instance}, 6)
  end

  # A capital's 20,000 units take longer to load than one call waits.
  defp loaded(zone, 1), do: zone |> Instance.info() |> then(fn _ -> zone end)

  defp loaded(zone, attempts) do
    Instance.info(zone)
    zone
  catch
    :exit, _reason -> loaded(zone, attempts - 1)
  end

  defp arrive(zone, id, side, position, level \\ 50) do
    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: level, race: side.race, faction_id: side.faction, class: 1],
        health: 100_000
      )

    collect_packets(200)
    guid
  end

  defp walk(zone, guid, {x1, y1, z1} = from, {x2, y2, z2} = to) do
    steps = max(ceil(distance(from, to) / 2), 1)

    for i <- 1..steps, f = i / steps do
      Instance.player_moved(
        zone,
        guid,
        {x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, z1 + (z2 - z1) * f},
        nil
      )

      _ = Instance.info(zone)
    end
  end

  # Use a unit with a client side interaction (a bar the client answers).
  defp press(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> :instant
    end
  end

  # -- the quests ----------------------------------------------------------------------

  defp quest(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest]) || %{}

  defp await_state(id, quest, state) do
    eventually(fn -> quest(id, quest)[:state] == state end, 5_000) ||
      flunk("quest #{quest}: #{inspect(quest(id, quest))}, expected state #{state}")
  end

  defp await_step(id, quest, index) do
    eventually(fn -> Enum.at(quest(id, quest)[:objectives] || [], index, 0) >= 1 end, 5_000) ||
      flunk("quest #{quest}, step #{index}: #{inspect(quest(id, quest))}")
  end

  # The client rings the call whose conditions the player meets, says so, and the player takes the quest from it.
  defp take_from_call(zone, guid, id, side, quest) do
    log = QuestLog.new(Map.values(MemoryStore.dump(id)[:quests] || %{}))

    player = %{
      world_id: side.world,
      zones: [side.zone],
      level: 50,
      class: 1,
      race: side.race,
      faction: side.faction,
      log: log
    }

    assert Enum.any?(Communicator.delivering(quest), &Communicator.meets?(&1, player)),
           "no call delivers #{quest} now"

    Instance.communicator_action(zone, guid, quest, true)
    await_state(id, quest, @mentioned)
    Instance.quest_accept(zone, guid, quest)
    await_state(id, quest, @accepted)
  end

  defp hand_in(zone, guid, id, quest, by_call?) do
    await_state(id, quest, @achieved)
    Instance.quest_complete(zone, guid, quest, 0, by_call?)
    await_state(id, quest, @completed)
  end

  defp hold(id, quest, state, done \\ 0) do
    {:ok, info} = Info.get(quest)
    objectives = Enum.map(info.objectives, &(&1.count * done))

    MemoryStore.save_quest(id, %{
      id: quest,
      state: state,
      flags: 0,
      objectives: objectives,
      reset: nil
    })
  end

  # A run of the content whose end public event `event` is, to its end, on veteran (Prime) difficulty.
  defp finish(id, side, event, world, kind, during) do
    event_def = %{
      "id" => event,
      "start" => %{"kind" => "script"},
      "anchor" => [0.0, 0.0, 0.0],
      "radius" => 40
    }

    zone =
      open_world(world, %{
        public_events: Map.values(Definitions.parse(%{"events" => [event_def]})),
        instance: %{kind: kind, difficulty: 1, prime_level: 0}
      })

    guid = arrive(zone, id, side, {1.0, 0.0, 1.0})
    assert :ok = activity(zone, {:start, event, :gm})
    await_packet(:server_public_event_start, 3_000)
    assert :ok = activity(zone, {:stop, event, :success})
    await_packet(:server_public_event_end)
    during.(zone, guid)
    {:ok, _} = Instance.leave(zone, guid)
  end

  defp held(id, item),
    do: id |> BezgelorDb.Inventory.get_items() |> Enum.filter(&(&1.item_id == item))

  defp give(id, item) do
    {:ok, model} = id |> Inventory.load() |> Inventory.create(item, 1, :admin)
    {:ok, _} = Inventory.commit(model)
  end

  defp wear(zone, guid, id, key) do
    [item] = held(id, key)
    {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, @key_slot)
    Instance.items_changed(zone, guid, [key])
  end

  # Where a key is kept: the bags (where it was given), the bank or the key's own equipment slot.
  defp keep(_id, _item, :bag), do: :ok

  defp keep(id, item, place) do
    [row] = held(id, item)

    {:ok, _} =
      BezgelorDb.Inventory.move_item(
        row,
        place,
        0,
        if(place == :equipped, do: @key_slot, else: 0)
      )
  end

  defp drusera(zone, side) do
    assert [%{entity: entity}] = creatures_of(zone, side.drusera, marker(side.spot), 3.0)
    entity
  end

  # In her room, two metres from her.
  defp beside_her(id, side, level \\ 50) do
    home = open_world(side.world)
    {x, y, z} = drusera(home, side).position
    {home, arrive(home, id, side, {x + 2.0, y, z}, level)}
  end

  # -- the line ------------------------------------------------------------------------

  for side <- [:exile, :dominion] do
    @tag side: side
    test "#{side}: from Drusera's first call to the worn key, and Attuning the Key done", %{
      id: id,
      side: side
    } do
      [beginning, expeditions, adventure, key, attuning] = side.quests

      # Just the Beginning: the ship in the capital, then the start of an episode it leads to.
      ship = marker(side.ship)
      home = open_world(side.world)
      guid = arrive(home, id, side, put_elem(ship, 2, elem(ship, 2) + 40.0))
      take_from_call(home, guid, id, side, beginning)
      walk(home, guid, put_elem(ship, 2, elem(ship, 2) + 40.0), ship)
      await_step(id, beginning, 0)
      {:ok, _} = Instance.leave(home, guid)

      landing = marker(side.episode)
      away = open_world(marker_world(side.episode))
      off = put_elem(landing, 0, elem(landing, 0) + 60.0)
      guid = arrive(away, id, side, off)
      walk(away, guid, off, landing)
      await_step(id, beginning, 1)
      hand_in(away, guid, id, beginning, true)

      # Experience Expeditions: the runecrafting station, then a Prime expedition.
      take_from_call(away, guid, id, side, expeditions)
      {:ok, _} = Instance.leave(away, guid)
      runes = marker(side.runes)
      off = put_elem(runes, 0, elem(runes, 0) + 40.0)
      guid = arrive(home, id, side, off)
      walk(home, guid, off, runes)
      await_step(id, expeditions, 0)
      {:ok, _} = Instance.leave(home, guid)

      finish(id, side, 680, 3180, :expedition, fn zone, guid ->
        hand_in(zone, guid, id, expeditions, true)
        take_from_call(zone, guid, id, side, adventure)
      end)

      # A Thirst for Adventure: a veteran adventure.
      finish(id, side, 146, 1323, :adventure, fn zone, guid ->
        hand_in(zone, guid, id, adventure, true)
        take_from_call(zone, guid, id, side, key)
      end)

      # The Genesis Key: the way in from the city, to Drusera, and the key from her hand.
      last =
        for {unit, at, to} <- side.ways, reduce: nil do
          _ ->
            {x, y, z} = at
            guid = arrive(home, id, side, {x, y, z + 1.5})
            [%{entity: %{guid: door}} | _] = creatures_of(home, unit, at, 1.5)
            press(home, guid, door)
            assert_receive {:teleport_to, location}, 8_000
            assert location.world_id == side.world
            assert distance(location.position, marker(to)) < 0.5
            {:ok, _} = Instance.leave(home, guid)
            location.position
        end

      guid = arrive(home, id, side, last)
      assert quest(id, key).state == @accepted
      her = drusera(home, side)
      walk(home, guid, last, her.position)
      refute MapSet.member?(Instance.hidden_units(home, guid), her.guid)
      assert held(id, side.key) == []
      hand_in(home, guid, id, key, false)
      assert eventually(fn -> match?([_], held(id, side.key)) end, 3_000)

      # Attuning the Key: she gives it too. The key is worn, then one of the four Prime dungeons.
      take_from_call(home, guid, id, side, attuning)
      wear(home, guid, id, side.key)
      await_step(id, attuning, 0)
      {:ok, _} = Instance.leave(home, guid)
      assert [%{container_type: :equipped}] = held(id, side.key)

      finish(id, side, 145, 382, :dungeon, fn zone, guid ->
        hand_in(zone, guid, id, attuning, true)
      end)

      assert script_errors(home) == []
    end

    # Her daily quest, The Key to Nexus: the shortest way to a key. {who, quests done, item owned, level}
    for {who, line_done?, item} <- [
          {"a player who never did her quests", false, nil},
          {"a player who lost the key", true, nil},
          {"a player who has only a key of the first attunement", false, @first_key}
        ] do
      @tag side: side
      test "#{side}: #{who} gets a key from her daily quest", %{id: id, side: side} do
        if unquote(line_done?), do: hold(id, Enum.at(side.quests, 3), @completed, 1)
        if unquote(item), do: give(id, unquote(item))
        {home, guid} = beside_her(id, side)

        Instance.quest_accept(home, guid, side.again)

        assert eventually(
                 fn -> quest(id, side.again)[:state] in [@achieved, @completed] end,
                 3_000
               )

        if quest(id, side.again).state == @achieved,
          do: hand_in(home, guid, id, side.again, false)

        assert eventually(fn -> match?([_], held(id, side.key)) end, 3_000)

        # Once a day, and not again while the key is there.
        Instance.quest_accept(home, guid, side.again)
        _ = Instance.info(home)
        Process.sleep(500)
        assert quest(id, side.again).state == @completed
        assert [_] = held(id, side.key)
      end
    end

    for {who, line_done?, item, place, level} <- [
          {"with the Exile key", true, 83_766, :bag, 50},
          {"with the Dominion key", true, 83_765, :bag, 50},
          {"who wears the Exile key", true, 83_766, :equipped, 50},
          {"who wears the Dominion key", true, 83_765, :equipped, 50},
          {"with the Exile key in the bank", true, 83_766, :bank, 50},
          {"with the Dominion key in the bank", true, 83_765, :bank, 50},
          {"of level 49", false, nil, :bag, 49}
        ] do
      @tag side: side
      test "#{side}: her daily quest is not for a player #{who}", %{id: id, side: side} do
        if unquote(line_done?), do: hold(id, Enum.at(side.quests, 3), @completed, 1)

        if unquote(item) do
          give(id, unquote(item))
          keep(id, unquote(item), unquote(place))
        end

        {home, guid} = beside_her(id, side, unquote(level))
        Instance.quest_accept(home, guid, side.again)

        refute eventually(
                 fn -> quest(id, side.again)[:state] in [@accepted, @achieved, @completed] end,
                 1_000
               )
      end
    end

    @tag side: side
    test "#{side}: her daily quest is not for a player on the way to her", %{id: id, side: side} do
      hold(id, Enum.at(side.quests, 3), @accepted)
      {home, guid} = beside_her(id, side)
      Instance.quest_accept(home, guid, side.again)

      refute eventually(
               fn -> quest(id, side.again)[:state] in [@accepted, @achieved, @completed] end,
               1_000
             )
    end
  end
end
