defmodule BezgelorWorld.Housing.WarplotTokensTest do
  @moduledoc """
  Boss tokens: the Warplot Vendor sells them for the warparty's War Coins, straight into its bank; the bosses drop
  others, which a member puts there; the client is told what the bank has; and nothing comes out of it but what the
  warplot uses.
  """
  use BezgelorWorld.Test.WarplotHome

  alias BezgelorCore.Realm
  alias BezgelorData.Warplots, as: Data
  alias BezgelorDb.{Guilds, Inventory}
  alias BezgelorDb.Warplots, as: Db
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: G
  alias BezgelorWorld.Guild.{Bank, Permissions, Result}
  alias BezgelorWorld.Guild.Manager
  alias BezgelorWorld.Handler.{GuildHandler, NpcHandler, VendorPurchaseHandler}
  alias BezgelorWorld.Loot.{Profile, Roller}
  alias BezgelorWorld.{Housing, Vendor, Warplots}
  alias BezgelorWorld.Zone.Instance

  # Murderbot and Metal Maw are sold (20 and 15 War Coins), Selene's is dropped.
  @murderbot 31_479
  @selene 36_413
  @vendor 56_121
  @bank 45_400
  @refinery 410
  @refinery_kit 40_853

  setup %{leader: leader, state: state} do
    {:ok,
     home: at_warplot(state, warparty(leader)),
     ctx: %{character_id: leader.id, character_name: leader.name}}
  end

  defp unit(home, creature_id) do
    home.key
    |> Instance.creatures_in_range({250.9, -910.3, 335.3}, 30.0)
    |> Enum.find(&(&1.entity.creature_id == creature_id))
    |> Map.fetch!(:entity)
  end

  # The vendor's window is open, and its item `item_id` is bought.
  defp buy(home, state, item_id, count) do
    {:ok, shop} = Vendor.open(@vendor, unit(home, @vendor).guid)
    %{index: index} = Enum.find(shop.items, &(&1.item_id == item_id))

    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(index, 32)
      |> PacketWriter.write_bits(count, 32)

    assert {:ok, state} =
             VendorPurchaseHandler.handle(
               PacketWriter.to_binary(PacketWriter.flush_bits(payload)),
               state
             )

    Manager.sync()
    state
  end

  defp tokens(home, character_id) do
    guild =
      PacketWriter.new()
      |> PacketWriter.write_bits(Realm.id(), 14)
      |> PacketWriter.write_bits(home.guild.id, 64)

    state = %{
      home.state
      | session_data: Map.update!(home.state.session_data, :character, &%{&1 | id: character_id})
    }

    {_, [{:server_war_party_boss_tokens, payload}], _} =
      GuildHandler.BossTokens.handle(
        PacketWriter.to_binary(PacketWriter.flush_bits(guild)),
        state
      )

    payload
  end

  defp listed(home, tokens),
    do: elem(Housing.encode(%G.WarPartyBossTokens{id: home.guild.id, tokens: tokens}), 1)

  test "a new warparty has 500 War Coins, a guild none", %{home: home} do
    assert Db.war_coins(home.guild.id) == 500
    assert Warplots.Rules.founding(1) == %{}
  end

  test "the vendor's tokens cost the warparty War Coins and go to its bank, which the client is told of",
       ctx do
    %{home: home, leader: leader} = ctx
    assert tokens(home, leader.id) == listed(home, [])

    state = buy(home, home.state, @murderbot, 2)
    assert Db.war_coins(home.guild.id) == 460

    assert [%{tab: 0, item_id: @murderbot, quantity: 2, max_stack: 100}] =
             Guilds.bank_items(home.guild.id, 0)

    assert Inventory.count_item(leader.id, @murderbot) == 0

    # Another goes on the same stack.
    buy(home, state, @murderbot, 1)
    assert [%{quantity: 3}] = Guilds.bank_items(home.guild.id, 0)
    assert tokens(home, leader.id) == listed(home, [{@murderbot, 3}])

    # Someone who is not in the warparty is told of none.
    {_, stranger} = account_with_character(%{level: 50})
    assert tokens(home, stranger.id) == listed(home, [])
  end

  test "without the coins, or without the rank for it, nothing is bought", %{
    home: home,
    leader: leader
  } do
    {:ok, 19} = Warplots.add_war_coins(home.guild.id, 19 - 500)
    buy(home, home.state, @murderbot, 1)
    assert Db.war_coins(home.guild.id) == 19

    {:ok, 100} = Warplots.add_war_coins(home.guild.id, 81)
    {_, member} = account_with_character(%{level: 50})
    add_member(home.guild, member)
    assert {:error, :no_permission} = Warplots.Tokens.buy(member, @murderbot, 1)
    assert Guilds.bank_items(home.guild.id, 0) == []
    assert Db.war_coins(home.guild.id) == 100

    # What is not priced in War Coins is not paid with them.
    assert {:error, :not_for_war_coins} = Warplots.Tokens.buy(leader, @selene, 1)
  end

  test "the bank takes tokens and warplot kits only, and gives nothing back", %{
    home: home,
    leader: leader,
    ctx: ctx
  } do
    gid = home.guild.id

    put = fn item ->
      {:ok, _} = Inventory.add_item(leader.id, item, 1, %{max_stack: 99})
      %{id: id} = Enum.find(Inventory.get_items(leader.id), &(&1.item_id == item))
      Bank.deposit(ctx, gid, %{tab: 0, slot: nil, inventory_guid: id, count: 0})
    end

    put.(@selene)
    put.(@refinery_kit)
    assert [@selene, @refinery_kit] = Guilds.bank_items(gid, 0) |> Enum.map(& &1.item_id)

    # An item with no use there would be lost.
    assert [%G.Result{result: code}] = put.(6_066)
    assert Result.atom(code) == :cannot_deposit_bank_item

    assert [%G.Result{result: code}] = Bank.withdraw(ctx, gid, %{tab: 0, slot: 0, count: 0})
    assert Result.atom(code) == :bank_tab_cannot_withdraw
    assert [%G.Result{result: code}] = Bank.money(ctx, gid, -100)
    assert Result.atom(code) == :no_bank
    assert [@selene, @refinery_kit] = Guilds.bank_items(gid, 0) |> Enum.map(& &1.item_id)

    # A plug takes its kit from there, before the member's own.
    {:ok, _} = Inventory.add_item(leader.id, @refinery_kit, 1, %{max_stack: 99})

    %{plot_info_id: plot} =
      Enum.find(BezgelorDb.Housing.load(home.residence_id).plots, &(&1.index == 3))

    Housing.zone_request(
      home.state.session_data,
      {:plug,
       %{
         residence: {Realm.id(), home.residence_id},
         plot_info_id: plot,
         plug_item_id: @refinery,
         plug_facing: 3,
         operation: 1,
         contributions: nil
       }}
    )

    :sys.get_state(home.pid)
    assert Db.war_coins(gid) == 478
    assert [@selene] = Guilds.bank_items(gid, 0) |> Enum.map(& &1.item_id)
    assert Inventory.count_item(leader.id, @refinery_kit) == 1
  end

  test "the bank's window opens at the warparty bank, once the warparty has ten members", %{
    home: home
  } do
    guid = unit(home, @bank).guid
    Instance.player_moved(home.key, home.player, unit(home, @bank).position, nil)

    interact =
      PacketWriter.new() |> PacketWriter.write_bits(guid, 32) |> PacketWriter.write_bits(0x49, 7)

    {:ok, state} =
      NpcHandler.handle(PacketWriter.to_binary(PacketWriter.flush_bits(interact)), home.state)

    assert state.session_data.guild_bank_unit == guid

    open = fn ->
      tab =
        PacketWriter.new()
        |> PacketWriter.write_bits(Realm.id(), 14)
        |> PacketWriter.write_bits(home.guild.id, 64)
        |> PacketWriter.write_bits(100, 9)

      {_, [reply], _} =
        GuildHandler.BankTabOpen.handle(
          PacketWriter.to_binary(PacketWriter.flush_bits(tab)),
          state
        )

      reply
    end

    refused =
      Housing.encode(%G.Result{id: home.guild.id, result: Result.code(:insufficent_members)})

    assert open.() == refused

    old = Application.get_env(:bezgelor_world, :warparty_bank_members)
    Application.put_env(:bezgelor_world, :warparty_bank_members, 1)

    on_exit(fn ->
      if old,
        do: Application.put_env(:bezgelor_world, :warparty_bank_members, old),
        else: Application.delete_env(:bezgelor_world, :warparty_bank_members)
    end)

    assert open.() == Housing.encode(%G.BankTabInventory{id: home.guild.id, tab: 100, items: []})
  end

  test "a warparty with tokens in its bank can be disbanded, and its leader has that permission",
       %{home: home, leader: leader} do
    buy(home, home.state, @murderbot, 1)

    Manager.operation(leader.id, %{
      operation: :disband,
      guild: {1, home.guild.id},
      name: "",
      data: 0,
      rank: 0
    })

    Manager.sync()
    assert Warplots.warparty(leader.id) == nil
    assert Permissions.leader_mask(3) > 0
  end

  test "a dungeon or raid boss drops its token at its rate, for the kill" do
    for {boss, item, chance} <- [
          {28_736, @selene, 0.002},
          {49_395, 42_994, 0.0153},
          {33_406, 20_857, 0.002}
        ] do
      profile = Profile.for_creature(boss, 50)

      tokens = fn roll ->
        for %{source: :boss_token, item_id: id, count: 1} <-
              Roller.roll(profile, rand: fn -> roll end),
            do: id
      end

      assert tokens.(chance - 0.0001) == [item]
      assert tokens.(chance + 0.0001) == []
      assert %{plug_item_id: _} = Data.token_of_item(item)
    end

    # The normal dungeon's Selene has none.
    assert Data.token_drops(28_735) == []
  end
end
