defmodule BezgelorWorld.ResourceConversionTest do
  @moduledoc """
  A creature's Convert window (#1072; reports 1682, 1792 and 3103 at the Town Mineralogist of Tremor Ridge):
  the interaction and the ClientConvertResource message as the client writes them, through the handlers the
  server registers for them, on the client's own ResourceConversion rows.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorDb.{AccountCurrencies, Inventory, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.{ClientMessages, ClientOracle, PacketReader, PacketRegistry}
  alias BezgelorWorld.{CreatureManager, Progress, ResourceConversion}
  alias BezgelorWorld.Progress.{MemoryStore, Reputation}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @position {4125.596, -686.9635, -5246.481}

  # Town Mineralogist (Tremor Ridge): Pure Loftite Fragment 6998 x1 for 20 Algoroc Accord (260).
  @mineralogist 13_546
  @loftite 6998
  @algoroc 260
  @loftite_row 18
  # Far-Trader Kigo (Thayd): Partial Primal Pattern 42569 x30 for a Vessel of Various Valuables 50719.
  @far_trader 69_026
  @pattern 42_569
  @vessel 50_719
  @pattern_row 44
  # The Algoroc envoy: a Protostar Promissory Note (account currency 14) for 50 Algoroc Accord.
  @envoy 75_299
  @note 14
  @note_row 70
  # Progenitor Data Cache: Progenitor Access Particle 81325 x1 for -1 of itself.
  @data_cache 71_753
  @particle 81_325
  @particle_row 60

  @convert_item 0x28
  @convert_reputation 0x29
  @closed 0x65

  # GenericError: "Invalid Parameters", "You are too far away", "Not enough to fill quantity", "Your
  # inventory is full", "You have already maxed out this reputation"
  @invalid 0x01
  @too_far 0x11
  @not_enough 0x13
  @bags_full 0x1B
  @at_max 0x79

  setup do
    {account, character} = account_with_character()
    world_id = 940_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    MemoryStore.reset(character.id)

    on_exit(fn ->
      Progress.stop(character.id)
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(character.id)
    end)

    connection = fake_connection()

    player = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: 6,
      position: @position,
      health: 600,
      max_health: 600
    }

    zone = {world_id, 1}
    :ok = Instance.enter(zone, player, Map.put(character, :appearance, nil), connection)
    {:ok, _} = Progress.start_tracker(connection, character)
    Progress.attach_zone(character.id, zone, player.guid)

    state = %{
      session_data: %{
        account_id: account.id,
        character_id: character.id,
        character_name: character.name,
        character: character,
        world_id: world_id,
        instance_id: 1,
        entity_guid: player.guid,
        entity: player
      }
    }

    {:ok, state: state, character: character, account: account, world_id: world_id}
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp converter(world_id, creature_id, position \\ @position) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        %{c | entity: %{c.entity | creature_id: creature_id}}
      end)

    guid
  end

  defp put_item(character, item_id, slot, quantity, max_stack) do
    %InventoryItem{}
    |> InventoryItem.changeset(%{
      character_id: character.id,
      item_id: item_id,
      container_type: :bag,
      bag_index: 0,
      slot: slot,
      quantity: quantity,
      max_stack: max_stack
    })
    |> Repo.insert!()
  end

  # The message through the handler the server registers for it.
  defp send_message(state, opcode, payload) do
    handler = PacketRegistry.lookup(opcode)
    assert handler, "no handler for #{opcode}"

    case handler.handle(payload, state) do
      {:ok, state} -> {[], state}
      {:reply_multi_world_encrypted, packets, state} -> {check(packets), state}
    end
  end

  defp check(packets) do
    if ClientOracle.available?() do
      for {opcode, data} <- packets, do: assert(:ok = ClientOracle.accepts?(opcode, data))
    end

    packets
  end

  defp interact(state, unit, type) do
    {_, state} = send_message(state, :client_entity_interact, ClientMessages.interact(unit, type))
    state
  end

  defp convert(state, conversion, amount) do
    {packets, _state} =
      send_message(
        state,
        :client_convert_resource,
        ClientMessages.convert_resource(conversion, amount)
      )

    packets
  end

  defp refused(packets, code), do: assert([{:server_generic_error, <<^code>>}] = packets)

  defp has(character, item_id), do: Inventory.count_item(character.id, item_id)

  # The tracker answers after the gains published before.
  defp reputation(character, faction) do
    {:ok, progress} = Progress.state(character.id)
    Map.get(progress.reputation, faction, 0.0)
  end

  defp reputation_update do
    assert_receive {:sent, :server_reputation_update, data}, 1_000
    {:ok, faction, r} = PacketReader.read_bits(PacketReader.new(data), 14)
    {:ok, bits, _} = PacketReader.read_bits(r, 32)
    <<value::float-32>> = <<bits::32>>
    {faction, value}
  end

  describe "an item for reputation (the Town Mineralogist)" do
    setup ctx do
      put_item(ctx.character, @loftite, 0, 5, 100)
      unit = converter(ctx.world_id, @mineralogist)
      {:ok, open: interact(ctx.state, unit, @convert_reputation)}
    end

    test "three of five fragments give 60 with the Algoroc Accord", ctx do
      assert [{:server_item_stack_count_update, _}] = convert(ctx.open, @loftite_row, 3)
      assert has(ctx.character, @loftite) == 2
      assert reputation_update() == {@algoroc, 60.0}
      assert reputation(ctx.character, @algoroc) == 60.0
    end

    test "more than the player has takes nothing", ctx do
      ctx.open |> convert(@loftite_row, 6) |> refused(@not_enough)
      assert has(ctx.character, @loftite) == 5
      assert reputation(ctx.character, @algoroc) == 0.0
    end

    test "an amount of none is no conversion", ctx do
      ctx.open |> convert(@loftite_row, 0) |> refused(@invalid)
      assert has(ctx.character, @loftite) == 5
    end

    test "only the conversions that still count are done, and none at the top", ctx do
      {_floor, ceiling} = Reputation.range(10)
      :ok = Progress.command(ctx.character.id, {:set_reputation, @algoroc, ceiling - 50})
      assert reputation_update() == {@algoroc, ceiling - 50}

      # 50 are left: two conversions and part of a third.
      convert(ctx.open, @loftite_row, 5)
      assert has(ctx.character, @loftite) == 2
      assert reputation_update() == {@algoroc, 50.0}
      assert reputation(ctx.character, @algoroc) == ceiling

      ctx.open |> convert(@loftite_row, 2) |> refused(@at_max)
      assert has(ctx.character, @loftite) == 2
    end

    test "another creature's conversion and one no table has are refused", ctx do
      put_item(ctx.character, @pattern, 1, 30, 200)
      ctx.open |> convert(@pattern_row, 30) |> refused(@invalid)
      ctx.open |> convert(9_999, 1) |> refused(@invalid)
      assert has(ctx.character, @pattern) == 30
    end

    test "a closed window converts nothing", ctx do
      closed = interact(ctx.open, 0, @closed)
      closed |> convert(@loftite_row, 1) |> refused(@too_far)
      assert has(ctx.character, @loftite) == 5
    end

    # The connection keeps the vendor it opened last: 24491, at a unit this zone does not have.
    test "a vendor opened before, elsewhere, does not stand in the way", ctx do
      {:ok, _shop} = BezgelorWorld.Vendor.open(24_491, 999_999_999)
      convert(ctx.open, @loftite_row, 3)
      assert has(ctx.character, @loftite) == 2
      assert reputation_update() == {@algoroc, 60.0}
    end

    test "a player who has walked away converts nothing", ctx do
      {x, y, z} = @position
      %{open: walked} = put_in(ctx.open.session_data.entity.position, {x + 60.0, y, z})
      walked |> convert(@loftite_row, 1) |> refused(@too_far)
      assert has(ctx.character, @loftite) == 5
    end
  end

  test "a converter out of reach does not open", ctx do
    {x, y, z} = @position
    put_item(ctx.character, @loftite, 0, 5, 100)
    unit = converter(ctx.world_id, @mineralogist, {x + 60.0, y, z})
    state = interact(ctx.state, unit, @convert_reputation)
    state |> convert(@loftite_row, 1) |> refused(@too_far)
    assert has(ctx.character, @loftite) == 5
  end

  describe "an item for an item (Far-Trader Kigo)" do
    setup ctx do
      unit = converter(ctx.world_id, @far_trader)
      {:ok, open: interact(ctx.state, unit, @convert_item)}
    end

    test "thirty patterns are one vessel; a part of thirty is not taken", ctx do
      put_item(ctx.character, @pattern, 0, 100, 200)
      convert(ctx.open, @pattern_row, 89)
      assert has(ctx.character, @pattern) == 40
      assert has(ctx.character, @vessel) == 2

      ctx.open |> convert(@pattern_row, 29) |> refused(@invalid)
      assert has(ctx.character, @pattern) == 40
    end

    test "with the bags full nothing is taken, unless the payment frees the slot", ctx do
      for slot <- 1..(Inventory.capacity(ctx.character.id) - 1),
          do: put_item(ctx.character, @particle, slot, 1, 1)

      stack = put_item(ctx.character, @pattern, 0, 31, 200)
      ctx.open |> convert(@pattern_row, 30) |> refused(@bags_full)
      assert has(ctx.character, @pattern) == 31
      assert has(ctx.character, @vessel) == 0

      stack |> InventoryItem.stack_changeset(%{quantity: 30}) |> Repo.update!()
      convert(ctx.open, @pattern_row, 30)
      assert has(ctx.character, @pattern) == 0
      assert %{item_id: @vessel} = Inventory.get_item_at(ctx.character.id, :bag, 0, 0)
    end
  end

  # The client sends the button's message again on every press, and nothing in the second one says it is the
  # same: what it takes is no longer there.
  describe "two quick presses of Convert give and take once" do
    test "an item for an item: the stack of thirty is one vessel", ctx do
      put_item(ctx.character, @pattern, 0, 30, 200)
      open = interact(ctx.state, converter(ctx.world_id, @far_trader), @convert_item)

      refute match?([{:server_generic_error, _}], convert(open, @pattern_row, 30))
      open |> convert(@pattern_row, 30) |> refused(@not_enough)
      assert has(ctx.character, @pattern) == 0
      assert has(ctx.character, @vessel) == 1
    end

    # (Here both go through one database connection, so this checks what the second one finds, not the row lock.)
    test "the second one sent before the first is answered", ctx do
      put_item(ctx.character, @pattern, 0, 45, 200)
      open = interact(ctx.state, converter(ctx.world_id, @far_trader), @convert_item)

      answers =
        for(_ <- 1..2, do: Task.async(fn -> convert(open, @pattern_row, 30) end))
        |> Task.await_many(10_000)

      assert Enum.count(answers, &match?([{:server_generic_error, <<@not_enough>>}], &1)) == 1
      assert has(ctx.character, @pattern) == 15
      assert has(ctx.character, @vessel) == 1
    end

    test "an item for reputation", ctx do
      put_item(ctx.character, @loftite, 0, 5, 100)
      open = interact(ctx.state, converter(ctx.world_id, @mineralogist), @convert_reputation)

      refute match?([{:server_generic_error, _}], convert(open, @loftite_row, 5))
      open |> convert(@loftite_row, 5) |> refused(@not_enough)
      assert has(ctx.character, @loftite) == 0
      assert reputation_update() == {@algoroc, 100.0}
      assert reputation(ctx.character, @algoroc) == 100.0
      refute_received {:sent, :server_reputation_update, _}
    end

    test "an account currency for reputation", ctx do
      {:ok, 3} = AccountCurrencies.add(ctx.account.id, @note, 3, "test")
      open = interact(ctx.state, converter(ctx.world_id, @envoy), @convert_reputation)

      assert [{:server_account_currency_grant, _}] = convert(open, @note_row, 2)
      open |> convert(@note_row, 2) |> refused(@not_enough)
      assert AccountCurrencies.balance(ctx.account.id, @note) == 1
      assert reputation_update() == {@algoroc, 100.0}
      assert reputation(ctx.character, @algoroc) == 100.0
    end

    test "with the bags full neither press takes anything", ctx do
      for slot <- 1..(Inventory.capacity(ctx.character.id) - 1),
          do: put_item(ctx.character, @particle, slot, 1, 1)

      put_item(ctx.character, @pattern, 0, 65, 200)
      open = interact(ctx.state, converter(ctx.world_id, @far_trader), @convert_item)

      for _ <- 1..2, do: open |> convert(@pattern_row, 60) |> refused(@bags_full)
      assert has(ctx.character, @pattern) == 65
      assert has(ctx.character, @vessel) == 0
    end
  end

  test "an account currency for reputation (the envoys)", ctx do
    {:ok, 3} = AccountCurrencies.add(ctx.account.id, @note, 3, "test")
    unit = converter(ctx.world_id, @envoy)
    open = interact(ctx.state, unit, @convert_reputation)

    open |> convert(@note_row, 4) |> refused(@not_enough)
    assert AccountCurrencies.balance(ctx.account.id, @note) == 3

    # The client redraws the window on the new balance.
    assert [{:server_account_currency_grant, _}] = convert(open, @note_row, 2)
    assert AccountCurrencies.balance(ctx.account.id, @note) == 1
    assert reputation_update() == {@algoroc, 100.0}
  end

  test "the Progenitor Data Cache keeps its particle: a target count of -1 is no exchange", ctx do
    put_item(ctx.character, @particle, 0, 2, 100)
    unit = converter(ctx.world_id, @data_cache)
    open = interact(ctx.state, unit, @convert_item)

    open |> convert(@particle_row, 1) |> refused(@invalid)
    assert has(ctx.character, @particle) == 2
  end

  test "a surcharge is paid once per conversion, or nothing is converted", ctx do
    # The shape of the primal essence rows (85 to 96), with two currencies the server keeps.
    exchange = %{
      account_id: ctx.account.id,
      count: 3,
      rate: %{id: 85, source: {:currency, 2, 200}, target: {:currency, 5, 10}, surcharge: {9, 5}}
    }

    model = BezgelorWorld.Inventory.load(ctx.character.id)

    assert {:error, %{error: 0x14}} = ResourceConversion.exchange(exchange, model, %{2 => 600})

    {:ok, 15} = AccountCurrencies.add(ctx.account.id, 9, 15, "test")
    account_id = ctx.account.id

    assert {:ok, ^model, [{2, -600}, {:account, ^account_id, 9, -15}, {5, 30}], []} =
             ResourceConversion.exchange(exchange, model, %{2 => 600})

    assert {:error, %{error: @not_enough}} =
             ResourceConversion.exchange(exchange, model, %{2 => 599})
  end

  test "a currency's ceiling is not passed, a reputation's is reached" do
    currency = %{target: {:currency, 9, 30}}
    assert {:ok, 3} = ResourceConversion.within_room(currency, 5, 100)
    assert {:ok, 5} = ResourceConversion.within_room(currency, 5, :infinity)
    assert {:error, _} = ResourceConversion.within_room(currency, 5, 29)

    reputation = %{target: {:reputation, @algoroc, 30}}
    assert {:ok, 4} = ResourceConversion.within_room(reputation, 5, 100.0)
    assert {:error, :reputation_full} = ResourceConversion.within_room(reputation, 5, 0.0)
  end

  # What is left out, and why: 6, 7, 13 to 15 name items Item2 does not have; 27 a prerequisite the client
  # does not have; 60 gives -1; 85 to 96 the primal essences, which the server does not keep.
  test "every other row of the client's table is carried out" do
    refused =
      for row <- Store.list(:resource_conversions),
          ResourceConversion.rate(row) == {:error, :bad_conversion},
          do: row.id

    assert Enum.sort(refused) ==
             [6, 7, 13, 14, 15, 27, 60, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96]
  end
end
