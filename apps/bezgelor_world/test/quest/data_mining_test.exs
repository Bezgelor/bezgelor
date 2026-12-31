defmodule BezgelorWorld.Quest.DataMiningTest do
  @moduledoc """
  "Data Mining" (7027, Celestion, #1566). Both steps after the panel name no unit and have a marker beside it, so walking
  there did them: 8 of the 30 hidden hits with each step, and the whole quest with the first step after the panel was used.
  A recording shows a game of coloured nodes instead (`BezgelorWorld.Scripts.DataMining`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.ClientMessages
  alias BezgelorWorld.{ClientGate, CreatureViewers}
  alias BezgelorWorld.Handler.GameCommandHandler
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.DataMining
  alias BezgelorWorld.Test.SpellPacketDecode

  @quest 7027
  @panel 33_347
  @panel_at {2415.858, -918.1046, -2486.726}
  @before_it {2415.8, -919.7, -2488.5}
  # WorldLocation2 28273, the marker of both steps
  @marker {2416.1, -919.7, -2481.7}
  @bar 36_494
  @nodes [33_271, 33_272, 33_273]
  @buttons [36_481, 36_482, 36_483]
  @missed 338_728
  @patience 30_000

  setup_all do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 880_000 + System.unique_integer([:positive]),
        scripts: for(type <- [:map, :spell], s <- scripts(type), do: s),
        load_timeout: 240_000
      )

    {:ok, zone: zone}
  end

  setup %{zone: zone} do
    id = 97_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # (a test that holds the script's timers, `held/2`)
    if game = script(zone, "DataMining"), do: release_timers(zone, game.id)
    {:ok, id: id}
  end

  describe "the steps" do
    test "are not done by being at the panel, before its use or after", %{zone: zone, id: id} do
      guid = player(zone, id, [0, 0, 0])
      walk(zone, guid, @marker)
      assert objectives(id) == [0, 0, 0]

      use_panel(zone, guid)
      assert eventually(fn -> hd(objectives(id)) == 1 end, @patience)
      walk(zone, guid, @marker)
      assert objectives(id) == [1, 0, 0]
      assert script_errors(zone) == []
    end

    test "the hits that walking past gave are gone with the first use of the panel", %{
      zone: zone,
      id: id
    } do
      guid = player(zone, id, [0, 0, 24])
      use_panel(zone, guid)
      assert eventually(fn -> objectives(id) == [1, 0, 0] end, @patience)
    end
  end

  describe "a session" do
    test "the panel gives the bar, says what to do, counts 3, 2, 1 and sends nodes up", %{
      zone: zone,
      id: id
    } do
      guid = player(zone, id, [0, 0, 0])
      ClientGate.assert_offered(zone, guid, panel(zone))
      use_panel(zone, guid)

      assert eventually(fn -> bar?(zone, guid) end, @patience)
      assert hd(timers(zone, {:node, guid})) == 7_000
      assert %{nodes: nodes} = await_nodes(zone, guid, 1)
      # (the instruction to the left, for ten seconds, and no other line: the recording has it so)
      assert [%{text_id: 340_820, panel_type: 1, duration_ms: 10_000}] = panels(zone, guid)

      # The numbers hang over the middle lane, in the world: one each 1.5 s, and gone before the first node comes.
      assert [{46_205, at}, {46_204, at}, {46_203, at}] = numbers(zone, guid)
      {:ok, over} = Store.get_world_location(49_484)
      {x, y, z} = at
      assert_in_delta x, over.position0, 0.001
      assert_in_delta z, over.position2, 0.001
      assert_in_delta y, -915.35, 0.001
      assert timers(zone, {:count, guid}) == [1_500, 1_500, 1_500]

      # A colour's node is in its own lane.
      [{n, node}] = Enum.to_list(nodes)
      {creature, _from, _reticule} = lane(node.button)
      assert [unit] = units(zone, creature, guid)
      assert_action(zone, {:pose, {:spawned, {^guid, ^n}}, _, :still}, @patience)
      assert {x, _, z} = unit.entity.position
      assert {^x, _, ^z} = elem(lane(node.button), 1)
    end

    test "a button at the right time mines the node of its colour", %{zone: zone, id: id} do
      guid = playing(zone, id, [1, 0, 0])
      {n, node} = in_reticule(zone, guid)
      {creature, _from, ring} = lane(node.button)
      viewer = self()
      on_exit(fn -> CreatureViewers.remove_all(viewer) end)

      for u <- creatures_of(zone, creature, @panel_at, 40.0),
          do: CreatureViewers.add(u.entity.guid, viewer)

      press(zone, guid, node.button)
      assert eventually(fn -> objectives(id) == [1, 0, 1] end, @patience)
      assert_action(zone, {:kill, {:spawned, {^guid, ^n}}})

      # It bursts in its ring: the client is told to stop it there, in no state (in its default one it goes down).
      assert_receive {:"$gen_cast", {:send_packet, :server_entity_command, stop}}
      stop = SpellPacketDecode.entity_command(stop).commands
      assert [{:set_state, 0}, _, {:set_position, {_, y, _}} | _] = stop
      assert_in_delta y, ring, 0.9
      refute @missed in texts(zone, guid)
    end

    test "a wrong button mines nothing and says so; the right one still does", %{
      zone: zone,
      id: id
    } do
      guid = playing(zone, id, [1, 0, 0])
      {n, node} = in_reticule(zone, guid)
      signal(zone, guid, hd(@buttons -- [node.button]))
      assert @missed in texts(zone, guid)
      assert objectives(id) == [1, 0, 0]

      signal(zone, guid, node.button)
      assert objectives(id) == [1, 0, 1]
      assert mined?(zone, guid, n)
    end

    test "two presses for one node are one hit", %{zone: zone, id: id} do
      guid = playing(zone, id, [1, 0, 0])
      {_n, node} = in_reticule(zone, guid)
      signal(zone, guid, node.button)
      signal(zone, guid, node.button)
      assert objectives(id) == [1, 0, 1]
    end

    test "a press with no node in a reticule mines nothing", %{zone: zone, id: id} do
      guid = held(zone, id, [1, 0, 0])
      for button <- @buttons, do: signal(zone, guid, button)
      assert Enum.count(texts(zone, guid), &(&1 == @missed)) == 3

      # (a node that has only set out)
      send_node(zone, guid)
      %{nodes: %{1 => node}} = game(zone, guid)
      signal(zone, guid, node.button)
      assert objectives(id) == [1, 0, 0]
      refute mined?(zone, guid, 1)
    end

    test "a node nobody mined says it was missed as it goes, once", %{zone: zone, id: id} do
      guid = held(zone, id, [1, 0, 0])
      for _ <- 1..2, do: send_node(zone, guid)
      # (the first one's miss is said with the press)
      signal(zone, guid, hd(@buttons))
      assert Enum.count(texts(zone, guid), &(&1 == @missed)) == 1
      trigger(zone, "DataMining", :on_timer, [{:gone, guid, 1}, nil])
      assert Enum.count(texts(zone, guid), &(&1 == @missed)) == 1
      trigger(zone, "DataMining", :on_timer, [{:gone, guid, 2}, nil])
      assert Enum.count(texts(zone, guid), &(&1 == @missed)) == 2
      assert units(zone, @nodes, guid) == []
      assert game(zone, guid).nodes == %{}
    end

    test "a press counts from 0.45 s before the middle of the reticule to 0.8 s after" do
      [game] = DataMining.games()
      node = %{button: 36_482, middle: 10_000, told: false}

      for {at, hit?} <- [
            {9_549, false},
            {9_550, true},
            {10_000, true},
            {10_800, true},
            {10_801, false}
          ] do
        assert DataMining.hit?(node, 36_482, at, game) == hit?, "at #{at}"
        refute DataMining.hit?(node, 36_481, at, game)
      end
    end

    test "the last hit does the quest; the nodes on their way still rise, and go", %{
      zone: zone,
      id: id
    } do
      guid = held(zone, id, [1, 0, 29])
      for _ <- 1..3, do: send_node(zone, guid)
      {n, node} = in_reticule(zone, guid)
      signal(zone, guid, node.button)

      assert objectives(id) == [1, 1, 30]
      assert state(id) == 2
      assert game(zone, guid) == nil
      assert eventually(fn -> not bar?(zone, guid) end, @patience)
      assert length(units(zone, @nodes, guid)) == 2
      for i <- 1..3, i != n, do: refute(mined?(zone, guid, i))

      for i <- 1..3, do: trigger(zone, "DataMining", :on_timer, [{:gone, guid, i}, nil])
      assert units(zone, @nodes, guid) == []
      # (they are nobody's miss any more)
      refute @missed in texts(zone, guid)
      assert objectives(id) == [1, 1, 30]
    end

    test "using the panel again while it runs starts no second one", %{zone: zone, id: id} do
      guid = held(zone, id, [1, 0, 0])
      send_node(zone, guid)
      before = game(zone, guid)
      activated(zone, guid)
      assert game(zone, guid) == before
      assert Enum.count(texts(zone, guid), &(&1 == 340_820)) == 1
    end

    test "two players at once: each has nodes of their own, and only their own press counts", %{
      zone: zone,
      id: id
    } do
      [one, two] = for i <- [id, id + 1], do: held(zone, i, [1, 0, 0])
      for guid <- [one, two], do: send_node(zone, guid)
      {_n, node} = in_reticule(zone, one)

      for guid <- [one, two] do
        assert [%{spawn_def: %{only_for: ^guid}}] = units(zone, @nodes, guid)
      end

      signal(zone, one, node.button)
      assert objectives(id) == [1, 0, 1]
      assert objectives(id + 1) == [1, 0, 0]
      assert [node] = Map.values(game(zone, two).nodes)
      assert node.button != nil
    end

    test "nothing starts without the quest, before it is taken, or once the step is done", %{
      zone: zone,
      id: id
    } do
      without = enter(zone, connection(), id: id, position: @before_it, character: [level: 12])
      done = player(zone, id + 1, [1, 1, 30], 2)
      # (QuestState 7: ignored)
      ignored = player(zone, id + 2, [0, 0, 0], 7)
      for guid <- [without, done, ignored], do: activated(zone, guid)
      for guid <- [without, done, ignored], do: assert(game(zone, guid) == nil)
      assert objectives(id + 1) == [1, 1, 30]
    end
  end

  describe "a session ends, with nothing left of it" do
    test "when its time is up; the hits stay, and the panel starts another", %{zone: zone, id: id} do
      guid = player(zone, id, [0, 0, 0])
      use_panel(zone, guid)
      {_n, node} = in_reticule(zone, guid)
      signal(zone, guid, node.button)
      assert objectives(id) == [1, 0, 1]
      assert [180_000] = for({_, {:timer, {:time_up, ^guid}, ms}} <- actions(zone), do: ms)

      trigger(zone, "DataMining", :on_timer, [{:time_up, guid}, nil])
      assert_over(zone, guid)
      assert objectives(id) == [1, 0, 1]

      ClientGate.assert_offered(zone, guid, panel(zone))
      use_panel(zone, guid)
      assert eventually(fn -> game(zone, guid) != nil end, @patience)
      {_n, node} = in_reticule(zone, guid)
      signal(zone, guid, node.button)
      assert objectives(id) == [1, 0, 2]
    end

    test "when the player goes more than 16 m away", %{zone: zone, id: id} do
      guid = playing(zone, id, [1, 0, 4])
      _ = await_nodes(zone, guid, 1)
      {x, y, z} = @before_it
      walk(zone, guid, {x, y, z - 10.0})
      assert game(zone, guid) != nil
      walk(zone, guid, {x, y, z - 20.0})
      assert_over(zone, guid)
      assert objectives(id) == [1, 0, 4]
    end

    test "when the player dies", %{zone: zone, id: id} do
      guid = playing(zone, id, [1, 0, 4])
      _ = await_nodes(zone, guid, 1)
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert_over(zone, guid)
      assert objectives(id) == [1, 0, 4]
    end

    # (a logout and a change of world are the same to the zone)
    test "when the player leaves the zone; back again, they start another", %{zone: zone, id: id} do
      guid = playing(zone, id, [1, 0, 4])
      _ = await_nodes(zone, guid, 1)
      assert {:ok, _} = Instance.leave(zone, guid)
      assert game(zone, guid) == nil
      assert units(zone, @nodes, guid) == []

      ^guid = enter(zone, connection(), id: id, position: @before_it, character: [level: 12])
      refute bar?(zone, guid)
      assert objectives(id) == [1, 0, 4]
      activated(zone, guid)
      assert game(zone, guid) != nil
    end

    test "when the quest is abandoned", %{zone: zone, id: id} do
      guid = playing(zone, id, [1, 0, 4])
      _ = await_nodes(zone, guid, 1)
      Instance.quest_abandon(zone, guid, @quest)
      assert_over(zone, guid)
    end
  end

  test "places, buttons and colours are the client's" do
    [game] = DataMining.games()

    # The bar of the buff: its buttons from left to right.
    assert [%{effectType: 23, dataBits00: bar}] = Store.get_spell4_effects(game.bar)

    assert for(i <- 0..2, do: elem(Store.action_bar_shortcut(bar, i), 1)) ==
             for(l <- game.lanes, do: l.button)

    # Each lane's start is a WorldLocation2, and its reticule (34323) stands over it.
    reticules = [{2421.263, -914.0654}, {2417.47, -914.0659}, {2413.566, -914.0795}]

    for {lane, location, name, {x, y}} <-
          Enum.zip([game.lanes, [25_653, 25_654, 25_655], ["Yellow", "Green", "Red"], reticules]) do
      {:ok, at} = Store.get_world_location(location)
      assert_in_delta elem(lane.from, 0), at.position0, 0.001
      assert_in_delta elem(lane.from, 1), at.position1, 0.001
      assert_in_delta elem(lane.from, 2), at.position2, 0.001
      assert abs(elem(lane.from, 0) - x) < 0.5 and lane.reticule == y
      {:ok, creature} = Store.get_creature_full(lane.node)
      assert creature.description =~ "Q7027 - #{name} Datapoint"
    end

    # The steps, their number and their time.
    for {id, count, ms} <- [
          {elem(game.session, 0), 1, game.time_ms},
          {elem(game.hits, 0), game.count, 0}
        ] do
      {:ok, step} = Store.get_quest_objective(id)
      assert {step.count, Map.get(step, :maxTimeAllowedMS, 0)} == {count, ms}
      assert Registry.owned_objective?(id)
    end
  end

  # -- the player ----------------------------------------------------------------------------------------------------

  defp player(zone, id, objectives, state \\ 1) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: objectives,
      checklist: %{},
      reset: nil
    })

    enter(zone, connection(),
      id: id,
      position: @before_it,
      character: [level: 12],
      health: 5_000_000
    )
  end

  # In a session that has just begun.
  defp playing(zone, id, objectives) do
    guid = player(zone, id, objectives)
    activated(zone, guid)
    assert game(zone, guid) != nil
    # (the script looks for the bar before each node)
    assert eventually(fn -> bar?(zone, guid) end, @patience)
    guid
  end

  # The same with the script's timers held: a node comes and goes when the test says.
  defp held(zone, id, objectives) do
    hold_timers(zone, script(zone, "DataMining").id, 0)
    playing(zone, id, objectives)
  end

  defp send_node(zone, guid), do: trigger(zone, "DataMining", :on_timer, [{:node, guid}, nil])

  defp walk(zone, guid, to) do
    Instance.player_moved(zone, guid, to, {0.0, 0.0, 0.0})
    # (the move is a cast: a call after it comes after it)
    _ = actions(zone)
  end

  defp panel(zone) do
    [panel] = creatures_of(zone, @panel, @panel_at, 5.0)
    panel
  end

  # The press of the panel, with its cast.
  defp use_panel(zone, guid),
    do: :ok = Instance.activate_unit(zone, guid, panel(zone).entity.guid)

  # What the script hears once that cast is over.
  defp activated(zone, guid) do
    unit = %{guid: panel(zone).entity.guid, creature_id: @panel}
    trigger(zone, "DataMining", :on_activate, [%{guid: guid}, unit, :activate])
  end

  # A press of the bar's button, as the client sends it; and what the script hears of it.
  defp press({world, instance}, guid, button) do
    index = Enum.find_index(@buttons, &(&1 == button))

    session = %{
      world_id: world,
      instance_id: instance,
      entity_guid: guid,
      character_name: "Scripted"
    }

    message = ClientMessages.bar_button(System.unique_integer([:positive]), 0, index, guid)
    assert {:ok, _} = GameCommandHandler.handle(message, %{session_data: session})
  end

  defp signal(zone, guid, button),
    do: trigger(zone, "DataMining", :on_signal, [:colour_button, {guid, button}])

  # -- the session ---------------------------------------------------------------------------------------------------

  defp game(zone, guid), do: Map.get(script_state(zone, "DataMining"), guid)

  defp await_nodes(zone, guid, count) do
    game =
      eventually(
        fn ->
          with %{next: next} = g when next > count <- game(zone, guid), do: g, else: (_ -> nil)
        end,
        @patience
      )

    assert game, "no node came"
    game
  end

  # The first node that is in its reticule and not mined: `{number, node}`.
  defp in_reticule(zone, guid) do
    found =
      eventually(
        fn ->
          now = System.monotonic_time(:millisecond)

          Enum.find((game(zone, guid) || %{nodes: %{}}).nodes, fn {_, n} ->
            n.button && (now - n.middle) in -400..200
          end)
        end,
        @patience
      )

    assert found, "no node came to a reticule"
    found
  end

  defp mined?(zone, guid, n),
    do: Enum.any?(actions(zone), &match?({_, {:kill, {:spawned, {^guid, ^n}}}}, &1))

  defp assert_over(zone, guid) do
    assert eventually(fn -> game(zone, guid) == nil end, @patience), "the session goes on"
    # (at once: a node would go by itself at its top)
    assert units(zone, @nodes, guid) == [], "nodes are left"
    assert eventually(fn -> not bar?(zone, guid) end, @patience), "the bar is still there"

    for t <- [:count, :node, :time_up],
        do:
          assert(
            Enum.any?(actions(zone), &(elem(&1, 1) == {:cancel_timer, {t, guid}})),
            "the #{t} timer runs on"
          )
  end

  # The nodes of `guid` that have not burst.
  defp units(zone, creatures, guid) do
    for id <- List.wrap(creatures),
        unit <- creatures_of(zone, id, @panel_at, 40.0),
        unit.spawn_def[:only_for] == guid and unit.entity.health > 0,
        do: unit
  end

  defp lane(button) do
    [game] = DataMining.games()
    lane = Enum.find(game.lanes, &(&1.button == button))
    {lane.node, lane.from, lane.reticule}
  end

  defp panels(zone, guid),
    do: for({"DataMining", {:packet, ^guid, %{text_id: _} = p}} <- actions(zone), do: p)

  defp texts(zone, guid), do: for(p <- panels(zone, guid), do: p.text_id)

  # The numbers of the countdown, `{VisualEffect, place}`: on nobody, so at the packet's place.
  defp numbers(zone, guid) do
    for {"DataMining", {:packet, ^guid, %{effects: effects}}} <- actions(zone),
        %{unit_id: 0} = effect <- effects,
        do: {effect.visual_effect_id, effect.position}
  end

  defp timers(zone, name) do
    for {"DataMining", action} <- actions(zone),
        elem(action, 0) == :timer and elem(action, 1) == name,
        do: elem(action, 2)
  end

  defp bar?(zone, guid) do
    [{pid, _}] = Elixir.Registry.lookup(BezgelorWorld.ZoneRegistry, zone)
    auras = get_in(:sys.get_state(pid).player_info, [guid, :auras]) || %{}
    Enum.any?(Map.values(auras), &(&1.spell4_id == @bar))
  end

  # -- the quest -----------------------------------------------------------------------------------------------------

  defp objectives(id), do: quest(id).objectives
  defp state(id), do: quest(id).state
  defp quest(id), do: Enum.find(MemoryStore.load(id), &(&1.id == @quest))

  defp scripts(:map),
    do:
      for(
        {DataMining = module, args} <- Registry.lookup(:map, 51),
        do: {:map, :all, module, args}
      )

  defp scripts(:spell),
    do:
      for(
        id <- @buttons,
        {module, args} <- Registry.lookup(:spell, id),
        do: {:spell, id, module, args}
      )
end
