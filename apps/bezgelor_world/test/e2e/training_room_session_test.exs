defmodule BezgelorWorld.E2E.TrainingRoomSessionTest do
  @moduledoc """
  The Combat Training Room end to end with a headless client (#103): a level 8
  Exile at the Tremor Ridge teleporters uses the Tanking teleporter (Creature2
  71124, an InstancePortal object of the world data) and arrives in world 3406
  (a micro instance) on the Tanking room's exit marker without a game mode
  dialog; the room's own teleporter, the one it arrived on (70970), takes it back
  to Algoroc. Every
  packet the client receives (apart from the creature flood) is checked by the
  real client's parser.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Zone.Instance
  alias BezgelorWorld.{Instances, TestClient}

  @moduletag timeout: 400_000

  # Tremor Ridge: beside the two teleporters (3718, -1022, -4639) and (3728, -1022, -4639).
  @position {3722.0, -1022.0, -4636.0}
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]
  @interaction_instance_portal 0x24

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_training_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_training_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_training_listener)}
  end

  setup do
    on_exit(fn -> for i <- Instances.list(), do: Instances.force_reset(i.key) end)
    :ok
  end

  defp player(opts \\ []) do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    suffix =
      System.unique_integer([:positive])
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    {x, y, z} = Keyword.get(opts, :position, @position)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Tester" <> suffix,
        sex: 0,
        race: 1,
        class: Keyword.get(opts, :class, 1),
        level: Keyword.get(opts, :level, 8),
        faction_id: Keyword.get(opts, :faction_id, 167),
        world_id: Keyword.get(opts, :world_id, 51),
        world_zone_id: Keyword.get(opts, :world_zone_id, 23),
        location_x: x,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp enter(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle(@unchecked)
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    loaded(client)
  end

  defp loaded(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, _} = TestClient.collect(client, 300)
    TestClient.clear(client)
  end

  defp change_world(client) do
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    {client, Bitwise.band(low + high * 256, 0x7FFF)}
  end

  defp unit_near(zone, creature_id, position) do
    zone
    |> Instance.creatures_in_range(position, 30.0, true)
    |> Enum.find(&(&1.entity.creature_id == creature_id))
  end

  test "the Tanking teleporter takes a player into the room, the room's teleporter out", %{
    port: port
  } do
    p = player()
    client = enter(port, p)

    # The world data's teleporter is a spawned portal object.
    teleporter = unit_near({51, 1}, 71_124, @position)

    assert teleporter,
           "Teleporter to Combat Training Room (Tanking) is not spawned at Tremor Ridge"

    client =
      TestClient.send_packet(
        client,
        :client_entity_interact,
        Wire.interact(teleporter.entity.guid, @interaction_instance_portal)
      )

    {client, 3406} = change_world(client)
    client = loaded(client)

    [%{key: {3406, instance_id}}] =
      Instances.list() |> Enum.filter(&Map.has_key?(&1.occupants, p.character.id))

    guid = BezgelorCore.EntityId.player(p.character.id)
    assert {:ok, %{position: {x, _y, z}}} = Instance.get_entity({3406, instance_id}, guid)
    assert_in_delta x, -282.047, 1.0
    assert_in_delta z, -242.814, 1.0

    # The room's teleporter, the one the player arrived on, is the way out.
    exit_portal = unit_near({3406, instance_id}, 70_970, {-282.047, -118.071, -242.814})
    assert exit_portal, "the room has no exit teleporter"

    client =
      TestClient.send_packet(
        client,
        :client_entity_interact,
        Wire.interact(exit_portal.entity.guid, @interaction_instance_portal)
      )

    {client, 51} = change_world(client)
    client = loaded(client)

    guid = BezgelorCore.EntityId.player(p.character.id)
    assert {:ok, _} = Instance.get_entity({51, 1}, guid)
    TestClient.close(client)
  end

  # The owner's report (2026-10-21): a level 13 Dominion took Support Training 10037 at the
  # Deradune teleporters, got "Use the teleporter in Bloodfire Village to enter the Combat
  # Training Room" (19137) at once, and the teleporter took them nowhere. The client sends
  # nothing for this teleporter (its InstancePortal row 232 is type 0: no click, see
  # Zone.PortalPads), so this session sends only what a real client can: the accept, the zone
  # it reports, and its movement.
  test "a level 13 Dominion with 10037 walks onto the Deradune teleporter into room 4820, credited on arrival",
       %{
         port: port
       } do
    # Where `/c tp quest 10037` put the owner: 6 units from the teleporter (WorldLocation2 50307).
    start = {-5634.71, -982.09, -867.04}
    pad = {-5629.34, -982.01, -870.08}

    p = player(position: start, faction_id: 166, world_id: 22, world_zone_id: 484, level: 13)
    client = enter(port, p)
    client = TestClient.send_packet(client, :client_zone_change, Wire.zone_change(0, 484))

    teleporter = unit_near({22, 1}, 71_103, pad)

    assert teleporter,
           "Teleporter to Combat Training Room (Dominion Tanking) is not spawned in Deradune"

    assert BezgelorWorld.Zone.PortalPads.walk_in?(71_103)

    # The quest from M.A.C. (70963, beside the teleporters); the teleporter, gated on it
    # (Creature2 prerequisiteIdVisibility 38061), comes into view: the server sends it in the same
    # pass as the answer to the accept, so nothing that comes after the accept is thrown away here.
    client = TestClient.clear(client)
    client = TestClient.send_packet(client, :client_quest_accept, Wire.quest_accept(10_037))
    {client, state} = TestClient.expect(client, :server_quest_state_change)
    assert Wire.quest_state(state) == {10_037, 1}

    # Walking about beside it (inside the objective's marker, outside the teleporter): no credit, no trip.
    client =
      Enum.reduce(
        [start, {-5631.5, -982.0, -865.0}, {-5626.0, -982.0, -866.5}, start],
        client,
        fn position, client ->
          Process.sleep(400)
          TestClient.send_packet(client, :client_entity_command, Wire.move(now(), position))
        end
      )

    {client, inbox} = TestClient.collect(client, 1_500)

    assert Enum.any?(inbox, &created?(&1, teleporter.entity.guid)),
           "the teleporter is not sent once 10037 is taken"

    refute Enum.any?(inbox, &match?({:server_quest_objective_update, _}, &1)),
           "19137 credited before the trip"

    refute Enum.any?(inbox, &match?({:server_change_world, _}, &1))

    # Onto the teleporter: into the Dominion Tanking room.
    client = TestClient.send_packet(client, :client_entity_command, Wire.move(now(), pad))
    {client, 3406} = change_world(client)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    client = TestClient.send_packet(client, :client_zone_change, Wire.zone_change(484, 4820))
    {client, update} = TestClient.expect(client, :server_quest_objective_update, 10_000)
    assert Wire.objective_update(update) == {10_037, 0, 1}

    [%{key: {3406, instance_id}}] =
      Instances.list() |> Enum.filter(&Map.has_key?(&1.occupants, p.character.id))

    guid = BezgelorCore.EntityId.player(p.character.id)
    assert {:ok, %{position: {x, _y, z}}} = Instance.get_entity({3406, instance_id}, guid)
    # The Dominion Tanking room (WorldZone 4820, exit location 50335).
    assert_in_delta x, -282.182, 1.0
    assert_in_delta z, 445.852, 1.0

    # Out by the room's teleporter (70970), the one it arrived on: off it (beyond its trigger and
    # re-arm margin, 5 units) and back onto it.
    exit_portal = unit_near({3406, instance_id}, 70_970, {-282.182, -118.071, 445.852})
    assert exit_portal, "the Dominion Tanking room has no exit teleporter"
    {ex, ey, ez} = exit_portal.entity.position
    assert_in_delta ex, -282.182, 0.1
    assert_in_delta ez, 445.852, 0.1
    client = TestClient.clear(client)

    client =
      TestClient.send_packet(
        client,
        :client_entity_command,
        Wire.move(now(), {-282.0, -118.071, 444.0})
      )

    {client, inbox} = TestClient.collect(client, 600)

    refute Enum.any?(inbox, &match?({:server_change_world, _}, &1)),
           "the arrival teleporter fired under the player"

    client =
      TestClient.send_packet(
        client,
        :client_entity_command,
        Wire.move(now(), {-275.0, -118.071, 445.852})
      )

    Process.sleep(400)

    client =
      TestClient.send_packet(client, :client_entity_command, Wire.move(now(), {ex, ey, ez}))

    {client, 22} = change_world(client)
    client = loaded(client)

    guid = BezgelorCore.EntityId.player(p.character.id)
    assert {:ok, _} = Instance.get_entity({22, 1}, guid)
    TestClient.close(client)
  end

  # The day-one Exile runs of 2026-10-22 (bot revision 5): each level 5 character came to
  # Algoroc, reached level 6 there, took a Support Training quest and stepped onto its
  # teleporter, and nothing happened. The portal (row 230, levels 6-50) was checked against
  # the level the connection loaded at world entry (5), so it was refused as too low
  # ("[Instance] ... too low for portal 230", ServerGenericError, no ServerChangeWorld).
  # This session gains its level in play as they did, then walks onto the Exile Healing
  # teleporter (71123) at Tremor Ridge, as an Esper (the Healing quests are for healers).
  test "an Exile who reaches level 6 in Algoroc walks onto the Tremor Ridge Healing teleporter into room 4821, credited on arrival",
       %{port: port} do
    pad = {3718.261, -1022.48, -4639.043}
    # 6 units from the Healing teleporter, on the side away from the Tanking one (9.5 units on).
    start = {3712.5, -1022.4, -4637.0}

    p = player(position: start, level: 5, class: 3, world_zone_id: 13)
    client = enter(port, p)
    guid = BezgelorCore.EntityId.player(p.character.id)
    client = TestClient.send_packet(client, :client_zone_change, Wire.zone_change(0, 13))

    teleporter = unit_near({51, 1}, 71_123, pad)

    assert teleporter,
           "Teleporter to Combat Training Room (Exile Healing) is not spawned at Tremor Ridge"

    assert BezgelorWorld.Zone.PortalPads.walk_in?(71_123)

    # Level 6 in play (as experience from kills and quests brings it): the portal's minimum.
    Instance.grant_xp({51, 1}, guid, BezgelorWorld.Quest.Experience.min_xp_for_level(6), 1)
    assert_level(guid, 6)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    client = TestClient.send_packet(client, :client_quest_accept, Wire.quest_accept(10_043))
    {client, state} = TestClient.expect(client, :server_quest_state_change)
    assert Wire.quest_state(state) == {10_043, 1}
    client = TestClient.clear(client)

    # Beside it: no trip.
    client =
      TestClient.send_packet(
        client,
        :client_entity_command,
        Wire.move(now(), {3713.0, -1022.4, -4635.0})
      )

    {client, inbox} = TestClient.collect(client, 800)
    refute Enum.any?(inbox, &match?({:server_change_world, _}, &1))

    # Onto the teleporter: into the Exile Healing room.
    client = TestClient.send_packet(client, :client_entity_command, Wire.move(now(), pad))
    {client, 3406} = change_world(client)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    client = TestClient.send_packet(client, :client_zone_change, Wire.zone_change(13, 4821))
    {client, update} = TestClient.expect(client, :server_quest_objective_update, 10_000)
    assert Wire.objective_update(update) == {10_043, 0, 1}

    [%{key: {3406, instance_id}}] =
      Instances.list() |> Enum.filter(&Map.has_key?(&1.occupants, p.character.id))

    guid = BezgelorCore.EntityId.player(p.character.id)
    assert {:ok, %{position: {x, _y, z}}} = Instance.get_entity({3406, instance_id}, guid)
    # The Exile Healing room (WorldZone 4821, exit location 50337).
    assert_in_delta x, 199.89, 1.0
    assert_in_delta z, -242.872, 1.0

    TestClient.close(client)
  end

  # Report 573 (build ae49b2155, 2026-12-10): a level 6 Exile Engineer with the Artillerybot out
  # stepped onto the Tanking teleporter beside M.A.C. at Glenview's Bulwark (Celestion, WorldZone
  # 1569, Creature2 71124) and the client crashed. This session takes the same route: in
  # Glenview's Bulwark with its path episode given and the Tanking quest taken, Artillerybot
  # summoned, onto the teleporter.
  # Everything the client receives from the ServerChangeWorld on is checked by the client's
  # parser, and the client is never sent a path episode it already holds since the last path log
  # (the client crash on arrival fixed in 836bfdbf9, after that build).
  test "an Engineer with the Artillerybot out steps onto the Glenview's Bulwark teleporter into room 4819",
       %{port: port} do
    pad = {986.01, -899.44, -3062.42}
    start = {993.5, -899.8, -3058.0}

    # The first entry into world 51 can time out while its captured spawns finish loading.
    {:ok, zone} = BezgelorWorld.Zone.InstanceSupervisor.get_or_start_instance(51, 1)
    assert %{creature_count: count} = GenServer.call(zone, :info, 120_000)
    assert count > 0

    p = player(position: start, level: 6, class: 2, world_zone_id: 1569)

    # Soldier progress in Algoroc (episode 40, mission 208) and Celestion (episode 256, mission
    # 1711): every path log sends these episodes.
    for mission <- [208, 1711] do
      BezgelorWorld.Path.Store.impl().save_mission(p.character.id, %{
        mission_id: mission,
        completed: false,
        objective_flags: 1,
        state_flags: 0
      })
    end

    client = enter(port, p)
    guid = BezgelorCore.EntityId.player(p.character.id)
    client = TestClient.send_packet(client, :client_zone_change, Wire.zone_change(0, 1569))
    {client, _} = TestClient.collect(client, 800)

    teleporter = unit_near({51, 1}, 71_124, pad)

    assert teleporter,
           "Teleporter to Combat Training Room (Tanking) is not spawned at Glenview's Bulwark"

    assert BezgelorWorld.Zone.PortalPads.walk_in?(71_124)

    # "Support Training: Tanking" (10070) from the M.A.C. beside it: the pad is lit and fires.
    client = TestClient.send_packet(client, :client_quest_accept, Wire.quest_accept(10_070))
    {client, state} = TestClient.expect(client, :server_quest_state_change)
    assert Wire.quest_state(state) == {10_070, 1}

    # Artillerybot (Spell4Base 27002, Spell4 42814 at level 4).
    index =
      p.character
      |> BezgelorProtocol.AbilityPackets.abilities()
      |> Enum.find_index(&(&1 == 27_002))

    assert index, "a level 6 Engineer does not know Artillerybot"
    client = TestClient.clear(client)
    client = TestClient.send_packet(client, :client_cast_spell, Wire.cast_spell(1, index, 0))
    {client, spawned} = TestClient.expect(client, :server_pet_spawned, 15_000)
    <<pet::little-32, _::binary>> = spawned
    {client, _} = TestClient.collect(client, 1_500)
    client = TestClient.clear(client)

    # A step beside it (the first step after an arrival never uses a pad), then onto it.
    client =
      TestClient.send_packet(
        client,
        :client_entity_command,
        Wire.move(now(), {991.0, -899.6, -3059.5})
      )

    Process.sleep(400)
    client = TestClient.send_packet(client, :client_entity_command, Wire.move(now(), pad))
    client = until(client, :server_change_world, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    client = until(client, :server_player_entered_world, 60_000)
    client = TestClient.send_packet(client, :client_zone_change, Wire.zone_change(0, 4819))
    {client, inbox} = TestClient.collect(client, 3_000)

    {_before, [{:server_change_world, <<low, high, _::binary>>} | after_change]} =
      Enum.split_while(inbox, &(elem(&1, 0) != :server_change_world))

    assert Bitwise.band(low + high * 256, 0x7FFF) == 3406

    IO.puts(
      "\nreport 573 route: pet #{pet}; after ServerChangeWorld: " <>
        Enum.map_join(after_change, " ", &describe/1)
    )

    # Each path log empties the client's episodes; an episode sent twice after one crashed it.
    twice =
      after_change
      |> Enum.chunk_by(&(elem(&1, 0) == :server_path_initialise))
      |> Enum.flat_map(fn packets ->
        ids =
          for {:server_path_episode_progress, <<a, b, _::binary>>} <- packets,
              do: Bitwise.band(a + b * 256, 0x3FFF)

        ids -- Enum.uniq(ids)
      end)

    episodes =
      for {:server_path_episode_progress, <<a, b, _::binary>>} <- after_change,
          do: Bitwise.band(a + b * 256, 0x3FFF)

    assert 256 in episodes, "the Celestion episode is not sent on arrival: #{inspect(episodes)}"
    assert twice == [], "episodes sent twice in one path log: #{inspect(twice)}"

    # The world change drops every unit but the player: a command for a unit the client has not
    # been sent since then fails the client's message (the Artillerybot follows its owner, so its
    # moves are on their way as the player steps onto the pad; fixed in 21e78e272).
    {unknown, _known} =
      Enum.reduce(after_change, {[], MapSet.new([guid])}, fn
        {:server_entity_create, <<unit::little-32, _::bits>>}, {unknown, known} ->
          {unknown, MapSet.put(known, unit)}

        {:server_entity_command, <<unit::little-32, _::bits>>}, {unknown, known} ->
          if MapSet.member?(known, unit), do: {unknown, known}, else: {[unit | unknown], known}

        _, acc ->
          acc
      end)

    assert unknown == [],
           "commands for units the client does not know: #{inspect(Enum.uniq(unknown))}"

    [%{key: {3406, instance_id}}] =
      Instances.list() |> Enum.filter(&Map.has_key?(&1.occupants, p.character.id))

    assert {:ok, %{position: {x, _y, z}}} = Instance.get_entity({3406, instance_id}, guid)
    assert_in_delta x, -282.047, 1.0
    assert_in_delta z, -242.814, 1.0

    TestClient.close(client)
  end

  # Receive until `opcode` is in the inbox, keeping everything in order.
  defp until(client, opcode, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout

    Stream.repeatedly(fn -> nil end)
    |> Enum.reduce_while(client, fn _, client ->
      {client, inbox} = TestClient.collect(client, 200)

      cond do
        Enum.any?(inbox, &(elem(&1, 0) == opcode)) -> {:halt, client}
        System.monotonic_time(:millisecond) > deadline -> flunk("no #{opcode}")
        true -> {:cont, client}
      end
    end)
  end

  defp describe({:server_pet_despawned, <<unit::little-32, _::binary>>}),
    do: "server_pet_despawned(#{unit})"

  defp describe({:server_path_episode_progress, <<a, b, _::binary>>}),
    do: "server_path_episode_progress(#{Bitwise.band(a + b * 256, 0x3FFF)})"

  defp describe({opcode, _}), do: Atom.to_string(opcode)

  # The zone has the player at `level` (experience is applied in the zone process).
  defp assert_level(guid, level, tries \\ 100) do
    case Instance.get_entity({51, 1}, guid) do
      {:ok, %{level: ^level}} ->
        :ok

      _ when tries > 0 ->
        Process.sleep(50)
        assert_level(guid, level, tries - 1)

      other ->
        flunk("not level #{level}: #{inspect(other, limit: 5)}")
    end
  end

  defp now, do: rem(System.monotonic_time(:millisecond), 0xFFFFFFFF)

  # A ServerEntityCreate of unit `guid`.
  defp created?({:server_entity_create, <<unit::little-32, _::bits>>}, guid), do: unit == guid
  defp created?(_packet, _guid), do: false
end
