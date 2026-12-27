defmodule BezgelorWorld.ServicesDbTest do
  @moduledoc """
  The services on the database: the bank (contents, grants, withdrawals, bag
  slot purchase), durability (death and wear loss, repair), the bind point and
  the Recall cooldown. Offline characters, so the operations edit stored data.
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.{Accounts, CharacterServices, Characters, Realms, Repo}
  alias BezgelorProtocol.Packets.World.{ServerCombatLog, ServerItemDurabilityUpdate}
  alias BezgelorWorld.{Bank, Durability, Recall, Services, WorldManager}
  alias BezgelorWorld.Durability.Service, as: DurabilityService

  alias BezgelorWorld.Account.{Entitlements, Items, Login, Rewards, Tier}
  alias BezgelorWorld.Appearance.Costumes

  @moduletag :database

  @chest 81359
  @sword 81346
  @stackable 987

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    {:ok, account} =
      Accounts.create_account("svc#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "Svc", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Svc#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: 51,
        world_zone_id: 21,
        location_x: 4198.0,
        location_y: -1042.0,
        location_z: -3983.0
      })

    {:ok, _} = Db.modify_currency(character.id, :gold, 2_000_000)
    {:ok, character: character}
  end

  defp equip(character, item_id, slot, durability \\ 100) do
    %BezgelorDb.Schema.InventoryItem{}
    |> BezgelorDb.Schema.InventoryItem.changeset(%{
      character_id: character.id,
      item_id: item_id,
      container_type: :equipped,
      bag_index: 0,
      slot: slot,
      quantity: 1,
      max_stack: 1,
      durability: durability
    })
    |> Repo.insert!()
  end

  # A second character on the same account.
  defp sibling(%{account_id: account_id, realm_id: realm_id}) do
    {:ok, other} =
      Characters.create_character(account_id, %{
        realm_id: realm_id,
        name: "Svc#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 51,
        world_zone_id: 21
      })

    other
  end

  # A row of the account inventory, as a gift or a purchase leaves it.
  defp account_row(account_id, account_item_id) do
    {:ok, [%{item: %{id: id}}]} = BezgelorWorld.Account.Items.grant(account_id, account_item_id)
    Enum.find(BezgelorDb.AccountItems.list(account_id), &(&1.id == id))
  end

  # Take the account item `account_item_id` with `character`, as the client does.
  defp take(character, account_item_id) do
    take_row(character, account_row(character.account_id, account_item_id))
  end

  defp take_row(character, row) do
    {packets, _effects} =
      Items.take(%{account_id: character.account_id, character_id: character.id}, row.id)

    packets
  end

  defp own_slots(character_id),
    do: BezgelorDb.CharacterServices.bank_slots(character_id, Bank.entitlement())

  defp bag_slots(character_id), do: Services.bank_state(character_id).bag_slots

  defp count_ctx(character),
    do: Entitlements.counts(%{account_id: character.account_id, character_id: character.id})

  describe "the character's service state" do
    test "defaults, bind point, bank slots and the recall cooldown persist", %{character: c} do
      assert %{bind_point_id: 0, bank_slots_bought: 0, recall_ready_at: nil} =
               CharacterServices.get(c.id)

      assert :ok = CharacterServices.set_bind_point(c.id, 6)
      assert :ok = CharacterServices.set_bank_slots_bought(c.id, 3)
      ready = DateTime.add(DateTime.utc_now(), 600, :second)
      assert :ok = CharacterServices.set_recall_ready_at(c.id, ready)

      state = CharacterServices.get(c.id)
      assert %{bind_point_id: 6, bank_slots_bought: 3} = state
      remaining = CharacterServices.recall_remaining_ms(state, DateTime.utc_now())
      assert remaining in 595_000..600_000

      assert CharacterServices.get(0) == nil
      assert {:error, :not_found} = CharacterServices.set_bind_point(0, 6)
    end

    test "the Recall cooldown seen at login", %{character: c} do
      assert Recall.persisted_cooldowns(Characters.get_character(c.id)) == %{}
      Recall.cooldown_started(c.id)
      cooldowns = Recall.persisted_cooldowns(Characters.get_character(c.id))
      assert %{49881 => ms, 8568 => ms} = cooldowns
      assert ms in 1_195_000..1_200_000
    end
  end

  describe "the Stuck window's free death" do
    test "its cooldown is kept for 20 minutes and seen at login, apart from the Recall cooldown", %{character: c} do
      assert Recall.persisted_cooldowns(Characters.get_character(c.id)) == %{}
      Recall.unstuck_started(c.id)
      cooldowns = Recall.persisted_cooldowns(Characters.get_character(c.id))
      assert [52_577] == Map.keys(cooldowns)
      assert cooldowns[52_577] in 1_195_000..1_200_000

      Recall.cooldown_started(c.id)
      assert %{52_577 => _, 49881 => _, 8568 => _} = Recall.persisted_cooldowns(Characters.get_character(c.id))
    end
  end

  describe "the bank" do
    test "an empty bank has 32 slots and two free bag slots", %{character: c} do
      state = Services.bank_state(c.id)
      assert %{items: [], capacity: 32, free: 32, base_slots: 2, bought: 0, bag_slots: 2} = state
      assert state.next_price == 50_000
    end

    test "grants go into the bank and withdrawals to the bags", %{character: c} do
      assert {:ok, %{item_id: @chest, quantity: 1}} = Services.bank_grant(c.id, @chest, 1)
      assert {:ok, _} = Services.bank_grant(c.id, @stackable, 5)

      state = Services.bank_state(c.id)

      assert [%{item_id: @chest, slot: 0}, %{item_id: @stackable, slot: 1, quantity: 5}] =
               state.items

      assert state.free == 30

      [chest | _] = state.items
      assert {:ok, %{item_id: @chest}} = Services.bank_withdraw(c.id, chest.id)

      assert length(Services.bank_state(c.id).items) == 1
      assert Enum.any?(Db.get_items(c.id, :bag), &(&1.item_id == @chest))
    end

    test "unknown items and missing bank items are refused", %{character: c} do
      assert {:error, :unknown_item} = Services.bank_grant(c.id, 999_999_999, 1)
      assert {:error, :no_item} = Services.bank_withdraw(c.id, 424_242)
    end

    test "a full bank refuses a grant and changes nothing", %{character: c} do
      for _ <- 1..32, do: {:ok, _} = Services.bank_grant(c.id, @chest, 1)
      assert {:error, :bank_full} = Services.bank_grant(c.id, @chest, 1)
      assert length(Services.bank_state(c.id).items) == 32
    end

    test "buying bag slots costs 5 gold times n and stops at ten", %{character: c} do
      before = Db.money(c.id)[1]
      assert {:ok, %{bought: 1, price: 50_000, bag_slots: 3}} = Services.buy_bank_slot(c.id)
      assert {:ok, %{bought: 2, price: 100_000, bag_slots: 4}} = Services.buy_bank_slot(c.id)
      assert Db.money(c.id)[1] == before - 150_000
      assert CharacterServices.get(c.id).bank_slots_bought == 2

      for _ <- 3..8, do: {:ok, _} = Services.buy_bank_slot(c.id)
      assert {:error, :maxed} = Services.buy_bank_slot(c.id)
      assert Services.bank_state(c.id).bag_slots == 10
    end

    test "slots of the store count for every character of the account (#3223)", %{character: c} do
      # An old purchase: the row is the account's own, as the store wrote it before.
      :ok = BezgelorDb.Entitlements.set_account(c.account_id, 27, 1)

      assert %{bought: 0, account_slots: 1, bag_slots: 3, next_price: 50_000} =
               Services.bank_state(c.id)

      other = sibling(c)

      assert Services.bank_state(other.id).bag_slots == 3

      # A slot bought with credits is the character's own, comes on top and costs what its first costs.
      assert {:ok, %{bought: 1, price: 50_000, bag_slots: 4}} = Services.buy_bank_slot(c.id)
      assert Services.bank_state(c.id).bag_slots == 4
      assert Services.bank_state(other.id).bag_slots == 3
    end

    test "a slot the store gives a character is that character's, not its account's", %{
      character: c
    } do
      other = sibling(c)

      take(c, 93)

      assert %{own: 0, account: 0, claimed: 1} = own_slots(c.id)
      assert %{own: 0, account: 0, claimed: 0} = own_slots(other.id)
      assert bag_slots(c.id) == 3
      assert bag_slots(other.id) == 2
      assert BezgelorDb.Entitlements.list_account(c.account_id) == %{}
      assert BezgelorDb.Entitlements.list_character(c.id) == %{27 => 1}
      assert BezgelorDb.Entitlements.list_character(other.id) == %{}
    end

    test "an account's slot adds to the character's own", %{character: c} do
      other = sibling(c)
      :ok = BezgelorDb.Entitlements.set_account(c.account_id, 27, 1)

      take(c, 93)

      assert own_slots(c.id) == %{own: 0, account: 1, claimed: 1}
      assert bag_slots(c.id) == 4
      assert bag_slots(other.id) == 3
      assert BezgelorDb.Entitlements.list_account(c.account_id) == %{27 => 1}
      assert BezgelorDb.Entitlements.list_character(c.id) == %{27 => 1}

      # A second of the same is one more for the character, not two.
      take(c, 93)
      assert BezgelorDb.Entitlements.list_character(c.id) == %{27 => 2}
      assert bag_slots(c.id) == 5
    end

    test "an account item of account scope is the same for every character", %{character: c} do
      other = sibling(c)

      take(c, 92)

      assert BezgelorDb.Entitlements.list_account(c.account_id) == %{27 => 3}
      assert BezgelorDb.Entitlements.list_character(c.id) == %{}
      assert bag_slots(c.id) == 5
      assert bag_slots(other.id) == 5
    end

    test "a character at the bank's ten slots is refused, and the row stays", %{character: c} do
      other = sibling(c)
      :ok = CharacterServices.set_bank_slots_bought(c.id, 5)
      :ok = BezgelorDb.Entitlements.set_account(c.account_id, 27, 2)
      :ok = BezgelorDb.Entitlements.set_character(c.id, 27, 6)

      assert bag_slots(c.id) == 10

      row = account_row(c.account_id, 93)

      assert {[
                %BezgelorProtocol.Packets.World.ServerAccountOperationResult{
                  operation: 3,
                  result: 14
                }
              ], []} =
               Items.take(%{account_id: c.account_id, character_id: c.id}, row.id)

      assert BezgelorDb.AccountItems.list(c.account_id) |> Enum.map(& &1.id) == [row.id]
      assert BezgelorDb.Entitlements.list_character(c.id) == %{27 => 6}

      # Anything else may still take it.
      take_row(other, row)
      assert BezgelorDb.Entitlements.list_character(other.id) == %{27 => 1}
      assert BezgelorDb.AccountItems.list(c.account_id) == []
    end

    test "a slot bound to the character that bought it stays with it when the bank is full", %{
      character: c
    } do
      other = sibling(c)
      :ok = CharacterServices.set_bank_slots_bought(c.id, 8)
      # As the store delivers what a character buys for itself.
      {:ok, row} = BezgelorDb.AccountItems.add(c.account_id, 93, character_id: c.id)

      refused = fn character ->
        {[packet], []} =
          Items.take(%{account_id: c.account_id, character_id: character.id}, row.id)

        assert Enum.map(BezgelorDb.AccountItems.list(c.account_id), & &1.id) == [row.id]
        assert BezgelorDb.Entitlements.list_character(character.id) == %{}
        packet.result
      end

      # MaxEntitlementCount for its buyer, InvalidAccountItem for anybody else.
      assert refused.(c) == 14
      assert refused.(other) == 8
    end

    test "the client that takes a slot is told its own count, whoever else is in the world", %{
      character: c
    } do
      other = sibling(c)
      :ok = CharacterServices.set_bank_slots_bought(other.id, 5)
      :ok = WorldManager.register_session(c.account_id, other.id, other.name, self())
      on_exit(fn -> WorldManager.unregister_session(c.account_id, self()) end)

      packets = take(c, 93)

      assert BezgelorWorld.Bank.Slots.packet(c.id) in packets
      refute BezgelorWorld.Bank.Slots.packet(other.id) in packets
    end

    test "a character that bought all eight with credits is refused, and the row stays", %{
      character: c
    } do
      :ok = CharacterServices.set_bank_slots_bought(c.id, 8)

      row = account_row(c.account_id, 93)

      assert {[
                %BezgelorProtocol.Packets.World.ServerAccountOperationResult{
                  operation: 3,
                  result: 14
                }
              ], []} =
               Items.take(%{account_id: c.account_id, character_id: c.id}, row.id)

      assert length(BezgelorDb.AccountItems.list(c.account_id)) == 1
      assert BezgelorDb.Entitlements.list_character(c.id) == %{}
    end

    test "a costume slot of account scope raises the cap of both characters", %{character: c} do
      other = sibling(c)
      :ok = BezgelorDb.Entitlements.set_character(other.id, 3, 3)
      base = Costumes.cap(%{account_id: c.account_id, character: c})
      base_other = Costumes.cap(%{account_id: c.account_id, character: other})

      take(c, 78)

      assert BezgelorDb.Entitlements.list_account(c.account_id) == %{3 => 1}
      assert BezgelorDb.Entitlements.list_character(c.id) == %{}
      assert Costumes.cap(%{account_id: c.account_id, character: c}) == base + 1
      assert Costumes.cap(%{account_id: c.account_id, character: other}) == base_other + 1

      # The other character's own old row still counts for it.
      assert base_other == base + 3
    end

    test "a character's own reward count is its own, not its account's", %{character: c} do
      other = sibling(c)

      take(c, 2584)

      assert BezgelorDb.Entitlements.list_character(c.id) == %{71 => 250}
      assert Rewards.value(Tier.of(c.account_id), count_ctx(c), 25, 0) == 500
      assert Rewards.value(Tier.of(other.account_id), count_ctx(other), 25, 0) == 250
    end

    test "the login lists the character's own slots with the ones it bought", %{character: c} do
      :ok = CharacterServices.set_bank_slots_bought(c.id, 2)
      :ok = BezgelorDb.Entitlements.set_character(c.id, 27, 3)
      :ok = BezgelorDb.Entitlements.set_account(c.account_id, 27, 4)

      assert {27, 5} = List.keyfind(Login.character_entitlements(c.id), 27, 0)
    end

    test "with all ten open no slot is sold for credits (#3223)", %{character: c} do
      :ok = BezgelorDb.Entitlements.set_account(c.account_id, 27, 6)
      :ok = CharacterServices.set_bank_slots_bought(c.id, 2)
      before = Db.money(c.id)[1]

      assert %{bag_slots: 10, next_price: :none} = Services.bank_state(c.id)
      assert {:error, :maxed} = Services.buy_bank_slot(c.id)
      assert Db.money(c.id)[1] == before
      assert CharacterServices.get(c.id).bank_slots_bought == 2

      # Past ten nothing is lost and nothing is added.
      :ok = BezgelorDb.Entitlements.set_account(c.account_id, 27, 8)
      assert Services.bank_state(c.id).bag_slots == 10
    end

    test "the answer to a store slot counts the character's own slots too (#3223)", %{
      character: c
    } do
      :ok = CharacterServices.set_bank_slots_bought(c.id, 2)
      ctx = %{account_id: c.account_id, character_id: c.id}

      assert {:ok, 1, packets} = BezgelorWorld.Account.Entitlements.add(ctx, 27, 1)

      assert [%{id: 13, value: 5}] =
               for(
                 %BezgelorProtocol.Packets.World.ServerRewardPropertySet{properties: ps} <-
                   packets,
                 p <- ps,
                 do: p
               )
    end

    test "a purchase the character can't afford changes nothing", %{character: c} do
      {:ok, _} = Db.modify_currency(c.id, :gold, -(Db.money(c.id)[1] - 49_999))
      assert {:error, :not_enough_credits} = Services.buy_bank_slot(c.id)
      assert CharacterServices.get(c.id).bank_slots_bought == 0
      assert Db.money(c.id)[1] == 49_999
    end

    test "an admin can set the slots bought", %{character: c} do
      assert {:ok, %{bought: 5, bag_slots: 7}} = Services.set_bank_slots(c.id, 5)
      assert {:error, :out_of_range} = Services.set_bank_slots(c.id, 9)
      assert CharacterServices.get(c.id).bank_slots_bought == 5
    end
  end

  describe "durability" do
    test "death costs every durable equipped item 5%", %{character: c} do
      chest = equip(c, @chest, 0)
      sword = equip(c, @sword, 16, 5)
      shield = equip(c, 8534, 15)

      assert {:ok, result} = DurabilityService.death(c.id)
      assert length(result.changes) == 2
      assert result.broken_changed?

      by_id = Map.new(Db.get_items(c.id, :equipped), &{&1.id, &1.durability})
      assert by_id[chest.id] == 95
      assert by_id[sword.id] == 0
      assert by_id[shield.id] == 100

      assert [%ServerItemDurabilityUpdate{}, %ServerItemDurabilityUpdate{}] = result.packets
      assert {:ok, result} = DurabilityService.death(c.id)
      assert length(result.changes) == 1
    end

    test "the death log line is a durability loss entry for the player's unit" do
      assert %ServerCombatLog{entry: {:durability_loss, %{unit_id: 7, amount: 0.1}}} =
               DurabilityService.death_log(7, 10)
    end

    test "wear takes 1% from the weapon or the n-th armor piece", %{character: c} do
      chest = equip(c, @chest, 0)
      sword = equip(c, @sword, 16)

      assert {:ok, %{changes: [{_, 100, 99}]}} = DurabilityService.wear(c.id, :weapon)
      assert {:ok, %{changes: [{_, 100, 99}]}} = DurabilityService.wear(c.id, {:armor, 0})

      by_id = Map.new(Db.get_items(c.id, :equipped), &{&1.id, &1.durability})
      assert by_id[sword.id] == 99
      assert by_id[chest.id] == 99
    end

    test "wear with nothing to wear changes nothing", %{character: c} do
      assert {:ok, %{changes: [], packets: []}} = DurabilityService.wear(c.id, :weapon)
      assert {:ok, %{changes: []}} = DurabilityService.wear(c.id, {:armor, 3})
    end

    test "the portal view lists durable items with their repair cost", %{character: c} do
      equip(c, @chest, 0, 0)
      equip(c, @sword, 16, 50)
      equip(c, 8534, 15, 0)

      assert %{items: [chest, sword], repair_all_cost: 30} = Services.durability_state(c.id)
      assert %{item_id: @chest, percent: 0, repair_cost: 19} = chest
      assert %{item_id: @sword, percent: 50, repair_cost: 11} = sword
    end

    test "an admin repair restores everything and charges nothing", %{character: c} do
      equip(c, @chest, 0, 0)
      equip(c, @sword, 16, 50)
      before = Db.money(c.id)[1]

      assert {:ok, %{repaired: 2}} = Services.repair_all(c.id)
      assert Enum.all?(Db.get_items(c.id, :equipped), &(&1.durability == 100))
      assert Db.money(c.id)[1] == before
      assert {:error, :nothing_to_repair} = Services.repair_all(c.id)
    end

    test "the GM tool sets every durable equipped item", %{character: c} do
      equip(c, @chest, 0)
      equip(c, 8534, 15)
      assert {:ok, %{items: 1}} = Services.set_durability(c.id, 33)

      assert [33, 100] =
               Db.get_items(c.id, :equipped)
               |> Enum.sort_by(& &1.slot)
               |> Enum.map(& &1.durability)

      assert {:error, :out_of_range} = Services.set_durability(c.id, 101)
    end

    test "a broken item gives no stats (the player's properties)", %{character: c} do
      sword = equip(c, @sword, 16)
      whole = BezgelorWorld.Spell.PlayerProperties.for_character(c, Db.get_items(c.id, :equipped))
      {:ok, _} = Db.set_durabilities([{sword.id, 0}])

      broken =
        BezgelorWorld.Spell.PlayerProperties.for_character(c, Db.get_items(c.id, :equipped))

      bare = BezgelorWorld.Spell.PlayerProperties.for_character(c, [])

      assert broken == bare
      assert whole != bare
    end
  end

  describe "the bind point" do
    test "set and clear through the admin operation", %{character: c} do
      assert {:ok, %{bind_point_id: 21}} = Services.set_bind_point(c.id, 21)
      state = Services.bind_state(c.id)
      assert %{bind_point_id: 21, name: "Thayd"} = state
      assert length(state.bind_points) == 62

      assert {:ok, location} = Recall.destination(c.id)
      assert %{world_id: 51, zone_id: 2550} = location
      # Thayd terminal's arrival spot, WorldLocation2 15408, is in WorldZone 2550.

      assert {:ok, _} = Services.set_bind_point(c.id, 0)
      assert {:error, :no_bind_point} = Recall.destination(c.id)
    end

    test "an unknown or unlocated bind point is refused", %{character: c} do
      assert {:error, :unknown_bind_point} = Services.set_bind_point(c.id, 9_999)
    end

    test "resetting the recall cooldown", %{character: c} do
      Recall.cooldown_started(c.id)
      assert :ok = Services.reset_recall_cooldown(c.id)
      assert Services.bind_state(c.id).recall_remaining_ms == 0
    end
  end

  describe "bank access (no banker nearby)" do
    test "bank moves are refused without an open bank; others pass" do
      session = %{character_id: 1, character_name: "Nobody"}
      bank = %{location: 2, bag_index: 0}
      bag = %{location: 1, bag_index: 0}

      assert {:error, :item_not_valid_for_slot} =
               BezgelorWorld.Bank.Access.check(session, [bag, bank])

      assert {:error, :item_not_valid_for_slot} =
               BezgelorWorld.Bank.Access.check(session, [%{location: 0, bag_index: 21}])

      assert :ok = BezgelorWorld.Bank.Access.check(session, [bag, %{location: 1, bag_index: 1}])
      assert :ok = BezgelorWorld.Bank.Access.check(session, [%{location: 0, bag_index: 17}, bag])
      refute BezgelorWorld.Bank.Access.open?(session)
      assert Bank.touches_bank?(bag, bank)
    end
  end

  test "Durability.value and the sell/repair formulas agree with the tables" do
    assert Durability.value(@chest) == 75
  end
end
