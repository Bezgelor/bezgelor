defmodule BezgelorWorld.Quest.IntoTheFlamesTest do
  @moduledoc """
  "[Dungeon] Into the Flames" (9446, Dominion): it has no steps and is handed in to the Toric Antevian hologram
  (Creature2 47082) inside the Ruins of Kel Voreth, at the quest's receiver location (WorldLocation2 45073).

  A player walks the whole quest here through the real handlers: accept it at the Bounty Board of Outpost Dawn, go
  through the portal in Auroria, hand it in inside. The test process is the player's connection.

  The quest's other location (WorldLocation2 45075, world 22) is the client's marker for a player who is still
  outside, 26 m from the portal. The client's hologram can be used only while the dungeon's event has its briefing
  open (Prerequisite 19203), so one that stands out there takes nothing in.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorCore.EntityId
  alias BezgelorData.{Instances, Store}
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.Instances, as: Portals
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog, Relations}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PublicEvents}

  @moduletag timeout: 300_000

  @quest 9446
  @auroria 22
  @kel_voreth 1336
  @toric 47_082
  @board 37_587
  @portal 33_528
  # Prerequisite 19203: the dungeon's briefing (event 161, objective 1695) is Active.
  @gate 19_203
  @briefing 1695
  @receiver_inside 45_073
  @marker_outside 45_075

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  # A yaw of 0 looks along -z. Facing: the place is within 60 degrees of where the unit looks.
  defp facing?(%{position: {x, _, z}, rotation: {yaw, _, _}}, {px, _, pz}) do
    ahead = -:math.sin(yaw) * (px - x) - :math.cos(yaw) * (pz - z)
    ahead > 0.5 * distance({x, 0.0, z}, {px, 0.0, pz})
  end

  defp units(zone, creature_id, at, range) do
    zone
    |> Instance.creatures_in_range(at, range, true)
    |> Enum.map(& &1.entity)
    |> Enum.filter(&(&1.creature_id == creature_id))
  end

  defp player do
    {:ok, account} =
      Accounts.create_account(
        "flames#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    {:ok, pid} =
      case InstanceSupervisor.start_instance(@auroria, 1, %{id: @auroria, name: "Olyssia"}) do
        {:ok, pid} -> {:ok, pid}
        {:error, {:already_started, pid}} -> {:ok, pid}
      end

    # The world is a whole continent: let it load before anyone enters it.
    :sys.get_state(pid, 120_000)

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "FlamesRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {x, y, z} = marker(23_371)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Flamestester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 166,
        # (the portal lets level 22 and up in, InstancePortal 26)
        level: 22,
        world_id: @auroria,
        world_zone_id: 667,
        location_x: x,
        location_y: y,
        location_z: z
      })

    MemoryStore.reset(character.id)

    on_exit(fn ->
      MemoryStore.reset(character.id)

      for {world, id} <- Enum.map(Portals.list(), & &1.key) ++ [{@auroria, 1}] do
        Portals.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    {character, enter_world(state)}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(packets)
    _ = Manager.call(:list)
    state
  end

  defp guid(character), do: EntityId.player(character.id)

  defp position(state, character) do
    {:ok, entity} = Instance.get_entity(state.session_data.zone_key, guid(character))
    entity.position
  end

  defp walk(state, character, points) do
    key = state.session_data.zone_key
    for p <- points, do: Instance.player_moved(key, guid(character), p, nil)
    _ = Instance.info(key)
    put_in(state.session_data.entity.position, List.last(points))
  end

  defp quest_state(character),
    do: get_in(MemoryStore.dump(character.id), [:quests, @quest, :state])

  # The player as the hologram's gate reads them.
  defp gate_open?(state, character) do
    {world, id} = state.session_data.zone_key
    zone = :sys.get_state(Instance.via_tuple(world, id), 60_000)
    Prerequisite.met?(@gate, PublicEvents.unit_view(zone, guid(character)))
  end

  defp briefing(state) do
    event = Instance.scripts(state.session_data.zone_key, :public_events)[161]
    Enum.find(event.objective_states, &(&1.id == @briefing))
  end

  defp accept(state, character) do
    [board | _] = units(state.session_data.zone_key, @board, marker(23_371), 120.0)
    state = walk(state, character, [board.position])
    Instance.quest_accept(state.session_data.zone_key, guid(character), @quest)
    # (no steps: it is Achieved on accept)
    wait_until(fn -> quest_state(character) == QuestLog.state(:achieved) end)
    state
  end

  # Up to the portal, the game mode dialog, Enter.
  defp enter_dungeon(state, character, difficulty) do
    [portal | _] = units(state.session_data.zone_key, @portal, marker(@marker_outside), 60.0)
    state = walk(state, character, [marker(@marker_outside), portal.position])
    {[_dialog], state} = Portals.portal_interact(state, portal.guid)

    {packets, state} =
      Portals.set_settings(state, %{
        instance_portal_unit_id: portal.guid,
        difficulty: difficulty,
        prime_level: 0,
        rally: 0
      })

    assert state.session_data[:pending_teleport], "portal refused: #{inspect(packets)}"
    state = enter_world(state)
    assert {@kel_voreth, _} = state.session_data.zone_key
    state
  end

  for {name, difficulty} <- [normal: 0, veteran: 1] do
    test "accepted at the board, handed in to Toric inside (#{name})" do
      {character, state} = player()
      state = accept(state, character)
      state = enter_dungeon(state, character, unquote(difficulty))

      # He stands a few steps from where the player arrives.
      [toric] = units(state.session_data.zone_key, @toric, marker(@receiver_inside), 1.0)
      assert distance(toric.position, position(state, character)) < 12.0
      assert facing?(toric, position(state, character)), "Toric has his back to the arriving player"
      wait_until(fn -> gate_open?(state, character) end)

      # The client is told the briefing is open: it judges the hologram's gate itself.
      assert_receive {:"$gen_cast", {:send_packet, :server_public_event_start, _}}, 5_000

      # The talk is what the briefing asks for (a TalkTo objective), so it counts, but the briefing stays open: were it
      # done, the client would close the hand-in window of the whole group.
      Instance.entity_interact(state.session_data.zone_key, guid(character), toric.guid)
      assert %{count: 1, status: :active} = briefing(state)
      assert gate_open?(state, character), "the talk shut the hologram's gate"

      Instance.quest_complete(state.session_data.zone_key, guid(character), @quest, 0, false)
      wait_until(fn -> quest_state(character) == QuestLog.state(:completed) end)
    end
  end

  # The briefing belongs to the dungeon's event. Its end takes the gate with it, so the client offers the hologram no
  # more in this instance; a fresh one opens it again (the walks above each start one).
  test "the hologram's gate shuts when the last boss falls" do
    {character, state} = player()
    state = accept(state, character)
    state = enter_dungeon(state, character, 0)
    wait_until(fn -> gate_open?(state, character) end)

    Instance.scripts(
      state.session_data.zone_key,
      {:signal_maps, "boss_down", %{"boss" => "trogun"}}
    )

    wait_until(fn -> not gate_open?(state, character) end)
  end

  test "the hologram's gate is shut in Auroria, and no hologram stands there" do
    {character, state} = player()
    state = accept(state, character)
    state = walk(state, character, [marker(@marker_outside)])

    refute gate_open?(state, character)
    assert units(state.session_data.zone_key, @toric, marker(@marker_outside), 200.0) == []
    assert @toric in Relations.receivers(@quest)
  end

  test "the quest's outside marker is the way to the portal" do
    {:ok, %{worldId: @auroria}} = Store.get_world_location(@marker_outside)
    {:ok, %{worldId: @kel_voreth}} = Store.get_world_location(@receiver_inside)

    entrance =
      Enum.find(Instances.for_world(@kel_voreth)["entrances"], &(&1["creature_id"] == @portal))

    assert distance(List.to_tuple(entrance["position"]), marker(@marker_outside)) < 30.0
  end

  test "the briefing is an objective the client's gate names" do
    {:ok, row} = Store.get(:prerequisites, @gate)
    assert {row.prerequisiteTypeId0, row.objectId0, row.value0} == {118, @briefing, 1}
  end
end
