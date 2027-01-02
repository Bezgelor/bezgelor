defmodule BezgelorWorld.Quest.EarnestRequestTest do
  @moduledoc """
  "An Earnest Request" (9306), an item's imbuement: the Cassian Urn is picked up, and the Ghost of Lady Maxia leads its
  carrier to the hilltop graveyard (`BezgelorWorld.Escorts`, QuestObjective 17791). When she arrives the imbuement is
  done and its bonus works at once.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase

  alias BezgelorDb.{Repo, WornCache}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.Handler.PackedWorldHandler
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.{ClientGate, Escorts, Imbuements}
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.Instance

  # Doom-A-Tron 999, an implant, and the slot it is worn in; the bag slot it is put in.
  @item 40_358
  @worn {0, 10}
  @bagged {1, 3}

  @quest 9306
  @walk 17_791
  @urn 54_885
  @ghost 54_883
  @guide 54_896
  @urn_at {-2582.0, -864.19, -1949.0}
  @graveyard {-2554.221, -820.218, -2113.376}

  setup do
    for {key, value} <- [escort_speed: 400.0, escort_park_ms: 100] do
      Application.put_env(:bezgelor_world, key, value)
      on_exit(fn -> Application.delete_env(:bezgelor_world, key) end)
    end

    zone =
      start_zone(
        world_id: 22,
        instance_id: 830_000 + System.unique_integer([:positive]),
        scripts: [{:map, [22], BezgelorWorld.Scripts.Escorts, %{world_id: 22, slug: {:escorts, 22}}}]
      )

    # (after the zone: its start gives the test a database connection of its own)
    {id, item} = carrier()
    {:ok, route} = Escorts.route(@walk)
    {:ok, id: id, item: item, zone: zone, route: route}
  end

  # A character who wears the item.
  defp carrier do
    character =
      create_character!(create_account("urn").id, %{level: 15, world_id: 22, world_zone_id: 857})

    id = character.id
    {_equipped, slot} = @worn

    item =
      Repo.insert!(%InventoryItem{
        character_id: id,
        item_id: @item,
        container_type: :equipped,
        slot: slot
      })

    WornCache.invalidate(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {id, item}
  end

  test "the urn and the ghost stand where the walk begins, and it ends at the graveyard", %{zone: zone, route: route} do
    assert [_] = creatures_of(zone, @urn, @urn_at, 1.0)
    assert [_] = creatures_of(zone, @ghost, @urn_at, 6.0)
    assert creatures_of(zone, @guide, @urn_at, 300.0) == []

    assert %{quest_id: @quest, index: 1, kind: :escort, creature_id: @guide} = route
    assert flat(hd(route.points), @urn_at) < 3.0
    assert flat(List.last(route.points), @graveyard) < 5.0
    # Over the ravine by the client's bridge (y -837), not on its floor (-858).
    over = Enum.min_by(route.points, &flat(&1, {-2518.0, 0.0, -2037.0}))
    assert flat(over, {-2518.0, 0.0, -2037.0}) < 5.0
    assert elem(over, 1) > -845.0
    # The client's own way (Spline2 17765): no leg climbs or falls like a wall, the player walks along.
    for [{_, y1, _} = a, {_, y2, _} = b] <- Enum.chunk_every(route.points, 2, 1, :discard) do
      assert abs(y2 - y1) <= 1.1 * flat(a, b) + 0.3
    end
  end

  test "with the urn in hand the ghost walks to the graveyard, and there the imbuement is done", ctx do
    %{id: id, item: item, zone: zone} = ctx
    follow_from_afar()
    accept(id, [1, 0])
    guid = enter_near(zone, id)
    before = properties(zone, guid)
    assert_action(zone, {:say, _, {:text_id, 525_878}}, 3_000)
    # (the packets of the entry, the character's properties among them, are out of the way of the check below)
    collect_packets_for(300)
    assert_action(zone, {:advance_objective, ^guid, @walk, 1}, 15_000)
    # The client's timed challenge "Carry the Cassian Urn to the graveyard before time runs out" is done with it.
    assert Enum.any?(actions(zone), &match?({_, {:challenge, ^guid, {:advance, 1}, 1054}}, &1))
    # (the script's record keeps the last actions only: her first line is out of it by now)
    said = for {_, {:say, _, {:text_id, text}}} <- actions(zone), text != 525_878, do: text
    assert said == [525_880, 565_775]

    assert eventually(fn -> quest(id).state == QuestLog.state(:completed) end, 3_000)
    assert Repo.get!(InventoryItem, item.id).imbuement_progress == 1

    # The zone reckons with the bonus, and the player's client is sent the properties again.
    [property | _] = @item |> Imbuements.budgets(1) |> Map.keys()
    assert eventually(fn -> Map.get(properties(zone, guid), property, 0.0) > Map.get(before, property, 0.0) end, 3_000)
    sent = for {:server_entity_properties_update, data} <- collect_packets_for(300), do: sent_value(data, guid, property)
    assert Enum.any?(sent, &(&1 != nil and &1 > Map.get(before, property, 0.0))), inspect(sent)
    assert eventually(fn -> creatures_of(zone, @guide, @urn_at, 400.0) == [] end, 3_000)
  end

  # Reports 4479 and 4535 (#4089): the urn did nothing when it was used.
  test "a press of the urn picks it up", %{id: id, zone: zone} do
    accept(id, [0, 0])
    guid = enter_near(zone, id)
    [urn] = creatures_of(zone, @urn, @urn_at, 1.0)
    Instance.activate_unit(zone, guid, urn.entity.guid, :cast, 1)
    assert eventually(fn -> hd(quest(id).objectives) >= 1 end, 5_000)
  end

  test "before the urn is picked up she calls the player once and does not walk", %{id: id, zone: zone} do
    accept(id, [0, 0])
    enter_near(zone, id)
    assert_action(zone, {:say, _, {:text_id, 565_087}}, 3_000)
    Process.sleep(2_200)
    assert length(for {_, {:say, _, {:text_id, 565_087}}} <- actions(zone), do: :called) == 1
    assert creatures_of(zone, @guide, @urn_at, 400.0) == []
  end

  test "she calls a player who falls behind once, and scolds one she has lost", %{id: id, zone: zone} do
    accept(id, [1, 0])
    guid = enter_near(zone, id)
    assert eventually(fn -> creatures_of(zone, @guide, @urn_at, 400.0) != [] end, 3_000)

    # Behind the urn, away from the way: farther than she waits for (25 m), nearer than she gives up (100 m).
    {x, y, z} = @urn_at
    Instance.player_moved(zone, guid, {x - 40.0, y, z + 40.0}, nil)
    assert_action(zone, {:say, _, {:text_id, 538_352}}, 4_000)
    Process.sleep(2_200)
    assert length(for {_, {:say, _, {:text_id, 538_352}}} <- actions(zone), do: :called) == 1

    # Near enough for her to go on, but not caught up: she stops farther on and does not say it again.
    [guide] = creatures_of(zone, @guide, @urn_at, 400.0)
    {gx, gy, gz} = guide.entity.position
    Instance.player_moved(zone, guid, {gx - 20.0, gy, gz}, nil)
    assert eventually(fn -> hd(creatures_of(zone, @guide, @urn_at, 400.0)).entity.position != guide.entity.position end, 3_000)
    Process.sleep(2_200)
    assert length(for {_, {:say, _, {:text_id, 538_352}}} <- actions(zone), do: :called) == 1

    Instance.player_moved(zone, guid, {x - 150.0, y, z + 150.0}, nil)
    assert_action(zone, {:say, _, {:text_id, 538_350}}, 4_000)
    assert eventually(fn -> creatures_of(zone, @guide, @urn_at, 400.0) == [] end, 3_000)
  end

  # Reports 4479 and 4535: the quest at 0/1, the urn there to be used, its cast run to the end, and nothing counted. That is
  # what a player saw whose item was in the bags.
  test "with the item in the bags there is no quest and no urn, and with it on again both are back",
       ctx do
    %{id: id, zone: zone} = ctx
    accept(id, [0, 0])
    guid = enter_near(zone, id)
    [urn] = creatures_of(zone, @urn, @urn_at, 1.0)
    ClientGate.assert_offered(zone, guid, urn)

    collect_packets_for(300)
    move_item(ctx, @worn, @bagged)

    assert eventually(fn -> log(zone, guid).quests == %{} end, 3_000),
           "the quest stays in the log without its item"

    assert told_states(300) == [0]
    assert {:closed, _} = ClientGate.offer(zone, guid, urn)

    move_item(ctx, @bagged, @worn)

    assert eventually(fn -> log(zone, guid).quests != %{} end, 3_000)
    assert %{state: 1, objectives: [0, 0]} = log(zone, guid).quests[@quest]

    assert told_states(300) == [1]
    ClientGate.assert_offered(zone, guid, urn)

    press(zone, guid, urn)
    assert eventually(fn -> quest(id).objectives == [1, 0] end, 5_000)
    assert eventually(fn -> creatures_of(zone, @guide, @urn_at, 400.0) != [] end, 3_000)
  end

  test "with the item off on the way the ghost goes, and with it on again she sets out once more",
       ctx do
    %{id: id, item: item, zone: zone} = ctx
    accept(id, [1, 0])
    guid = enter_near(zone, id)
    assert eventually(fn -> creatures_of(zone, @guide, @urn_at, 400.0) != [] end, 3_000)

    move_item(ctx, @worn, @bagged)

    assert eventually(fn -> creatures_of(zone, @guide, @urn_at, 400.0) == [] end, 3_000),
           "the ghost walks on for a player without the item"

    assert log(zone, guid).quests == %{}

    follow_from_afar()
    move_item(ctx, @bagged, @worn)
    assert eventually(fn -> quest(id).state == QuestLog.state(:completed) end, 15_000)
    assert Repo.get!(InventoryItem, item.id).imbuement_progress == 1
  end

  test "two players take the urn at once: each has it, a ghost and the imbuement",
       %{zone: zone} = ctx do
    follow_from_afar()
    {other, other_item} = carrier()
    [urn] = creatures_of(zone, @urn, @urn_at, 1.0)
    players = for id <- [ctx.id, other], do: {id, enter_near(zone, id)}
    # (the item gives the quest: nothing was saved for them)
    for {id, _guid} <- players do
      assert eventually(fn -> quest(id) != nil end, 3_000)
      assert %{state: 1, objectives: [0, 0]} = quest(id)
    end

    for {_id, guid} <- players, do: press(zone, guid, urn)

    for {id, guid} <- players do
      assert_action(zone, {:advance_objective, ^guid, @walk, 1}, 20_000)
      assert eventually(fn -> quest(id).state == QuestLog.state(:completed) end, 3_000)
    end

    for item <- [ctx.item, other_item],
        do: assert(Repo.get!(InventoryItem, item.id).imbuement_progress == 1)
  end

  # The player need not keep up with her.
  defp follow_from_afar do
    for key <- [:escort_wait_range, :escort_fail_range] do
      Application.put_env(:bezgelor_world, key, 10_000.0)
      on_exit(fn -> Application.delete_env(:bezgelor_world, key) end)
    end
  end

  # F at the urn, as the client sends it: ClientActivateUnitCast (cast id 32 bits, unit 32).
  defp press(zone, guid, unit) do
    body =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_uint32(unit.entity.guid)

    client_sends(0x0097, body, session(zone, guid))
  end

  # The item dragged from one place to another: ClientItemMove (two of location 9 bits, index 32).
  defp move_item(%{id: id, zone: zone}, from, to) do
    body =
      for {location, index} <- [from, to], reduce: PacketWriter.new() do
        w -> w |> PacketWriter.write_bits(location, 9) |> PacketWriter.write_uint32(index)
      end

    session = Map.put(session(zone, player_guid(id)), :character_id, id)

    assert {:reply_multi_world_encrypted, [{:server_item_move, _}], _} =
             client_sends(0x0182, body, session)
  end

  defp session({world_id, instance_id}, guid),
    do: %{world_id: world_id, instance_id: instance_id, entity_guid: guid}

  # In the client's ClientPackedWorld, through the connection's handler.
  defp client_sends(opcode, body, session) do
    inner =
      <<opcode::little-16, body |> PacketWriter.flush_bits() |> PacketWriter.to_binary()::binary>>

    packed = <<0, byte_size(inner) + 4::little-32, inner::binary>>
    PackedWorldHandler.handle(packed, %{connection_type: :world, session_data: session})
  end

  # The states of the quest that the ServerQuestStateChange packets of the next `ms` name (quest 15 bits, state 32).
  defp told_states(ms) do
    for {:server_quest_state_change, data} <- collect_packets_for(ms),
        {:ok, @quest, reader} <- [PacketReader.read_bits(PacketReader.new(data), 15)] do
      {:ok, state, _reader} = PacketReader.read_uint32(reader)
      state
    end
  end

  defp log({world, instance}, guid),
    do:
      :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance))).player_info[guid].quests

  # The value of `property` in the player's ServerEntityPropertiesUpdate, or nil.
  defp sent_value(<<guid::little-32, _count, entries::binary>>, guid, property) do
    for(<<id, _base::little-float-32, value::little-float-32 <- entries>>, id == property, do: value) |> List.last()
  end

  defp sent_value(_data, _guid, _property), do: nil

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])

  defp properties({world, instance}, guid),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance))).player_info[guid].properties

  defp accept(id, objectives),
    do: MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil})

  defp enter_near(zone, id) do
    {x, y, z} = @urn_at
    enter(zone, connection(), id: id, position: {x + 2.0, y, z}, character: [level: 15, faction_id: 166], health: 1_000_000)
  end

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))
end
