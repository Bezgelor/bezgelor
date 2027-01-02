defmodule BezgelorWorld.Handler.InspectHandlerTest do
  @moduledoc """
  ClientInspectPlayerRequest end to end: another player in the zone is inspected and the reply
  carries that player's equipped items, not their bags (production report 696, "cant inspect
  people"), after the properties the window works out their assault and support power and the other attributes from.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.Handler.InspectHandler
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @chest 81_359
  @weapon 81_346
  @in_bag 447

  setup do
    email = "inspect#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "InspectRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Inspected#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 1
      })

    stored = [{@chest, :equipped, 0}, {@weapon, :equipped, 16}, {@in_bag, :bag, 3}]

    for {item_id, container, slot} <- stored do
      {:ok, _} =
        %InventoryItem{}
        |> InventoryItem.changeset(%{
          character_id: character.id,
          item_id: item_id,
          container_type: container,
          bag_index: 0,
          slot: slot,
          quantity: 1,
          max_stack: 1
        })
        |> Repo.insert()
    end

    world_id = 931_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 1,
      position: {0.0, 0.0, 0.0}
    }

    :ok =
      Instance.enter(
        {world_id, 1},
        entity,
        Map.put(character, :appearance, nil),
        own_client(self())
      )

    # The inspector: another session in the same world.
    {:ok,
     guid: guid,
     state: inspector(world_id, 167),
     character_id: character.id,
     character: character,
     entity: entity}
  end

  defp inspector(world_id, faction) do
    id = 900_000_000 + System.unique_integer([:positive])

    entity = %Entity{
      guid: EntityId.player(id),
      type: :player,
      name: "Inspector",
      level: 1,
      position: {0.0, 0.0, 0.0}
    }

    character = %{
      id: id,
      class: 1,
      race: 1,
      level: 1,
      total_xp: 0,
      faction_id: faction,
      active_path: 0
    }

    idle = spawn_link(fn -> Process.sleep(:infinity) end)
    :ok = Instance.enter({world_id, 1}, entity, character, idle)

    %{
      session_data: %{
        character_id: id,
        world_id: world_id,
        instance_id: 1,
        entity_guid: entity.guid
      }
    }
  end

  # The inspected player's own connection: what the zone tells it of its properties.
  defp own_client(test) do
    spawn_link(fn ->
      Stream.repeatedly(fn ->
        receive do
          {:"$gen_cast", {:send_packet, :server_entity_properties_update, data}} ->
            send(test, {:own, data})

          _ ->
            :ok
        end
      end)
      |> Stream.run()
    end)
  end

  # {unit id, %{property => {base, value}}}
  defp properties(binary) do
    {:ok, unit_id, r} = PacketReader.read_bits(PacketReader.new(binary), 32)
    {:ok, count, r} = PacketReader.read_bits(r, 8)

    {list, _r} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, id, r} = PacketReader.read_bits(r, 8)
        {:ok, base, r} = PacketReader.read_float32(r)
        {:ok, value, r} = PacketReader.read_float32(r)
        {{id, {base, value}}, r}
      end)

    assert length(Enum.uniq_by(list, &elem(&1, 0))) == count
    {unit_id, Map.new(list)}
  end

  defp request(unit_id),
    do: PacketWriter.new() |> PacketWriter.write_uint32(unit_id) |> PacketWriter.to_binary()

  # UnitId, the 5-bit count, and the first Item's Guid, Unknown0, ItemId and ItemLocation.
  defp decode(binary) do
    {:ok, unit_id, r} = PacketReader.read_bits(PacketReader.new(binary), 32)
    {:ok, count, r} = PacketReader.read_bits(r, 5)
    {:ok, _guid, r} = PacketReader.read_bits(r, 64)
    {:ok, _unknown, r} = PacketReader.read_bits(r, 64)
    {:ok, item_id, r} = PacketReader.read_bits(r, 18)
    {:ok, location, r} = PacketReader.read_bits(r, 9)
    {:ok, slot, _r} = PacketReader.read_bits(r, 32)
    {unit_id, count, {item_id, location, slot}}
  end

  test "the reply lists the inspected player's equipped items", %{guid: guid, state: state} do
    assert {:reply_multi_world_encrypted,
            [{:server_entity_properties_update, _}, {:server_inspect_player_response, payload}],
            _state} =
             InspectHandler.handle(request(guid), state)

    {unit_id, count, first} = decode(payload)
    assert unit_id == guid
    assert count == 2
    # Equipped (location 0): the chest piece in slot 0 comes first.
    assert first == {@chest, 0, 0}
  end

  # Assault power and support power of an inspected player read 0: the inspecting client had only the two maxima.
  test "the inspecting client has the properties the player's own client has, ahead of the items",
       ctx do
    assert_receive {:own, own}, 3_000
    guid = ctx.guid
    assert {^guid, own} = properties(own)

    assert {:reply_multi_world_encrypted,
            [{:server_entity_properties_update, told}, {:server_inspect_player_response, _}],
            _state} =
             InspectHandler.handle(request(guid), ctx.state)

    assert {^guid, told} = properties(told)

    # AssaultRating, SupportRating, Armor, BaseCritChance, CriticalHitSeverityMultiplier, BaseMultiHitChance
    # (one the player's own client was not told has the default there, and is told so here)
    for id <- [35, 36, 42, 102, 127, 154] do
      default = BezgelorData.Store.unit_property_default(id)
      assert told[id] == Map.get(own, id, {default, default}), "property #{id}"
    end

    for id <- [35, 36], {_, value} = told[id], do: assert(value > 0, "property #{id}")

    # How the unit moves is not told: nobody would say when it changes.
    assert is_map_key(own, 100)
    moves = [100, 110, 129, 130, 180, 191]
    assert Map.keys(own) -- Map.keys(told) == Enum.filter(moves, &is_map_key(own, &1))
    refute Enum.any?(moves, &is_map_key(told, &1))
  end

  # The client keeps each property it was told until it is told another value.
  test "a second look takes back what the player no longer has", ctx do
    world = ctx.state.session_data.world_id
    first = told(ctx)

    # The same player without the chest and the weapon
    for item_id <- [@chest, @weapon],
        do:
          InventoryItem
          |> Repo.get_by!(character_id: ctx.character_id, item_id: item_id)
          |> Repo.delete!()

    BezgelorDb.WornCache.invalidate(ctx.character_id)
    :ok = Instance.leave({world, 1}, ctx.guid) |> elem(0)

    :ok =
      Instance.enter(
        {world, 1},
        ctx.entity,
        Map.put(ctx.character, :appearance, nil),
        own_client(self())
      )

    bare = own_properties(ctx.guid)
    second = told(ctx)

    assert Map.keys(second) == Map.keys(first)
    gone = Map.keys(first) -- Map.keys(bare)
    changed = for id <- gone, first[id] != second[id], do: id
    assert changed != [], "the gear gives nothing a bare player has not"

    for id <- gone do
      default = BezgelorData.Store.unit_property_default(id)
      assert {_, value} = second[id]
      assert_in_delta value, default, 0.0001
    end
  end

  test "a player of the other faction is not shown", ctx do
    state = inspector(ctx.state.session_data.world_id, 166)
    assert {:ok, ^state} = InspectHandler.handle(request(ctx.guid), state)
  end

  defp told(ctx) do
    assert {:reply_multi_world_encrypted,
            [{:server_entity_properties_update, told}, {:server_inspect_player_response, _}],
            _state} = InspectHandler.handle(request(ctx.guid), ctx.state)

    told |> properties() |> elem(1)
  end

  # The last ones the player's own client was told
  defp own_properties(guid, last \\ nil) do
    receive do
      {:own, data} ->
        case properties(data) do
          {^guid, values} -> own_properties(guid, values)
          _ -> own_properties(guid, last)
        end
    after
      1_000 -> last
    end
  end

  # The same record as in the bags of its owner (`NetworkItem.from_db/1`), read from the reply's bits.
  test "crafted gear is sent with the stats its maker chose", ctx do
    circuit = %{
      "props" => [34, 32, 0, 0, 0],
      "mults" => [1.0, 1.0],
      "apsp" => 0,
      "apsp_max" => 1,
      "core" => 13_940
    }

    InventoryItem
    |> Repo.get_by!(character_id: ctx.character_id, item_id: @chest)
    |> InventoryItem.changeset(%{circuit: circuit})
    |> Repo.update!()

    assert {:reply_multi_world_encrypted,
            [{:server_entity_properties_update, _}, {:server_inspect_player_response, payload}],
            _state} =
             InspectHandler.handle(request(ctx.guid), ctx.state)

    # UnitId, count; Guid, Unknown0, ItemId, location, slot, StackCount, Charges.
    before = Enum.sum([32, 5, 64, 64, 18, 9, 32, 32, 32])
    {:ok, _, reader} = PacketReader.read_bits(PacketReader.new(payload), before)

    # Each property plus one, and the marker in the top byte.
    assert {:ok, 0x0100_0000_0000_2123, _reader} = PacketReader.read_bits(reader, 64)
  end

  # What its owner's tooltip shows.
  test "gear with random stats is sent with the ones its owner sees", ctx do
    BezgelorWorld.RandomStatTable.put()

    # a level 5 weapon with a random slot: one with a number of its own, and one of its row's
    for number <- [5, nil] do
      row =
        InventoryItem
        |> Repo.get_by!(character_id: ctx.character_id, slot: 16)
        |> InventoryItem.changeset(%{item_id: 50_873, random_seed: number})
        |> Repo.update!()

      assert [{0, place, _stat}] =
               BezgelorData.RandomStats.roll(50_873, BezgelorDb.ItemNumber.of(row))

      item =
        ctx.guid
        |> InspectHandler.response(ctx.character_id)
        |> Map.fetch!(:items)
        |> Enum.find(&(&1.item_id == 50_873))

      assert item == BezgelorProtocol.Packets.World.NetworkItem.from_db(row)
      assert Bitwise.band(item.random_circuit_data, 0x00FF_FFFF_FFFF_FFFF) == place
    end
  end

  # The client averages EffectiveItemLevel over these items for Unit:GetEffectiveItemLevel; with 0
  # on every item each inspected player read item level 0.
  test "each inspected item carries its item level (Item2 PowerLevel)", %{guid: guid, character_id: id} do
    levels =
      for item <- InspectHandler.response(guid, id).items,
          into: %{},
          do: {item.item_id, item.effective_item_level}

    {:ok, %{power_level: chest}} = BezgelorData.Store.get(:items, @chest)
    {:ok, %{power_level: weapon}} = BezgelorData.Store.get(:items, @weapon)
    assert chest > 0 and weapon > 0
    assert levels == %{@chest => chest, @weapon => weapon}
  end

  test "an inspected crafted item carries its power core's level, the others their own", ctx do
    circuit = %{
      "props" => [34, 32, 0, 0, 0],
      "mults" => [1.0, 1.0],
      "apsp" => 0,
      "apsp_max" => 1,
      "core" => 13_940
    }

    InventoryItem
    |> Repo.get_by!(character_id: ctx.character_id, item_id: @chest)
    |> InventoryItem.changeset(%{circuit: circuit})
    |> Repo.update!()

    levels =
      for item <- InspectHandler.response(ctx.guid, ctx.character_id).items,
          into: %{},
          do: {item.item_id, item.effective_item_level}

    {:ok, %{power_level: core}} = BezgelorData.Store.get(:items, 13_940)
    {:ok, %{power_level: chest}} = BezgelorData.Store.get(:items, @chest)
    {:ok, %{power_level: weapon}} = BezgelorData.Store.get(:items, @weapon)
    assert core > 0 and core != chest
    assert levels == %{@chest => core, @weapon => weapon}
  end

  test "a unit that is no player here gets no answer", %{state: state} do
    assert {:ok, ^state} = InspectHandler.handle(request(0x4000_0001), state)
  end
end
