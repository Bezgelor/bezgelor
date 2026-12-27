defmodule BezgelorWorld.AlphaSanctumPortalTest do
  @moduledoc """
  Alpha Sanctum Expedition (Exile 10096, Dominion 10097): the "Mysterious Portal" at the breach (Creature2 71609
  in Thayd, InstancePortal 235; 71610 in Illium, InstancePortal 236) must take the player into the expedition.
  Players report the "Cannot transport character to instance" error at the portal while the quest completes
  (issue 956; reports 611, 1494, 1647, 2072, 2204, 2411, 2416).

  The portals lead to world 3391 (`alpha-sanctum.json`): an arrival, three open doors, a last chamber and two
  exit panels. "Make your way through" (19313, 19318) is done in the last chamber, not at the portal, whose
  marker is the step's only one in the client's data.

  The second half goes through the real handlers; the test process is the player's connection.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorCore.EntityId
  alias BezgelorData.Instances, as: Data
  alias BezgelorData.Store
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{Connection, PacketReader}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Death, Instances, Stuck, TeleportShortcuts}
  alias BezgelorWorld.Instances.{Leave, Manager, Rules}
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceHooks, InstanceSupervisor, PortalPads}

  @moduletag timeout: 300_000

  @sanctum 3391
  @arrival 50_124
  @last_chamber 50_555
  @exit_panel 71_611
  @last_exit_panel 72_097
  @exit_spell 82_279

  # Creature2 of each door on the way => the map prop it is bound to (its ActivePropId).
  @doors %{
    70_904 => 6_403_803_250_400,
    70_905 => 6_395_213_315_808,
    70_906 => 6_408_098_217_696
  }

  @exile %{
    quest: 10_096,
    faction: 167,
    world: 51,
    zone: 122,
    portal: 71_609,
    spell: 82_280,
    marker: 50_601,
    step: 19_313
  }
  @dominion %{
    quest: 10_097,
    faction: 166,
    world: 22,
    zone: 2191,
    portal: 71_610,
    spell: 82_281,
    marker: 50_602,
    step: 19_318
  }
  @sides [@exile, @dominion]

  for {creature, portal_id} <- [{71_609, 235}, {71_610, 236}] do
    test "the Alpha Sanctum portal #{creature} leads into an instance" do
      assert {:ok, %{direction: :enter, instance_portal_id: unquote(portal_id), world_id: world}} =
               Instances.portal(unquote(creature))

      assert is_integer(world) and world > 0
    end
  end

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp spawns, do: InstanceHooks.spawn_defs(Data.for_world(@sanctum), :normal)

  defp step(side) do
    {:ok, info} = Info.get(side.quest)
    index = Enum.find_index(info.objectives, &(&1.id == side.step))
    {index, Enum.at(info.objectives, index)}
  end

  describe "the data" do
    test "world 3391 is a small quest map that starts on its teleporter pad, facing in" do
      doc = Data.for_world(@sanctum)
      assert doc["slug"] == "alpha-sanctum"
      assert Data.validate(doc) == []
      assert Rules.kind(@sanctum) == :micro
      assert Rules.instanced?(@sanctum)
      assert Rules.leavable?(@sanctum)

      assert %{position: at, yaw: yaw, world_location_id: @arrival} = Data.start(doc)
      assert distance(at, marker(@arrival)) < 0.01
      # (yaw 180 faces +z, where the sanctum lies)
      assert_in_delta yaw, :math.pi(), 0.001
    end

    test "both portals are clicked and let in every level the quest is offered at, and above" do
      for side <- @sides do
        assert {:ok, %{direction: :enter, world_id: @sanctum, levels: levels}} =
                 Instances.portal(side.portal)

        assert PortalPads.clickable_portal?(side.portal)
        # (26: a player of that level reported it, 2416; the portal's row says 15 to 20)
        for level <- [15, 20, 26, 50], do: assert(Rules.level_ok?(levels, level), "#{level}")
      end
    end

    test "the three doors on the way are bound to the map's own and stand open" do
      doors = Enum.filter(spawns(), &Map.has_key?(@doors, &1.creature_id))
      assert length(doors) == map_size(@doors)

      for door <- doors do
        assert door.active_prop_id == @doors[door.creature_id]
        assert door.door_open
        assert door.entity_type == 4
      end
    end

    test "an exit panel stands by the arrival and one in the last chamber, both off the way" do
      at = Map.new(spawns(), &{&1.creature_id, List.to_tuple(&1.position)})

      for {panel, place} <- [{@exit_panel, @arrival}, {@last_exit_panel, @last_chamber}] do
        assert {:ok, %{direction: :exit}} = Instances.portal(panel)
        assert PortalPads.clickable_portal?(panel)
        assert distance(at[panel], marker(place)) < 10.0
        # The way through runs along x = 0.
        assert abs(elem(at[panel], 0)) > 3.0
      end
    end

    test "'Make your way through' is done in the last chamber, not at the portal or on arrival" do
      for side <- @sides do
        {_, objective} = step(side)
        assert ObjectiveRules.location_objective?(objective)
        refute ObjectiveRules.at_location?(objective, side.world, marker(side.marker))
        refute ObjectiveRules.at_location?(objective, @sanctum, marker(@arrival))
        assert ObjectiveRules.at_location?(objective, @sanctum, marker(@last_chamber))
      end
    end

    test "/c tp next goes to the portal from outside and to the last chamber from inside" do
      for side <- @sides do
        {index, _} = step(side)
        outside = %{world_id: side.world, position: {0.0, 0.0, 0.0}}
        inside = %{world_id: @sanctum, position: marker(@arrival)}

        assert {:ok, %{world_id: world, position: position}} =
                 TeleportShortcuts.place_of(side.quest, {:objective, index}, outside)

        assert world == side.world
        assert distance(position, marker(side.marker)) < 5.0

        assert {:ok, %{world_id: @sanctum, position: position}} =
                 TeleportShortcuts.place_of(side.quest, {:objective, index}, inside)

        assert distance(position, marker(@last_chamber)) < 1.0
      end
    end

    test "/c stuck goes to the arrival from deep inside, and out from the arrival" do
      ctx = %{world_id: @sanctum, faction_id: 167, bind: nil, position: marker(@last_chamber)}

      assert {:ok, %{world_id: @sanctum, position: position}, :instance_start, _} =
               Stuck.destination(ctx)

      assert distance(position, marker(@arrival)) < 0.01

      assert {:ok, nil, :instance_exit, _} =
               Stuck.destination(%{ctx | position: marker(@arrival)})
    end

    test "with no recorded way back each faction comes out at its own portal" do
      for side <- @sides do
        back = Instances.default_return(@sanctum, %{faction_id: side.faction})
        assert back.world_id == side.world
        assert distance(back.position, marker(side.marker)) < 5.0
      end
    end
  end

  # -- through the handlers ----------------------------------------------------------

  setup do
    before =
      {Application.get_env(:bezgelor_world, :death_penalty),
       Application.get_env(:bezgelor_world, :death_overrides)}

    on_exit(fn ->
      {penalty, overrides} = before

      if penalty,
        do: Application.put_env(:bezgelor_world, :death_penalty, penalty),
        else: Application.delete_env(:bezgelor_world, :death_penalty)

      Application.put_env(:bezgelor_world, :death_overrides, overrides || %{})
    end)

    :ok
  end

  # A player at the breach with the quest at "Enter the Mysterious Portal": the two steps before it done. Or with
  # `quest` in their log in its place (`nil` for none).
  defp at_the_breach(side, quest \\ %{state: 1, objectives: [1, 1, 0, 0]}) do
    {:ok, account} =
      Accounts.create_account(
        "sanctum#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "SanctumRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {x, y, z} = marker(side.marker)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Sanctumtester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: side.faction,
        level: 15,
        world_id: side.world,
        world_zone_id: side.zone,
        location_x: x,
        location_y: y,
        location_z: z
      })

    MemoryStore.reset(character.id)

    # The city's world is a whole continent: let it load before anyone enters it.
    {:ok, pid} =
      case InstanceSupervisor.start_instance(side.world, 1, %{id: side.world, name: "City"}) do
        {:ok, pid} -> {:ok, pid}
        {:error, {:already_started, pid}} -> {:ok, pid}
      end

    :sys.get_state(pid, 120_000)

    on_exit(fn ->
      MemoryStore.reset(character.id)

      for {world, id} <- Enum.map(Instances.list(), & &1.key) ++ [{side.world, 1}] do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    if quest,
      do:
        MemoryStore.save_quest(
          character.id,
          Map.merge(%{id: side.quest, flags: 2, reset: nil}, quest)
        )

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {character, log_in(state, character)}
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    enter_world(state)
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(packets)
    # The instance occupancy cast reaches the Manager before the next call.
    _ = Manager.call(:list)
    state
  end

  defp guid(character), do: EntityId.player(character.id)

  defp position(state, character) do
    {:ok, entity} = Instance.get_entity(state.session_data.zone_key, guid(character))
    entity.position
  end

  # The player walks through `points`; the connection knows where they are, as it does from their moves.
  defp walk(state, character, points) do
    key = state.session_data.zone_key
    for p <- points, do: Instance.player_moved(key, guid(character), p, nil)
    _ = Instance.info(key)
    put_in(state.session_data.entity.position, List.last(points))
  end

  # Along the axis of the map, through the three doors, on the floor heights of its collision mesh.
  defp walk_through(state, character) do
    walk(state, character, [
      {0.0, 6.28, -18.0},
      {0.0, 2.2, 38.0},
      {0.0, 2.2, 42.0},
      {0.0, 0.75, 144.0},
      {0.0, 2.6, 148.0},
      {0.0, 2.6, 214.0},
      {0.0, 4.2, 261.0},
      {0.0, 4.2, 266.0},
      {0.0, -11.2, 301.0}
    ])
  end

  # The player clicks a portal or a panel within reach and answers its yes/no window with yes; their connection
  # takes them through.
  defp use_unit(state, character, creature_id, spell4_id) do
    key = state.session_data.zone_key
    at = position(state, character)

    assert %{entity: %{guid: unit, position: {x, y, z}}} =
             key
             |> Instance.creatures_in_range(at, 20.0, true)
             |> Enum.find(&(&1.entity.creature_id == creature_id)),
           "no unit #{creature_id} near #{inspect(at)}"

    state = walk(state, character, [{x, y, z - 0.5}])
    cast_id = press(key, character, unit, spell4_id)
    Instance.client_side_interaction(key, guid(character), cast_id, 3)
    Instance.client_side_interaction(key, guid(character), cast_id, 1)

    assert_receive {:use_portal, ^unit}, 5_000
    {packets, state} = Instances.portal_interact(state, unit)
    assert state.session_data[:pending_teleport], "portal refused: #{inspect(packets)}"
    enter_world(state)
  end

  @spell_cooldown 0x0F

  # The click. The portal's spell has a cooldown of 100 ms, which goes with the player through a change of world, and
  # these tests go in and out faster than that: a click refused for the cooldown, and for nothing else, is made again.
  # (20 clicks 20 ms apart: a cooldown that stays longer than that is a fault.)
  defp press(key, character, unit, spell4_id, clicks \\ 20) do
    Instance.activate_unit(key, guid(character), unit, :cast, 1)

    case cast_of(spell4_id) do
      {:refused, @spell_cooldown} when clicks > 1 ->
        Process.sleep(20)
        press(key, character, unit, spell4_id, clicks - 1)

      {:refused, result} ->
        flunk("spell #{spell4_id} was refused: #{result}")

      cast_id ->
        cast_id
    end
  end

  # The cast of the ServerSpellStart of `spell4_id`: its server unique id (32 bits), then the Spell4 id (18). A refusal
  # is a ServerSpellCastResult: the client's cast id (32), the Spell4 id (18), the result (9).
  defp cast_of(spell4_id) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_cast_result, data}} ->
        {:ok, _client_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, id, reader} = PacketReader.read_bits(reader, 18)
        {:ok, result, _} = PacketReader.read_bits(reader, 9)
        if id == spell4_id, do: {:refused, result}, else: cast_of(spell4_id)

      {:"$gen_cast", {:send_packet, :server_spell_start, data}} ->
        {:ok, cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, id, _} = PacketReader.read_bits(reader, 18)
        if id == spell4_id, do: cast_id, else: cast_of(spell4_id)
    after
      5_000 -> flunk("spell #{spell4_id} was not cast")
    end
  end

  defp go_in(state, character, side), do: use_unit(state, character, side.portal, side.spell)

  defp objectives(character, side),
    do: get_in(MemoryStore.dump(character.id), [:quests, side.quest, :objectives])

  defp quest_state(character, side),
    do: get_in(MemoryStore.dump(character.id), [:quests, side.quest, :state])

  defp assert_inside(state, character) do
    assert {@sanctum, instance} = state.session_data.zone_key
    assert instance > 1
    assert distance(position(state, character), marker(@arrival)) < 0.5
  end

  defp assert_at_the_breach(state, character, side) do
    assert state.session_data.zone_key == {side.world, 1}
    assert distance(position(state, character), marker(side.marker)) < 5.0
  end

  for side <- [:exile, :dominion] do
    test "#{side}: through the portal, to the last chamber, where the last step is done, and out" do
      side = unquote(Macro.escape(if side == :exile, do: @exile, else: @dominion))
      {character, state} = at_the_breach(side)

      state = go_in(state, character, side)
      assert_inside(state, character)
      wait_until(fn -> objectives(character, side) == [1, 1, 1, 0] end)
      assert quest_state(character, side) == QuestLog.state(:accepted)

      # The doors stand open in the running map.
      key = state.session_data.zone_key

      for {door, prop} <- @doors do
        assert unit =
                 key
                 |> Instance.creatures_in_range({0.0, 0.0, 150.0}, 400.0, true)
                 |> Enum.find(&(&1.entity.creature_id == door))

        assert unit.spawn_def[:active_prop_id] == prop
        assert Instance.get_creature(key, unit.entity.guid)[:door_open] == true
      end

      state = walk_through(state, character)
      assert objectives(character, side) == [1, 1, 1, 0]

      state = walk(state, character, [marker(@last_chamber)])
      wait_until(fn -> objectives(character, side) == [1, 1, 1, 1] end)
      assert quest_state(character, side) == QuestLog.state(:achieved)
      assert Instance.scripts(key, :errors) == []

      state = use_unit(state, character, @last_exit_panel, @exit_spell)
      assert_at_the_breach(state, character, side)
      assert quest_state(character, side) == QuestLog.state(:achieved)
    end
  end

  describe "nobody is stuck inside" do
    test "the panel by the arrival leads out at once, the step is not done outside, and the portal leads in again" do
      {character, state} = at_the_breach(@exile)
      state = go_in(state, character, @exile)
      assert_inside(state, character)

      state = use_unit(state, character, @exit_panel, @exit_spell)
      assert_at_the_breach(state, character, @exile)

      # At the portal, where the step's own marker is, it does not count any more.
      {x, y, z} = marker(@exile.marker)
      state = walk(state, character, [{x + 3.0, y, z}, {x, y, z}])
      assert objectives(character, @exile) == [1, 1, 1, 0]

      state = go_in(state, character, @exile)
      assert_inside(state, character)
      assert objectives(character, @exile) == [1, 1, 1, 0]
    end

    test "/c leave leads out from anywhere inside" do
      {character, state} = at_the_breach(@exile)
      state = state |> go_in(character, @exile) |> walk_through(character)
      {_packets, state} = Leave.run([], state)
      assert state.session_data[:pending_teleport]
      assert_at_the_breach(enter_world(state), character, @exile)
    end

    test "a player who dies inside wakes on the arrival and can leave" do
      Application.put_env(:bezgelor_world, :death_penalty, :gentle)
      Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 0})

      {character, state} = at_the_breach(@exile)
      state = state |> go_in(character, @exile) |> walk_through(character)
      key = state.session_data.zone_key

      assert {:ok, :killed} = Instance.death_admin(key, guid(character), :kill)
      Instance.resurrect(key, guid(character), Death.flag(:holocrypt))
      assert_receive {:teleport_to, %{source: :holocrypt, world_id: @sanctum} = location}, 5_000
      assert distance(location.position, marker(@arrival)) < 0.5

      {:ok, _packets, state} = BezgelorProtocol.Teleport.teleport_to(state, location)
      state = enter_world(state)
      assert state.session_data.zone_key == key

      state = use_unit(state, character, @exit_panel, @exit_spell)
      assert_at_the_breach(state, character, @exile)
    end

    test "a player who logs out inside comes back inside, or to the breach when the map is gone" do
      {character, state} = at_the_breach(@exile)
      state = go_in(state, character, @exile)
      key = state.session_data.zone_key
      wait_until(fn -> objectives(character, @exile) == [1, 1, 1, 0] end)

      state = Connection.leave_world(state)
      _ = Manager.call(:list)
      state = log_in(state, Characters.get_character(character.id))
      assert state.session_data.zone_key == key

      # A new server has none of the old one's instances; the way back is in the database.
      state = Connection.leave_world(state)
      _ = Manager.call(:list)
      :ok = Instances.force_reset(key)
      InstanceSupervisor.stop_instance(@sanctum, elem(key, 1))

      state = log_in(state, Characters.get_character(character.id))
      assert_at_the_breach(state, character, @exile)
      assert objectives(character, @exile) == [1, 1, 1, 0]
    end

    test "/c stuck typed deep inside leads to the arrival, and typed there out to the breach" do
      previous = Application.get_env(:bezgelor_world, :stuck)
      Application.put_env(:bezgelor_world, :stuck, wait_ms: 1_000)

      {character, state} = at_the_breach(@exile)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_world, :stuck, previous),
          else: Application.delete_env(:bezgelor_world, :stuck)

        Stuck.Cooldowns.clear(character.id)
      end)

      Stuck.Cooldowns.clear(character.id)
      state = state |> go_in(character, @exile) |> walk_through(character)
      key = state.session_data.zone_key

      assert ["Hold still for 1 seconds" <> _, _] =
               Stuck.Chat.run("", stuck_session(state, character), bind: nil)

      assert_receive {:teleport_to, %{world_id: @sanctum} = location}, 6_000
      {:ok, _packets, state} = BezgelorProtocol.Teleport.teleport_to(state, location)
      state = enter_world(state)
      assert state.session_data.zone_key == key
      assert distance(position(state, character), marker(@arrival)) < 0.5

      Stuck.Cooldowns.clear(character.id)

      assert ["Hold still for 1 seconds" <> _, _] =
               Stuck.Chat.run("", stuck_session(state, character), bind: nil)

      assert_receive {:run, _from, _ref, leave}, 6_000
      {:ok, _packets, state} = leave.(state)
      assert_at_the_breach(enter_world(state), character, @exile)
      assert objectives(character, @exile) == [1, 1, 1, 0]
    end

    test "a player who drops the quest inside can leave, and nobody without the quest sees the portal" do
      {character, state} = at_the_breach(@exile)
      refute portal_hidden?(state, character, @exile)
      state = go_in(state, character, @exile)

      state = Connection.leave_world(state)
      _ = Manager.call(:list)
      MemoryStore.delete_quest(character.id, @exile.quest)
      state = log_in(state, Characters.get_character(character.id))
      assert {@sanctum, _} = state.session_data.zone_key

      state = use_unit(state, character, @exit_panel, @exit_spell)
      assert_at_the_breach(state, character, @exile)
      wait_until(fn -> portal_hidden?(state, character, @exile) end)
    end
  end

  # The quest used to be done at the portal, in the city: who has it done keeps it.
  describe "a quest done before" do
    for {label, state} <- [{"done and not handed in", :achieved}, {"handed in", :completed}] do
      test "#{label}: it stays so" do
        for side <- @sides do
          was = QuestLog.state(unquote(state))
          {character, state} = at_the_breach(side, %{state: was, objectives: [1, 1, 1, 1]})

          # At the breach, away from it and back, and after another login
          {x, y, z} = marker(side.marker)
          state = walk(state, character, [{x + 3.0, y, z}, {x, y, z}])
          assert quest_state(character, side) == was

          state = Connection.leave_world(state)
          _ = Manager.call(:list)
          _state = log_in(state, Characters.get_character(character.id))
          assert quest_state(character, side) == was
          assert unquote(state) == :completed or objectives(character, side) == [1, 1, 1, 1]
        end
      end
    end
  end

  defp stuck_session(state, character) do
    {world_id, instance_id} = state.session_data.zone_key

    %{
      in_world: true,
      entity_guid: guid(character),
      world_id: world_id,
      instance_id: instance_id,
      character_id: character.id
    }
  end

  # Is the side's portal out of the player's view (its Creature2 row shows it to a holder of the quest)?
  defp portal_hidden?(state, character, side) do
    zone = :sys.get_state(GenServer.whereis(Instance.via_tuple(side.world, 1)))
    assert state.session_data.zone_key == {side.world, 1}

    assert %{entity: %{guid: unit}} =
             {side.world, 1}
             |> Instance.creatures_in_range(marker(side.marker), 20.0, true)
             |> Enum.find(&(&1.entity.creature_id == side.portal))

    unit in Map.get(zone.player_info[guid(character)], :gated_units, MapSet.new())
  end
end
