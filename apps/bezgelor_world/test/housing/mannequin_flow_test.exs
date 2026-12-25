defmodule BezgelorWorld.Housing.MannequinFlowTest do
  @moduledoc """
  A mannequin through the costume handler, the residence's zone instance and the database (#153): placed, dressed
  (ClientCostumeSave, type 1), posed, seen by a visitor, kept when the home is loaded again, refused in the crate
  while it wears something. The test process is the owner's connection.
  """
  use BezgelorDb.DataCase

  import Bitwise

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Characters, Inventory}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.{Appearance, ClientOracle, Connection, PacketReader, PacketWriter}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}

  alias BezgelorProtocol.Packets.World.{
    ClientHousing,
    ServerEntityCreate,
    ServerEntityVisualUpdate
  }

  alias BezgelorWorld.Account.{Currencies, Unlocks}
  alias BezgelorWorld.Storefront.Mode
  alias BezgelorWorld.Appearance.{CostumeRules, Costumes}
  alias BezgelorWorld.{CreatureViewers, Housing, Instances}
  alias BezgelorWorld.Handler.CostumeHandler
  alias BezgelorWorld.Housing.{Commands, Residence, Rules}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @open 625
  @male 726
  @female 1334
  @chair 48
  # Item2: a chest (display 3954, three dye channels) and legs. GenericUnlockEntry 1 unlocks DyeColorRamp 7 (index 6),
  # entry 3 ramp 45 (index 44).
  @chest 1
  @legs 1128
  @ramp_a 7
  @ramp_b 45
  @create 0
  @change 1
  @delete 2
  # The longest wait for the zone, whose first tick takes seconds on a busy machine.
  @patience 15_000

  setup do
    ensure_realm()
    place = %{level: 14, world_id: @open, location_x: 10.0, location_y: 20.0, location_z: 30.0}
    {account, owner} = account_with_character(place)
    {_other, visitor} = account_with_character(place)

    on_exit(fn ->
      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    connection = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, account: account, owner: owner, visitor: visitor, connection: connection}
  end

  # The owner logs in and goes home: `{state, zone key}`.
  defp at_home(connection, owner) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<owner.id::little-64>>, connection)

    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    {_packets, state} = Commands.run(["home"], state)
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    {state, state.session_data.zone_key}
  end

  defp forwarder(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {tag, opcode, data})
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  # Another player in the home; returns the session a request of theirs comes with.
  defp join({world, instance} = key, character, connection) do
    character = Characters.get_character(character.id)
    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 14,
      position: {1573.0, -707.0, 1322.0},
      rotation: {0.0, 0.0, 0.0}
    }

    :ok = Instance.enter(key, entity, character, connection)

    %{
      session_data: %{
        account_id: character.account_id,
        character_id: character.id,
        character: character,
        in_world: true,
        world_id: world,
        instance_id: instance,
        entity_guid: guid
      }
    }
  end

  defp call({world, instance}, request),
    do: GenServer.call(Instance.via_tuple(world, instance), {:housing, request}, @patience)

  defp summary(key), do: elem(call(key, :summary), 1)

  defp grant(key, rid, info) do
    known = for d <- Db.load(rid).decor, do: d.id
    {:ok, 1} = call(key, {:grant_decor, info, 1})
    [id] = for(d <- Db.load(rid).decor, do: d.id) -- known
    id
  end

  defp decor_update(state, rid, op, id, attrs \\ []) do
    entry =
      Map.merge(
        %{
          residence: {1, rid},
          id: id,
          decor_type: 8,
          mannequin: 0x1_0000,
          flags: 0,
          hook_index: 0,
          plot_index: 0x7FFF_FFFF,
          scale: 0.0,
          position: {5.0, 0.0, 5.0},
          rotation: {0.0, 0.0, 0.0, 1.0},
          decor_info_id: 0,
          active_prop_unit_id: 0,
          parent_id: 0,
          colour_shift: 0
        },
        Map.new(attrs)
      )

    Housing.zone_request(state.session_data, {:decor_update, op, [entry]})
  end

  # ClientCostumeSave through its handler. `parts`: slot => {item, three DyeColorRamp ids}.
  defp save(state, decor_id, index, parts, opts \\ []) do
    writer =
      PacketWriter.new()
      |> PacketWriter.write_bits(index, 32)
      |> PacketWriter.write_bits(1, 2)
      |> PacketWriter.write_bits(decor_id, 64)

    writer =
      Enum.reduce(0..6, writer, fn slot, w ->
        {item, dyes} = Map.get(parts, slot, {0, [0, 0, 0]})

        Enum.reduce(
          dyes,
          PacketWriter.write_bits(w, item, 18),
          &PacketWriter.write_bits(&2, &1, 32)
        )
      end)

    payload =
      writer
      |> PacketWriter.write_bits(Keyword.get(opts, :mask, 0xFFFF_FFFF), 32)
      |> PacketWriter.write_bits(if(opts[:tokens], do: 1, else: 0), 1)
      |> PacketWriter.to_binary()

    CostumeHandler.Save.handle(payload, state)
  end

  defp checked(opcode, data) do
    if ClientOracle.available?(),
      do: assert(:ok = ClientOracle.accepts?(opcode, data), "#{opcode} rejected")

    data
  end

  defp bits(data, sizes) do
    {values, _} =
      Enum.map_reduce(sizes, PacketReader.new(data), fn size, r ->
        {:ok, value, r} = PacketReader.read_bits(r, size)
        {value, r}
      end)

    values
  end

  defp costume(data) do
    [index, mask, type | rest] =
      :server_costume |> checked(data) |> bits([32, 32, 2] ++ List.duplicate(32, 14))

    {items, dyes} = Enum.split(rest, 7)
    %{index: index, mask: mask, type: type, items: items, dyes: dyes}
  end

  # The mannequin fields of a ServerHousingResidenceDecor message, by decor id.
  defp mannequin_fields(data) do
    # The count, then MessagesRemaining.
    {:ok, count, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, _remaining, r} = PacketReader.read_bits(r, 32)

    {entries, _} =
      Enum.map_reduce(1..count, r, fn _, r ->
        {:ok, entry, r} = ClientHousing.decor(r)
        {{entry.id, entry.mannequin}, r}
      end)

    Map.new(entries)
  end

  # The next message of an opcode to the owner (this process) or a forwarder.
  defp owner_gets(opcode) do
    assert_receive {:"$gen_cast", {:send_packet, ^opcode, data}}, @patience
    data
  end

  defp gets(tag, opcode) do
    assert_receive {^tag, ^opcode, data}, @patience
    data
  end

  defp save_result(data), do: Enum.at(bits(data, [32, 2, 4]), 2)

  # Forget what was sent so far; the zone answers a call once it has done what it was asked before.
  defp flush(key) do
    summary(key)
    drop_messages()
  end

  defp drop_messages do
    receive do
      {:"$gen_cast", {:send_packet, _, _}} -> drop_messages()
      {_tag, opcode, _} when is_atom(opcode) -> drop_messages()
    after
      100 -> :ok
    end
  end

  defp unlock(ctx_account, character, items, entries \\ []) do
    ctx = %{account_id: ctx_account, character_id: character.id, character: character}
    for item <- items, do: Costumes.unlock_item_id(ctx, item, free: true)
    for entry <- entries, do: Unlocks.unlock(ctx_account, entry)
  end

  # A home with a placed mannequin, everything sent so far forgotten.
  defp with_mannequin(ctx, info \\ @male) do
    {state, key} = at_home(ctx.connection, ctx.owner)
    rid = Housing.residence_of(ctx.owner.id).id
    id = grant(key, rid, info)
    flush(key)
    decor_update(state, rid, @change, id)
    %{state: state, key: key, rid: rid, id: id}
  end

  defp stored(rid, id), do: Residence.from_db(Db.load(rid)).decor[id]
  defp unit(key, id), do: elem(call(key, :props), 1)[id]

  # Where a unit stands in the zone.
  defp place({world, instance}, guid),
    do:
      :sys.get_state(Instance.via_tuple(world, instance)).zone_creatures.creatures[guid].entity.position

  test "placed, dressed and posed: everyone in the home sees it, and it is there when the home is loaded again",
       ctx do
    unlock(ctx.account.id, ctx.owner, [@chest, @legs])
    %{state: state, key: key, rid: rid, id: id} = with_mannequin(ctx)

    # The client's costume of that index is emptied before the decor names it.
    assert %{index: 0, type: 1, mask: 0xFFFF_FFFF, items: [0, 0, 0, 0, 0, 0, 0]} =
             costume(owner_gets(:server_costume))

    assert mannequin_fields(owner_gets(:server_housing_residence_decor)) == %{id => 0x1_0000}
    unit = unit(key, id)
    assert is_integer(unit)

    visitor = forwarder(:visitor)
    join(key, ctx.visitor, visitor)
    assert %{index: 0, items: [0 | _]} = costume(gets(:visitor, :server_costume))
    CreatureViewers.add(unit, visitor)
    flush(key)

    save(state, id, 0, %{0 => {@chest, [0, 0, 0]}, 1 => {@legs, [0, 0, 0]}}, mask: 0b1111101)

    assert %{index: 0, type: 1, mask: 0b1111101, items: [@chest, @legs, 0, 0, 0, 0, 0]} =
             costume(owner_gets(:server_costume))

    assert bits(owner_gets(:server_costume_save_result), [32, 2, 4]) == [0, 1, 0]
    assert %{items: [@chest, @legs | _]} = costume(gets(:visitor, :server_costume))
    refute_receive {:visitor, :server_costume_save_result, _}, 50

    # Shown on the unit that stands there: its window is open on it. The hidden legs are not.
    {:ok, look, _} =
      ServerEntityVisualUpdate.read(
        PacketReader.new(
          checked(:server_entity_visual_update, gets(:visitor, :server_entity_visual_update))
        )
      )

    assert %{
             unit_id: ^unit,
             race: 1,
             sex: 0,
             creature_id: 47_305,
             item_visuals: [{1, 3954, 0, 0}]
           } = look

    assert unit(key, id) == unit

    # Posed: the decor names the pose, and its unit is named again after it.
    flush(key)
    decor_update(state, rid, @change, id, mannequin: 0x3_0000)
    assert mannequin_fields(gets(:visitor, :server_housing_residence_decor)) == %{id => 0x3_0000}
    assert gets(:visitor, :server_housing_attach_unit_to_decor_item)
    assert unit(key, id) == unit

    # The home closes and is loaded again.
    {world, instance} = key
    Instances.force_reset(key)
    InstanceSupervisor.stop_instance(world, instance)

    assert %{
             mannequin: %{
               index: 0,
               pose: 3,
               visibility_mask: 0b1111101,
               items: %{0 => %{item2_id: @chest}}
             }
           } = stored(rid, id)

    drop_messages()
    {_state, _key} = at_home(ctx.connection, ctx.owner)
    assert %{index: 0, type: 1, items: [@chest, @legs | _]} = costume(owner_gets(:server_costume))
  end

  test "it can't be put away while it wears something, and the player is told why", ctx do
    unlock(ctx.account.id, ctx.owner, [@chest])
    %{state: state, key: key, rid: rid, id: id} = with_mannequin(ctx, @female)
    chair = grant(key, rid, @chair)
    decor_update(state, rid, @change, chair, decor_type: 4, mannequin: 0, scale: 1.0)
    save(state, id, 0, %{0 => {@chest, [0, 0, 0]}})
    assert save_result(owner_gets(:server_costume_save_result)) == 0

    told = fn code ->
      # ServerHousingResult: the residence (14 + 64 bits), the player's name, the result (7 bits).
      {:ok, _, r} =
        PacketReader.read_bits(PacketReader.new(owner_gets(:server_housing_result)), 14 + 64)

      {:ok, _name, r} = PacketReader.read_wide_string(r)
      assert {:ok, ^code, _} = PacketReader.read_bits(r, 7)
      assert [477_001] = bits(owner_gets(:server_story_panel_custom_show), [32])
    end

    flush(key)
    # Decor_CannotModifyDecor; the client has moved it already and is told where it is.
    decor_update(state, rid, @change, id, decor_type: 0)
    told.(29)
    assert mannequin_fields(owner_gets(:server_housing_residence_decor)) == %{id => 0x1_0000}

    flush(key)
    decor_update(state, rid, @delete, id)
    # Decor_CannotDeleteDecor.
    told.(30)

    # Everything else goes to the crate.
    flush(key)
    Housing.zone_request(state.session_data, {:crate_all, {1, rid}})
    told.(29)
    assert %{placed: 1, crated: 1} = summary(key)
    assert %{decor_type: 8, mannequin: %{items: %{0 => %{item2_id: @chest}}}} = stored(rid, id)

    # Undressed, it goes.
    save(state, id, 0, %{})
    decor_update(state, rid, @change, id, decor_type: 0)
    assert %{placed: 0, crated: 2} = summary(key)
    decor_update(state, rid, @delete, id)
    assert %{placed: 0, crated: 1} = summary(key)
    assert stored(rid, id) == nil
  end

  test "inside a house it stands in that house, and moves with the inside when the house is replaced",
       ctx do
    %{state: state, key: key, rid: rid, id: id} = with_mannequin(ctx)
    decor_update(state, rid, @change, id, plot_index: 0, position: {2.0, -180.0, 1.0})

    at = fn house ->
      axes = Rules.decor_axes(%{property_info_id: 35, plots: %{0 => %{plug_item_id: house}}}, 0)
      elem(Rules.world_place({2.0, -180.0, 1.0}, {0.0, 0.0, 0.0, 1.0}, axes), 0)
    end

    for house <- [291, 292] do
      {_, _} = Commands.run(["plug", "0", "#{house}"], state)
      _ = summary(key)
      assert place(key, unit(key, id)) == at.(house), "house #{house}"
    end

    refute at.(291) == at.(292)
  end

  test "its unit is sent with the plot of the home, by which the client lets the owner use it",
       ctx do
    %{key: {world, instance} = key, id: id} = with_mannequin(ctx)
    guid = unit(key, id)
    creature = :sys.get_state(Instance.via_tuple(world, instance)).zone_creatures.creatures[guid]

    # The first plot's WorldSocket (HousingPlotInfo) of the property the home stands on.
    assert %{active_prop_id: 0, socket_id: 1159} = ServerEntityCreate.from_creature(creature)
  end

  test "its dyes are paid for, those of an empty slot are left out", ctx do
    unlock(ctx.account.id, ctx.owner, [@chest], [1])
    %{state: state, rid: rid, id: id} = with_mannequin(ctx)
    price = CostumeRules.channel_cost(14, 1, 0, 0.35)
    assert price > 0
    dyed = %{0 => {@chest, [@ramp_a, 0, 0]}, 3 => {0, [@ramp_b, @ramp_a, 0]}}

    # InsufficientFunds: nothing is stored.
    save(state, id, 0, dyed)
    assert save_result(owner_gets(:server_costume_save_result)) == 11
    assert stored(rid, id).mannequin.items[0].item2_id == 0

    {:ok, _} = Inventory.modify_currency(ctx.owner.id, :gold, price + 10)
    save(state, id, 0, dyed)
    assert save_result(owner_gets(:server_costume_save_result)) == 0
    assert Inventory.get_currency(ctx.owner.id, :gold) == 10

    assert %{0 => %{item2_id: @chest, dye_data: dyes}, 3 => %{item2_id: 0, dye_data: 0}} =
             stored(rid, id).mannequin.items

    assert Appearance.unpack_dye_data(dyes) == [6, 0, 0]

    # The same again costs nothing.
    save(state, id, 0, dyed)
    assert save_result(owner_gets(:server_costume_save_result)) == 0
    assert Inventory.get_currency(ctx.owner.id, :gold) == 10
  end

  test "a stale mannequin save cannot spend or announce credits", ctx do
    unlock(ctx.account.id, ctx.owner, [@chest], [1])
    %{state: state, key: key, rid: rid, id: id} = with_mannequin(ctx)
    price = CostumeRules.channel_cost(14, 1, 0, 0.35)
    assert price > 0
    {:ok, _} = Inventory.modify_currency(ctx.owner.id, :gold, price + 10)
    before = Inventory.get_currency(ctx.owner.id, :gold)
    :ok = Db.update_decor(rid, [{id, %{decor_type: 0}}])
    crated = stored(rid, id)
    flush(key)

    save(state, id, 0, %{0 => {@chest, [@ramp_a, 0, 0]}})
    assert save_result(owner_gets(:server_costume_save_result)) == 12
    assert Inventory.get_currency(ctx.owner.id, :gold) == before
    assert stored(rid, id) == crated
    refute_received {:"$gen_cast", {:send_packet, :server_combat_reward, _}}
    refute_received {:"$gen_cast", {:send_packet, :server_costume, _}}
  end

  describe "service tokens for mannequin dyes" do
    setup ctx do
      previous = Application.fetch_env(:bezgelor_world, :storefront_mode)

      on_exit(fn ->
        case previous do
          {:ok, mode} -> Application.put_env(:bezgelor_world, :storefront_mode, mode)
          :error -> Application.delete_env(:bezgelor_world, :storefront_mode)
        end
      end)

      Mode.put(:paid)
      unlock(ctx.account.id, ctx.owner, [@chest], [1])
      home = with_mannequin(ctx)
      flush(home.key)
      {:ok, Map.put(home, :dyed, %{0 => {@chest, [@ramp_a, 0, 0]}})}
    end

    test "a missing or crated row refuses the save without spending or announcing it", ctx do
      account = ctx.account.id
      token = Currencies.service_token()
      {:ok, 25, _} = Currencies.grant(account, token, 25, "test")
      history = BezgelorDb.AccountCurrencies.transactions(account)

      # The zone still has the placed mannequin. Its stored row has changed under it.
      :ok = Db.update_decor(ctx.rid, [{ctx.id, %{decor_type: 0}}])
      crated = stored(ctx.rid, ctx.id)

      for expected <- [crated, nil] do
        if is_nil(expected), do: Db.delete_decor(ctx.rid, [ctx.id])
        save(ctx.state, ctx.id, 0, ctx.dyed, tokens: true)
        assert save_result(owner_gets(:server_costume_save_result)) == 12
        assert stored(ctx.rid, ctx.id) == expected
        assert Currencies.balances(account)[token] == 25
        assert BezgelorDb.AccountCurrencies.transactions(account) == history
        refute_received {:"$gen_cast", {:send_packet, :server_account_currency_grant, _}}
        refute_received {:"$gen_cast", {:send_packet, :server_costume, _}}
      end
    end

    test "only a successful change costs tokens, once", ctx do
      account = ctx.account.id
      token = Currencies.service_token()
      before = stored(ctx.rid, ctx.id)
      save(ctx.state, ctx.id, 0, ctx.dyed, tokens: true)
      assert save_result(owner_gets(:server_costume_save_result)) == 10
      assert stored(ctx.rid, ctx.id) == before
      refute_received {:"$gen_cast", {:send_packet, :server_account_currency_grant, _}}

      {:ok, 25, _} = Currencies.grant(account, token, 25, "test")
      save(ctx.state, ctx.id, 0, ctx.dyed, tokens: true)
      assert save_result(owner_gets(:server_costume_save_result)) == 0
      assert bits(owner_gets(:server_account_currency_grant), [5, 64]) == [token, 15]
      assert Appearance.unpack_dye_data(stored(ctx.rid, ctx.id).mannequin.items[0].dye_data) == [6, 0, 0]

      save(ctx.state, ctx.id, 0, ctx.dyed, tokens: true)
      assert save_result(owner_gets(:server_costume_save_result)) == 0
      assert Currencies.balances(account)[token] == 15
      refute_received {:"$gen_cast", {:send_packet, :server_account_currency_grant, _}}
    end

    test "a free storefront saves the dyes without a debit", ctx do
      Mode.put(:free)
      save(ctx.state, ctx.id, 0, ctx.dyed, tokens: true)
      assert save_result(owner_gets(:server_costume_save_result)) == 0
      assert Appearance.unpack_dye_data(stored(ctx.rid, ctx.id).mannequin.items[0].dye_data) == [6, 0, 0]
      refute_received {:"$gen_cast", {:send_packet, :server_account_currency_grant, _}}
    end
  end

  test "refused: a visitor, another index, an item that isn't unlocked, decor that isn't a placed mannequin",
       ctx do
    %{state: state, key: key, rid: rid, id: id} = with_mannequin(ctx)
    crated = grant(key, rid, @female)
    chair = grant(key, rid, @chair)
    decor_update(state, rid, @change, chair, decor_type: 4, mannequin: 0, scale: 1.0)
    unlock(ctx.visitor.account_id, ctx.visitor, [@chest])
    parts = %{0 => {@chest, [0, 0, 0]}}
    visiting = join(key, ctx.visitor, forwarder(:visitor))
    flush(key)

    # UnknownMannequinError, InvalidMannequinIndex, ItemNotUnlocked.
    save(visiting, id, 0, parts)
    assert save_result(gets(:visitor, :server_costume_save_result)) == 4

    for {decor, index, result} <- [
          {id, 1, 3},
          {id, 0, 5},
          {crated, 0, 4},
          {chair, 0, 4},
          {999_999_999, 0, 4}
        ] do
      save(state, decor, index, parts)

      assert save_result(owner_gets(:server_costume_save_result)) == result,
             "decor #{decor}, index #{index}"
    end

    assert stored(rid, id).mannequin.items[0].item2_id == 0
  end

  test "a roommate dresses it further without owning what the owner put on it", ctx do
    unlock(ctx.account.id, ctx.owner, [@chest], [1])
    {:ok, _} = Inventory.modify_currency(ctx.owner.id, :gold, 100_000)
    %{state: state, key: key, rid: rid, id: id} = with_mannequin(ctx)
    save(state, id, 0, %{0 => {@chest, [@ramp_a, 0, 0]}})
    assert save_result(owner_gets(:server_costume_save_result)) == 0

    # Roommate (permission 1), with legs of their own.
    :ok =
      Db.put_neighbour(rid, ctx.visitor.id, BezgelorWorld.Housing.Rules.roommate())
      |> then(fn _ -> :ok end)

    call(key, :neighbours_changed)
    unlock(ctx.visitor.account_id, ctx.visitor, [@legs])
    roommate = join(key, ctx.visitor, forwarder(:roommate))

    save(roommate, id, 0, %{0 => {@chest, [@ramp_a, 0, 0]}, 1 => {@legs, [0, 0, 0]}})
    assert save_result(gets(:roommate, :server_costume_save_result)) == 0

    assert %{0 => %{item2_id: @chest, dye_data: dyes}, 1 => %{item2_id: @legs}} =
             stored(rid, id).mannequin.items

    assert Appearance.unpack_dye_data(dyes) == [6, 0, 0]

    # A dye of the owner's on another channel is not theirs to use.
    save(roommate, id, 0, %{0 => {@chest, [@ramp_a, @ramp_a, 0]}, 1 => {@legs, [0, 0, 0]}})
    assert save_result(gets(:roommate, :server_costume_save_result)) == 9
  end

  test "bought straight into the world it has its own costume", ctx do
    %{state: state, key: key, rid: rid, id: first} = with_mannequin(ctx)
    {:ok, _} = Inventory.modify_currency(ctx.owner.id, :renown, 2000)
    # The client chose the index of the first: it is told the right one.
    decor_update(state, rid, @create, 0, decor_info_id: @female, position: {9.0, 0.0, 9.0})
    assert %{placed: 2} = summary(key)
    [second] = for(d <- Db.load(rid).decor, do: d.id) -- [first]
    assert (stored(rid, second).mannequin.index &&& 0xFFFF) == 1
  end
end
