defmodule BezgelorWorld.Housing.FestivalCampDuelTest do
  @moduledoc """
  The Arborian Festival (HousingPlugItem 549), the Arcterra Refugee Camp (552) and the Dueling Arena (356), three 1x2 plot
  plugs (#1020): the units their plugs stand, the client data their scripts name, and what the units do through the real
  residence zone instance.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.{Names, Store}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Housing.{Commands, Plugs}
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.PlayerCache
  alias BezgelorWorld.Scripts.Housing.{ArborianFestival, DuelingArena, RefugeeCamp}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Duels, Instance, InstanceSupervisor, PublicEvents}

  @open 625
  @plot 1

  setup do
    {account, owner} = account_with_character(%{level: 14, world_id: @open})
    old = Application.get_env(:bezgelor_world, :housing_build_ms)
    Application.put_env(:bezgelor_world, :housing_build_ms, 40)

    on_exit(fn ->
      if old,
        do: Application.put_env(:bezgelor_world, :housing_build_ms, old),
        else: Application.delete_env(:bezgelor_world, :housing_build_ms)

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, owner: owner, state: state}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end

  # The owner at home with a finished plug on the 1x2 plot; `count` is how many units it stands.
  defp home_with(state, owner, plug, count) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<owner.id::little-64>>, state)

    {_packets, state} = state |> enter_world() |> then(&Commands.run(["home"], &1))
    state = enter_world(state)
    key = state.session_data.zone_key
    {_, state} = Commands.run(["plug", "#{@plot}", "#{plug}", "2"], state)
    wait_until(fn -> length(nodes(key)) == count end, 5_000)
    {world, id} = key

    %{
      state: state,
      key: key,
      pid: GenServer.whereis(Instance.via_tuple(world, id)),
      player: state.session_data.entity_guid,
      nodes: nodes(key),
      socket: Plugs.plot_socket_id(Db.get_by_owner(owner.id).property_info_id, @plot)
    }
  end

  defp nodes({world, id}),
    do:
      Instance.via_tuple(world, id)
      |> GenServer.call({:housing, {:plug_nodes, @plot}})
      |> elem(1)

  defp node(home, creature_id), do: Enum.find(home.nodes, &(&1.creature_id == creature_id))

  defp units(home, creature_id) do
    [%{position: at} | _] = home.nodes

    home.key
    |> Instance.creatures_in_range(at, 70.0)
    |> Enum.filter(&(&1.entity.creature_id == creature_id and &1.ai.state != :dead))
  end

  defp count(home, creature_id), do: length(units(home, creature_id))
  defp go(home, position), do: Instance.player_moved(home.key, home.player, position, nil)

  defp use_unit(home, %{guid: guid, position: at}) do
    go(home, at)
    Instance.activate_unit(home.key, home.player, guid)
  end

  defp use_unit(home, %{entity: entity}), do: use_unit(home, entity)

  defp unplug(home), do: Commands.run(["unplug", "#{@plot}"], home.state)

  defp trigger(home, name, hook, args) do
    %{id: id} = Enum.find(Instance.scripts(home.key, :list), &(&1.name == name))
    Instance.scripts(home.key, {:trigger, id, hook, args})
  end

  # The socket of the plot, by which the client knows whose residence a unit is in, in the message a unit comes with.
  defp of_the_plot?(home, guid),
    do:
      home.socket > 0 and
        ServerEntityCreate.from_creature(Instance.get_creature(home.key, guid)).socket_id ==
          home.socket

  # Open a unit's window and answer it (1 a success, 0 a failure).
  defp answer(home, %{entity: %{guid: guid}} = unit, response) do
    cast_id = open(home, unit, guid, 4)
    Instance.client_side_interaction(home.key, home.player, cast_id, 3)
    Instance.client_side_interaction(home.key, home.player, cast_id, response)
  end

  # (a press during the global cooldown of the last one starts nothing: it is pressed again)
  defp open(_home, _unit, guid, 0), do: flunk("no ServerSpellStart at #{guid}")

  defp open(home, unit, guid, tries) do
    flush_spell_starts()
    use_unit(home, unit)

    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, bin}} ->
        %{server_unique_id: id, primary_target_id: ^guid} = SpellPacketDecode.start(bin)
        id
    after
      1_000 -> open(home, unit, guid, tries - 1)
    end
  end

  defp flush_spell_starts do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_start, _}} -> flush_spell_starts()
    after
      0 -> :ok
    end
  end

  # Does the player's client have the unit (no quest gate, no script hides it from them)?
  defp sees?(home, %{entity: %{guid: guid}}) do
    info = :sys.get_state(home.pid).player_info[home.player]

    Enum.all?(
      [:gated_units, :hidden_units, :script_hidden],
      &(guid not in (Map.get(info, &1) || []))
    )
  end

  defp seen(home, creature_id), do: home |> units(creature_id) |> Enum.count(&sees?(home, &1))
  defp log(home), do: Enum.map(Instance.scripts(home.key, :log), & &1.action)

  defp in_bags(owner, item_id) do
    owner.id
    |> BezgelorDb.Inventory.get_items()
    |> Enum.filter(&(&1.item_id == item_id))
    |> Enum.map(& &1.quantity)
    |> Enum.sum()
  end

  defp creature(id) do
    {:ok, creature} = Store.get_creature_full(id)
    creature
  end

  # A plug's units stand in their cell, 32 by 64 m, at every facing alike.
  defp assert_in_cell(plug) do
    units = Plugs.prop_unit_spawns(7, @plot, plug, 2, {0.0, 0.0, 0.0})
    assert units != []

    for %{position: [x, _, z], creature_id: id} <- units,
        do: assert(abs(x) < 16 and abs(z) < 32, "#{id} is off its plot")

    for facing <- 0..3,
        do: assert(Plugs.prop_unit_spawns(7, @plot, plug, facing, {0.0, 0.0, 0.0}) == units)

    units
  end

  # -- the Arborian Festival ------------------------------------------------------------------------------

  describe "the Arborian Festival" do
    @festival 549
    @cart 72_946

    test "stands the cart, the light of the portal and the gate's two sides; the rest are its own units" do
      ids = @festival |> assert_in_cell() |> Enum.map(& &1.creature_id) |> Enum.sort()
      assert ids == [72_940, 72_941, @cart, @cart, 72_947]

      units = ArborianFestival.units()

      for {who, {id, {x, _, z}, _yaw, _pose}} <- units do
        assert creature(id).description =~ "Arborian Festival", "#{who} is Creature2 #{id}"
        assert abs(x) < 16 and abs(z) < 32
      end

      # Every one of the plug's units in the client's table is there.
      assert Enum.sort(ids ++ Enum.map(units, fn {_, {id, _, _, _}} -> id end)) |> Enum.uniq() ==
               Enum.sort(
                 [72_940, 72_941, 72_946, 72_947, 72_948, 72_949, 72_950, 72_952] ++
                   [72_953, 72_954, 72_955, 72_956, 72_959, 72_960]
               )

      # What is used has a spell for it: a client sends no use without one.
      for id <- [72_940, 72_941, @cart, 72_952, 72_953],
          do: assert(creature(id).spell4IdActivate00 > 0, "#{id}")

      assert creature(72_952).spell4IdActivate00 == ArborianFestival.spells().evacuate
      assert creature(72_953).spell4IdActivate00 == ArborianFestival.spells().assemble

      {food, _} = ArborianFestival.food()
      assert Names.name(:item, food) =~ "Aurin Sweetbread"
    end

    test "its Aurin dance, drink and sleep; the notices send them away and call them back; it goes with the plug",
         %{owner: owner, state: state} do
      home = home_with(state, owner, @festival, 5)
      everybody = [72_948, 72_949, 72_950, 72_954, 72_955, 72_956, 72_959, 72_960]
      {evacuation, assembly} = {72_952, 72_953}
      there = fn -> Enum.map(everybody, &count(home, &1)) end
      notices = fn -> {count(home, evacuation), count(home, assembly)} end
      %{id: rid} = BezgelorWorld.Housing.residence_of(owner.id)

      wait_until(fn -> there.() == [3, 3, 1, 1, 1, 1, 1, 1] and notices.() == {1, 0} end, 5_000)

      stands =
        for id <- [72_949, 72_950, 72_959, 72_960],
            %{held_stand: {stand, emote}} <- units(home, id),
            do: {id, stand, emote}

      assert Enum.sort(stands) ==
               [{72_949, 7, 34}, {72_949, 7, 34}, {72_949, 7, 34}, {72_950, 7, 297}] ++
                 [{72_959, 2, 32}, {72_960, 2, 32}]

      # The client shows a notice to the residence's owner alone, whom it knows by the plot's socket.
      [notice] = units(home, evacuation)
      assert of_the_plot?(home, notice.entity.guid)

      # No leaves them there; yes sends them away, which the residence keeps.
      answer(home, notice, 0)
      trigger(home, "ArborianFestival", :on_timer, [:look, nil])
      assert there.() == [3, 3, 1, 1, 1, 1, 1, 1]
      answer(home, notice, 1)

      wait_until(fn -> Enum.sum(there.()) == 0 and notices.() == {0, 1} end, 5_000)
      assert %{"1:festival" => 1} = Db.load(rid).garden

      answer(home, hd(units(home, assembly)), 1)
      wait_until(fn -> there.() == [3, 3, 1, 1, 1, 1, 1, 1] and notices.() == {1, 0} end, 5_000)

      unplug(home)
      wait_until(fn -> Enum.sum(there.()) == 0 and notices.() == {0, 0} end, 6_000)
    end

    test "a visitor's yes does nothing", %{owner: owner, state: state} do
      home = home_with(state, owner, @festival, 5)
      wait_until(fn -> count(home, 72_950) == 1 end, 5_000)

      # (the residence becomes somebody else's, so that the player is its visitor)
      :sys.replace_state(home.pid, &put_in(&1.housing.residence.owner_id, owner.id + 1))
      go(home, node(home, 72_940).position)

      trigger(home, "ArborianFestival", :on_interaction_answer, [
        home.player,
        ArborianFestival.spells().evacuate,
        :succeeded
      ])

      trigger(home, "ArborianFestival", :on_timer, [:look, nil])
      assert count(home, 72_950) == 1
    end

    test "the cart gives a loaf, and another a minute later", %{owner: owner, state: state} do
      home = home_with(state, owner, @festival, 5)
      {food, wait_ms} = ArborianFestival.food()
      assert wait_ms == 60_000

      use_unit(home, node(home, @cart))
      wait_until(fn -> in_bags(owner, food) == 1 end, 5_000)

      player = %{guid: home.player}
      cart = %{creature_id: @cart, position: node(home, @cart).position}
      trigger(home, "ArborianFestival", :on_activate, [player, cart, :activate])
      Process.sleep(300)
      assert in_bags(owner, food) == 1
    end
  end

  # -- the Arcterra Refugee Camp --------------------------------------------------------------------------

  describe "the Arcterra Refugee Camp" do
    @camp 552
    @elby 73_041
    @survivor 73_042
    @cell 73_072
    @warm [73_068, 73_069]
    @bag 85_942

    test "stands the quest's units: enough of each step's, given and taken by Elby" do
      %{quest: quest, buried: @survivor, freed: freed} = RefugeeCamp.units()
      counts = @camp |> assert_in_cell() |> Enum.frequencies_by(& &1.creature_id)

      assert counts == %{@elby => 1, @survivor => 10, @cell => 7, 73_068 => 2, 73_069 => 2}

      assert creature(@elby).questIdGiven00 == quest and creature(@elby).questIdReceive00 == quest
      {:ok, info} = BezgelorWorld.Quest.Info.get(quest)
      assert [%{data: @survivor, count: people}, %{count: cells}] = info.objectives
      assert counts[@survivor] >= people and counts[@cell] >= cells

      for id <- [@elby, @survivor, @cell | @warm ++ freed],
          do: assert(creature(id).description =~ "Arcterra Refugee Camp", "#{id}")

      # What somebody freed says: twelve lines, none of them their name.
      lines = Enum.map(RefugeeCamp.lines(), &Names.text/1)
      assert length(lines) == 12 and Names.text(742_465) in lines
      assert Enum.all?(lines, &(is_binary(&1) and &1 != "Refugee"))
    end

    test "Snowbound Survivors: the buried are freed, the power cells collected, and Elby gives a bag",
         %{owner: owner, state: state} do
      home = home_with(state, owner, @camp, 22)
      %{quest: quest, freed: freed} = RefugeeCamp.units()
      entry = fn -> :sys.get_state(home.pid).player_info[home.player].quests.quests[quest] end
      shown = fn -> Enum.map([@survivor, @cell | @warm], &seen(home, &1)) end
      people = fn -> Enum.flat_map(freed, &units(home, &1)) end

      # Before the quest nobody is seen but Elby.
      wait_until(fn -> shown.() == [0, 0, 0, 0] end, 5_000)
      assert seen(home, @elby) == 1

      # (nor does a hand let anybody out for who has not the quest)
      hand = node(home, @survivor)
      use = [%{guid: home.player, position: hand.position}, %{hand | creature_id: @survivor}]
      trigger(home, "RefugeeCamp", :on_activate, use ++ [:activate])
      assert people.() == []

      go(home, node(home, @elby).position)
      Instance.quest_accept(home.key, home.player, quest)
      wait_until(fn -> match?(%{state: 1}, entry.()) end, 3_000)
      wait_until(fn -> shown.() == [10, 0, 0, 0] end, 3_000)

      # One is freed: the hand goes, somebody comes out where it was and says thanks.
      use_unit(home, hand)
      wait_until(fn -> hd(entry.().objectives) == 1 end, 5_000)
      wait_until(fn -> shown.() == [9, 0, 0, 0] end, 3_000)
      assert [%{entity: %{guid: guid, position: at}, spawn_def: %{birth: true}}] = people.()
      assert at == hand.position
      assert [line] = for({:say, {:spawned, _}, {:text_id, line}} <- log(home), do: line)
      assert line in RefugeeCamp.lines()

      # (another use of that hand while they stand there brings nobody more)
      again = [%{guid: home.player, position: hand.position}, %{hand | creature_id: @survivor}]
      for kind <- [:plain, :activate], do: trigger(home, "RefugeeCamp", :on_activate, again ++ [kind])
      assert [%{entity: %{guid: ^guid}}] = people.()

      [use] = for {:timer, {:gone, use}, _} <- log(home), do: use
      trigger(home, "RefugeeCamp", :on_timer, [{:gone, use}, nil])
      assert people.() == [] and Instance.get_creature(home.key, guid) == nil

      # With all eight freed, four are warm by the fire, and there are the cells to collect.
      assert {:ok, _} = Instance.quest_command(home.key, home.player, {:step, quest, 1})
      wait_until(fn -> shown.() == [0, 7, 2, 2] end, 3_000)
      use_unit(home, node(home, @cell))
      wait_until(fn -> Enum.at(entry.().objectives, 1) == 1 end, 5_000)
      wait_until(fn -> shown.() == [0, 6, 2, 2] end, 3_000)
      assert people.() == []

      assert {:ok, _} = Instance.quest_command(home.key, home.player, {:step, quest, 2})
      wait_until(fn -> match?(%{state: 2}, entry.()) end, 3_000)
      wait_until(fn -> shown.() == [0, 0, 2, 2] end, 3_000)

      go(home, node(home, @elby).position)
      Instance.quest_complete(home.key, home.player, quest, 0, false)
      wait_until(fn -> match?(%{state: 3}, entry.()) end, 5_000)
      wait_until(fn -> in_bags(owner, @bag) == 1 end, 3_000)
      wait_until(fn -> shown.() == [0, 0, 2, 2] end, 3_000)

      unplug(home)
      wait_until(fn -> count(home, @elby) == 0 end, 5_000)
    end
  end

  # -- the Dueling Arena ----------------------------------------------------------------------------------

  describe "the Dueling Arena" do
    @arena 356
    @gate_a 42_282
    @gate_b 42_359
    # To enter the pit, to start, to fight, and to get ready for the next duel.
    @enter 1456
    @start 1464
    @duel 1460
    @next 1459

    test "stands its gates on the gates the cell draws, and the unseen units on either side of each" do
      units = assert_in_cell(@arena)
      at = fn id -> units |> Enum.find(&(&1.creature_id == id)) |> Map.fetch!(:position) end
      place = fn id -> id |> at.() |> List.to_tuple() end
      {a, b} = {place.(@gate_a), place.(@gate_b)}

      assert units |> Enum.map(& &1.creature_id) |> Enum.sort() ==
               [@gate_a, 42_313, @gate_b, 42_361, 42_362, 42_363]

      for {gate, {inner, outside}} <- DuelingArena.gates() do
        unit = Enum.find(units, &(&1.creature_id == gate))
        # A Door (EntityType 4), open, on a prop of the cell; what it says as it is used.
        assert %{entity_type: 4, door_open: true, active_prop_id: prop} = unit
        assert prop in [2_542_552, 2_542_553]
        assert creature(gate).spell4IdActivate00 == 1545
        assert creature(gate).localizedTextIdActivateSpellText in [389_083, 389_377]

        assert Names.name(:creature, inner) =~ ~r/Duel Pit - . - Inner/
        assert Names.name(:creature, outside) =~ ~r/Duel Pit - . - Outside/
        assert DuelingArena.inside?(a, b, place.(inner))
        refute DuelingArena.inside?(a, b, place.(outside))
        # Within reach of the gate, so that the way back is there too.
        for id <- [inner, outside], do: assert(dist(place.(gate), place.(id)) < 5.0)
      end

      # The palisade's own places are at the edge of the pit, what is outside of it is not in it.
      for {x, z} <- [{12.7, -6.7}, {-12.0, -6.2}, {-9.0, 10.2}, {0.0, 0.0}],
          do: assert(DuelingArena.inside?(a, b, {x, 0.0, z}), "#{x}, #{z}")

      for {x, z} <- [{15.5, 0.0}, {-15.0, 2.0}, {12.0, -12.0}, {0.8, 20.5}, {0.8, -21.0}],
          do: refute(DuelingArena.inside?(a, b, {x, 0.0, z}), "#{x}, #{z}")

      # The client's texts and numbers of the pit's event.
      {pit, next} = DuelingArena.events()

      for {id, event, text_id, ms} <- [
            {@enter, pit, 389_121, 0},
            {@start, pit, 391_627, 60_000},
            {@duel, pit, 389_321, 300_000},
            {@next, next, 389_319, 60_000}
          ] do
        template = BezgelorData.PublicEvents.template(event)
        assert template.world_id == 1229
        objective = Enum.find(template.objectives, &(&1.id == id))
        assert objective.text_id == text_id and objective.failure_ms == ms
      end

      assert {:ok, %{achievementTypeId: 12, characterTitleId: 282}} =
               Store.get_achievement(DuelingArena.achievement())
    end

    test "a gate's use takes a player in and out, and the tracker has the pit for who is in it",
         %{owner: owner, state: state} do
      home = arena(state, owner)
      {friend, _} = friend(home)
      {inner, outside} = DuelingArena.gates()[@gate_a]
      {inner, outside} = {node(home, inner).position, node(home, outside).position}
      gate = node(home, @gate_a)
      stands = fn -> :sys.get_state(home.pid).entities[home.player] end

      # Outside there is nothing of the pit.
      go(home, outside)
      look(home)
      assert tracker(home) == %{}

      # In: to the unit in the pit, with the back to the gate; moved there, not sent through the loading screen.
      Instance.activate_unit(home.key, home.player, gate.guid)
      assert_receive {:server_carried, ^inner, [yaw: yaw]}, 5_000
      assert_in_delta abs(yaw), :math.pi(), 0.2
      assert %{position: ^inner} = stands.()
      look(home)
      assert %{@enter => 1, @start => 0, @duel => 0} = tracker(home)
      assert waiting(home) == {1, 2}

      # With a second player it is time to start; without them it waits again.
      walk(home, friend, inner)
      look(home)
      wait_until(fn -> match?(%{@enter => 2, @start => 1, @duel => 0}, tracker(home)) end, 3_000)
      assert tracker(home, friend) == tracker(home)
      walk(home, friend, outside)
      look(home)
      assert %{@enter => 1, @start => 0} = tracker(home)
      assert tracker(home, friend) == %{}

      # Out again.
      gate_use = fn ->
        Process.sleep(1_100)
        Instance.activate_unit(home.key, home.player, gate.guid)
        assert_receive {:server_carried, to, [yaw: yaw]}, 5_000
        assert %{position: ^to} = stands.()
        look(home)
        {to, yaw}
      end

      {to, yaw} = gate_use.()
      assert to == outside
      assert_in_delta yaw, 0.0, 0.2
      assert tracker(home) == %{}

      # In the open doorway, which can be walked through, the side the player came from counts, on either side of the
      # gate's line (a client was put back into the pit from there, 2026-12-25).
      {{x, y, z}, {gx, _, gz}} = {inner, gate.position}

      for step <- [-0.2, 0.4], {from, other} <- [{inner, outside}, {outside, inner}] do
        go(home, from)
        look(home)
        go(home, {gx + (gx - x) * step, y, gz + (gz - z) * step})
        look(home)
        {to, _} = gate_use.()
        assert to == other, "in the doorway at #{step}, from #{inspect(from)}: to #{inspect(to)}"
      end

      refute_received {:teleport_to, _}

      # The plug goes: so does its event.
      go(home, inner)
      look(home)
      assert %{@enter => 1} = tracker(home)
      unplug(home)
      wait_until(fn -> count(home, @gate_a) == 0 end, 5_000)
      look(home)
      assert tracker(home) == %{}
    end

    test "a duel in the pit shuts the gates and gives both Pit Fighter; one outside does neither",
         %{owner: owner, state: state} do
      home = arena(state, owner)
      {friend, friend_id} = friend(home)
      {inner, outside} = DuelingArena.gates()[@gate_b]
      {inner, outside} = {node(home, inner).position, node(home, outside).position}
      gates = [node(home, @gate_a).guid, node(home, @gate_b).guid]

      open = fn ->
        for gate <- gates do
          creature = Instance.get_creature(home.key, gate)
          # (StandState State1 open, State0 shut, as the unit is told to a client)
          assert ServerEntityCreate.from_creature(creature).stats
                 |> Enum.any?(&match?({_, _, state} when state == 4, &1)) == creature.door_open

          creature.door_open
        end
      end

      fighters = fn ->
        for id <- [owner.id, friend_id],
            do: DuelingArena.achievement() in PlayerCache.get(id).achievements
      end

      assert open.() == [true, true]

      # Before the gate: the arena has no part in it.
      go(home, outside)
      walk(home, friend, outside)
      fight(home, friend)
      look(home)
      assert open.() == [true, true] and tracker(home) == %{}
      Instance.duel(home.key, friend, :forfeit)
      wait_until(fn -> duels(home) == [] end, 3_000)
      look(home)
      assert fighters.() == [false, false]

      # In the pit.
      go(home, inner)
      walk(home, friend, inner)
      look(home)
      fight(home, friend)
      look(home)
      assert open.() == [false, false]
      assert %{@enter => 2, @start => 2, @duel => 1} = tracker(home)
      assert tracker(home, friend) == tracker(home)

      # Nobody leaves it by a gate.
      Instance.activate_unit(home.key, home.player, node(home, @gate_b).guid)
      refute_receive {:server_carried, _, _}, 1_500
      assert [_] = duels(home)
      assert fighters.() == [false, false]

      Instance.duel(home.key, friend, :forfeit)
      wait_until(fn -> duels(home) == [] end, 3_000)
      look(home)
      assert open.() == [true, true]
      assert tracker(home) == %{@next => 1} and tracker(home, friend) == %{@next => 1}
      wait_until(fn -> fighters.() == [true, true] end, 3_000)

      # A minute later the pit is ready for the next one.
      rested(home)
      look(home)
      wait_until(fn -> match?(%{@enter => 2, @start => 1, @duel => 0}, tracker(home)) end, 3_000)
    end
  end

  defp arena(state, owner), do: home_with(state, owner, @arena, 6)

  # A second player of the same faction, in the residence, before gate A.
  defp friend(home) do
    {_account, character} = account_with_character(%{level: 14, world_id: @open})

    entity = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: character.level,
      position: node(home, 42_361).position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    client = spawn_link(fn -> Process.sleep(:infinity) end)
    {:ok, _tracker} = Progress.start_tracker(client, character)
    on_exit(fn -> Progress.stop(character.id) end)
    :ok = Instance.enter(home.key, entity, character, client)
    {entity.guid, character.id}
  end

  defp walk(home, guid, position), do: Instance.player_moved(home.key, guid, position, nil)
  defp look(home), do: trigger(home, "DuelingArena", :on_timer, [:look, nil])
  defp dist({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x2 - x1) ** 2 + (z2 - z1) ** 2)

  # What the tracker of a player's client has of its events: objective => 0 inactive, 1 active, 2 succeeded.
  defp tracker(home, guid \\ nil),
    do:
      PublicEvents.unit_view(:sys.get_state(home.pid), guid || home.player).public_event_objectives

  # How many objective 1456 has, and wants.
  defp waiting(home) do
    count = fn ->
      home.pid
      |> :sys.get_state()
      |> PublicEvents.unit_view(home.player)
      |> get_in([:public_event_objective_counts, @enter])
    end

    wait_until(fn -> count.() == 1 end, 3_000)

    {count.(),
     PublicEvents.get(:sys.get_state(home.pid)).events[379].objectives[@enter].def.count}
  end

  defp duels(home), do: Duels.list(:sys.get_state(home.pid).duels)

  # Challenged, accepted, and the countdown over.
  defp fight(home, friend) do
    Instance.set_target(home.key, home.player, friend)
    Instance.duel(home.key, home.player, :initiate)
    wait_until(fn -> match?([%{phase: :requested}], duels(home)) end, 3_000)
    Instance.duel(home.key, friend, :accept)
    wait_until(fn -> match?([%{phase: :countdown}], duels(home)) end, 3_000)
    send(home.pid, {:duel_timer, hd(duels(home)).id, :countdown})
    wait_until(fn -> match?([%{phase: :active}], duels(home)) end, 3_000)
  end

  # The pause after a duel is over.
  defp rested(home) do
    %{key: key} = Enum.find(Instance.scripts(home.key, :list), &(&1.name == "DuelingArena"))

    :sys.replace_state(home.pid, fn zone ->
      update_in(zone.scripts.instances[key].state, &%{&1 | rest_until: nil})
    end)
  end
end
