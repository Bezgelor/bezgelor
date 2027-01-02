defmodule BezgelorWorld.RunecraftingTest do
  @moduledoc """
  Runes and rune slots: elements and fits (pure), the install plan and its
  properties, the four engraving messages through the database (install,
  clear, add slot, reroll) with refusals that change nothing and a
  conservation check, the properties runes give equipped gear, the item
  message's rune fields, and making a rune at a station.
  """
  use BezgelorDb.DataCase
  use ExUnitProperties

  alias BezgelorData.Runes
  alias BezgelorDb.AccountCurrencies
  alias BezgelorProtocol.Packets.World.{NetworkItem, ServerAccountCurrencyGrant}
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P
  alias BezgelorWorld.{Crafting, Inventory, ItemProperties, Runecrafting, Tradeskills}
  alias BezgelorWorld.Storefront.Mode

  # Gear: Sturdy Titanium Breastplate 1219 (heavy chest, excellent: 2 default slots, at most 3);
  # The Stormsword 15053 (fixed sockets Life, Logic, Fusion). Runes: 78240 Fire (crit), 78241 Fire (reflect),
  # 78242 Water (multi-hit), 78250 Life (health), 81190 a Fusion rune.
  @gear 1219
  @fixed 15_053
  # The Rune Rundown shoulders: one fixed Life socket (ItemRuneInstance 139, socketCountMax 0), quality 3 (maxRunes 2).
  @rundown 84_804
  @fire_crit 78_240
  @fire_reflect 78_241
  @water 78_242
  @life 78_250
  @fusion_rune 81_190
  # Set runes (Striker: Multi-Hit, Strikethrough) and two runes with a special (Full Strength, Shredder).
  @set_multi_hit 78_596
  @set_strikethrough 78_597
  @full_strength 80_982
  @shredder 80_983
  @air 1
  @water_slot 2
  @fire_slot 4
  @fusion_slot 7

  describe "elements and slots (pure)" do
    test "a rune's elements follow its type; a Fusion rune fits everything" do
      assert Runes.rune_elements(@fire_crit) == [@fire_slot]
      assert Runes.rune_elements(@water) == [@water_slot]
      assert Runes.rune_elements(@life) == [6]
      assert Runes.rune_elements(@fusion_rune) == Enum.to_list(1..7)
      assert Runes.rune_elements(14_426) == nil
      assert Runes.rune_elements(0) == nil
    end

    test "fits: the slot's element, a Fusion slot takes any, a Fusion rune any slot" do
      assert Runes.fits?([@fire_slot], @fire_slot)
      refute Runes.fits?([@fire_slot], @water_slot)
      assert Runes.fits?([@fire_slot], @fusion_slot)
      assert Runes.fits?(Enum.to_list(1..7), @air)
      assert Runes.fits?([@fire_slot, @water_slot], @water_slot)
    end

    test "gear carries runes by quality; fixed sockets come from the item" do
      row = fn id ->
        {:ok, r} = BezgelorData.Store.get(:items, id)
        Map.put(r, :id, id)
      end

      assert Runes.gear?(row.(@gear))
      assert Runes.max_for(row.(@gear)) == 3
      refute Runes.gear?(row.(14_426))
      assert Runes.max_for(row.(14_426)) == 0
      assert Runes.fixed_sockets(@fixed) == [6, 5, 7]
      assert Runes.max_for(row.(@fixed)) >= 3
      assert Runes.fixed_sockets(@gear) == nil
    end

    test "the add limit is the client's: socketCountMax, else the quality's maxRunes; fixed sockets do not lower it" do
      row = fn id ->
        {:ok, r} = BezgelorData.Store.get(:items, id)
        Map.put(r, :id, id)
      end

      # quality 3 (maxRunes 2), one fixed socket: one more slot
      assert Runes.add_limit(row.(@rundown)) == 2
      assert Runes.may_add_slot?(row.(@rundown), 1)
      refute Runes.may_add_slot?(row.(@rundown), 2)
      # three fixed sockets at the quality's 3: full
      assert Runes.add_limit(row.(@fixed)) == 3
      refute Runes.may_add_slot?(row.(@fixed), 3)
      # ordinary gear: the quality's maxRunes, as before
      assert Runes.add_limit(row.(@gear)) == Runes.max_for(row.(@gear))
      # a rune instance's socketCountMax wins over the quality (instance 191: 2 fixed, at most 3)
      assert Runes.add_limit(row.(90_178)) == 3
      # not gear: no slots at all
      assert Runes.add_limit(row.(14_426)) == 0
      refute Runes.may_add_slot?(row.(14_426), 0)
      # flag bit 12 adds one (no item in this client has it)
      assert Runes.add_limit(Map.update!(row.(@rundown), :flags, &Bitwise.bor(&1, 0x1000))) == 3
    end

    test "slots that do not count (RandomGlyphData bits 0-2) are left out of the add check, unsigned" do
      row = fn id ->
        {:ok, r} = BezgelorData.Store.get(:items, id)
        Map.put(r, :id, id)
      end

      shoulders = row.(@rundown)

      # 2 slots, one of them free: counts as 1, below 2
      assert Runes.may_add_slot?(shoulders, 2, 1)
      refute Runes.may_add_slot?(shoulders, 2, 0)
      refute Runes.may_add_slot?(shoulders, 3, 1)
      # more free slots than slots never allows an add (the client's unsigned compare)
      refute Runes.may_add_slot?(shoulders, 0, 1)
    end

    test "default slots: the quality's count, never Fusion, the same for the same item" do
      {:ok, r} = BezgelorData.Store.get(:items, @gear)
      row = Map.put(r, :id, @gear)
      slots = Runes.default_slots(row, 77)
      assert length(slots) == 2
      assert Enum.all?(slots, &(&1 in 1..6))
      assert Runes.default_slots(row, 77) == slots
      assert Runes.default_slots(%{row | quality_id: 2}, 77) == []
      assert Runes.default_slots(Map.put(row, :id, @fixed), 77) == [6, 5, 7]
    end

    # Items 90178-90183 have a rune instance with two untyped sockets: the client starts them with two slots
    # (its definedSocketCount), and the server gave them the quality's four random ones.
    test "an item whose rune instance has only untyped sockets starts with as many slots as the instance defines" do
      for id <- 90_178..90_183 do
        row = rune_item(id)
        assert %{definedSocketCount: 2} = instance_of(id)
        slots = Runes.default_slots(row, 77)
        assert length(slots) == 2, "item #{id}: #{inspect(slots)}"
        assert length(slots) == Runes.base_slots(row), "item #{id}"
      end
    end

    # Every piece of gear with a rune instance and no typed socket: the slots it starts with are the instance's
    # count, whatever the quality says (a count of 0 gives none).
    test "gear with a rune instance but no fixed socket starts with the instance's slot count" do
      checked =
        for %{id: item_id} <- BezgelorData.Store.list(:item_rune_links),
            {:ok, r} <- [BezgelorData.Store.get(:items, item_id)],
            row = Map.put(r, :id, item_id),
            Runes.gear?(row),
            Runes.fixed_sockets(item_id) in [nil, []],
            %{definedSocketCount: n} <- [instance_of(item_id)],
            is_integer(n) do
          assert length(Runes.default_slots(row, 77)) == n, "item #{item_id}"
        end

      assert checked != []
    end

    defp rune_item(id) do
      {:ok, r} = BezgelorData.Store.get(:items, id)
      Map.put(r, :id, id)
    end

    defp instance_of(item_id) do
      with {:ok, %{itemRuneInstanceId: iid}} <- BezgelorData.Store.get(:item_rune_links, item_id),
           {:ok, instance} <- BezgelorData.Store.get(:item_rune_instances, iid) do
        instance
      else
        _ -> nil
      end
    end
  end

  describe "the install plan (pure)" do
    defp st(slots, installed), do: %{slots: slots, installed: installed}

    test "new runes go in fitting empty slots and are consumed once each" do
      assert {:ok, %{installed: [@fire_crit, @water, 0], consume: consume}} =
               Runecrafting.plan_install(st([4, 2, 7], [0, 0, 0]), [@fire_crit, @water, 0], %{
                 @fire_crit => 1,
                 @water => 2
               })

      assert consume == %{@fire_crit => 1, @water => 1}
    end

    test "refusals: element, missing, duplicate, occupied, not a rune, wrong length" do
      owned = %{@fire_crit => 1, @fire_reflect => 1, @water => 1, 14_426 => 3}
      s = st([4, 4, 2], [0, 0, 0])
      assert {:error, :invalid_slot} = Runecrafting.plan_install(s, [@water, 0, 0], owned)

      # one in the bags, two asked for
      assert {:error, :missing_rune} =
               Runecrafting.plan_install(s, [@fire_crit, @fire_crit, 0], owned)

      assert {:error, :missing_rune} =
               Runecrafting.plan_install(st([4, 4, 7], [0, 0, 0]), [@fire_crit, 0, @life], owned)

      assert {:error, :rune_exists} =
               Runecrafting.plan_install(
                 st([4, 4, 2], [@fire_crit, 0, 0]),
                 [@fire_reflect, 0, 0],
                 owned
               )

      assert {:error, :invalid_item} = Runecrafting.plan_install(s, [14_426, 0, 0], owned)
      assert {:error, :invalid_slot} = Runecrafting.plan_install(s, [@fire_crit], owned)
      assert {:error, :invalid_item} = Runecrafting.plan_install(st([], []), [], owned)
    end

    # The client's own rule (its list of runes for a slot, and the patch notes of 21 October 2015).
    test "a plain rune goes in as often as it fits; a set rune once per item; one rune with a special per item" do
      owned =
        Map.new(
          [@fire_crit, @set_multi_hit, @set_strikethrough, @full_strength, @shredder],
          &{&1, 3}
        )

      fusion = st([7, 7, 7], [0, 0, 0])
      plan = &Runecrafting.plan_install(&1, &2, owned)

      assert {:ok, %{consume: %{@fire_crit => 3}}} =
               plan.(fusion, [@fire_crit, @fire_crit, @fire_crit])

      assert {:ok, %{consume: %{@fire_crit => 1}}} =
               plan.(st([7, 7, 7], [@fire_crit, 0, 0]), [@fire_crit, 0, @fire_crit])

      assert {:ok, _} = plan.(fusion, [@set_multi_hit, @set_strikethrough, @full_strength])

      for {first, second} <- [
            {@set_multi_hit, @set_multi_hit},
            {@full_strength, @full_strength},
            {@full_strength, @shredder}
          ] do
        assert {:error, :duplicate_rune} = plan.(fusion, [first, 0, second])

        assert {:error, :duplicate_rune} =
                 plan.(st([7, 7, 7], [0, 0, first]), [second, 0, first])
      end

      # What an item already has stays, whatever it is, and another rune still goes beside it.
      assert {:ok, %{installed: [@full_strength, @shredder, @fire_crit]}} =
               plan.(st([7, 7, 7], [@full_strength, @shredder, 0]), [
                 @full_strength,
                 @shredder,
                 @fire_crit
               ])
    end

    test "every rune with a special is of the one type, and none counts towards a set" do
      for rune <- [@full_strength, @shredder, @fusion_rune],
          do: assert(Runes.special?(rune) and not Runes.set?(rune))

      for rune <- [@set_multi_hit, @set_strikethrough],
          do: assert(Runes.set?(rune) and not Runes.special?(rune))

      for rune <- [@fire_crit, @fire_reflect, @water, @life],
          do: refute(Runes.set?(rune) or Runes.special?(rune))
    end

    property "an accepted plan conserves the runes: what it consumes is what it adds" do
      check all(
              slots <- list_of(member_of([1, 2, 3, 4, 5, 6, 7]), min_length: 1, max_length: 5),
              wanted <-
                list_of(
                  member_of([0, @fire_crit, @fire_reflect, @water, @life, @fusion_rune, 14_426]),
                  min_length: 1,
                  max_length: 5
                ),
              have <- list_of(integer(0..2), length: 5)
            ) do
        owned =
          [@fire_crit, @fire_reflect, @water, @life, @fusion_rune] |> Enum.zip(have) |> Map.new()

        requested = Enum.take(wanted ++ List.duplicate(0, 5), length(slots))

        case Runecrafting.plan_install(
               st(slots, List.duplicate(0, length(slots))),
               requested,
               owned
             ) do
          {:ok, %{installed: installed, consume: consume}} ->
            added = installed |> Enum.reject(&(&1 == 0)) |> Enum.frequencies()
            assert added == consume

            assert Enum.count(installed, &Runes.special?/1) <= 1

            for {rune, n} <- consume, do: assert(n <= Map.fetch!(owned, rune))

            for {slot, rune} <- Enum.zip(slots, installed),
                rune != 0,
                do: assert(Runes.fits?(Runes.rune_elements(rune), slot))

          {:error, reason} ->
            assert reason in [:invalid_slot, :invalid_item, :duplicate_rune, :missing_rune]
        end
      end
    end
  end

  defp price(action, item_id) do
    {:ok, row} = BezgelorData.Store.get(:items, item_id)
    {:ok, copper} = BezgelorWorld.Runecrafting.Prices.credits(action, row)
    copper
  end

  describe "the messages" do
    setup do
      {account, character} = account_with_character()

      %{c: %{id: character.id, name: character.name}, cid: character.id, account: account.id}
    end

    # No station in reach: the session has no world (engraving gear needs none, production report 4).
    defp ctx(c, extra \\ %{}), do: Map.merge(%{character: c, session: %{}}, extra)

    defp give(cid, item_id, count \\ 1, attrs \\ %{}) do
      {:ok, model} =
        cid |> Inventory.load() |> Inventory.create(item_id, count, :admin, attrs: attrs)

      {:ok, _} = Inventory.commit(model)
    end

    defp engraved(slots, installed), do: %{runes: %{"slots" => slots, "installed" => installed}}
    defp count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)

    defp stored(cid, item_id),
      do: cid |> BezgelorDb.Inventory.get_items() |> Enum.find(&(&1.item_id == item_id))

    defp credits(cid), do: BezgelorDb.Inventory.get_currency(cid, :gold)

    defp encodes!(packets) do
      for p <- packets do
        {op, bin} = BezgelorWorld.Housing.encode(p)
        assert is_atom(op) and is_binary(bin)
      end

      packets
    end

    test "install: the runes leave the bags, the item remembers them and is sent again", %{
      c: c,
      cid: cid
    } do
      give(cid, @gear, 1, engraved([4, 2, 7], [0, 0, 0]))
      give(cid, @fire_crit)
      give(cid, @water)
      guid = stored(cid, @gear).id

      assert {:ok, packets, false} =
               Runecrafting.install(ctx(c), %{
                 item_guid: guid,
                 rune_item_ids: [@fire_crit, @water, 0]
               })

      encodes!(packets)
      assert %P.ServerTradeskillSigilResult{result: 0} = List.last(packets)
      assert count(cid, @fire_crit) == 0 and count(cid, @water) == 0

      assert %{"installed" => [@fire_crit, @water, 0], "slots" => [4, 2, 7]} =
               stored(cid, @gear).runes

      add =
        Enum.find(
          packets,
          &match?(%BezgelorProtocol.Packets.World.ServerItemAdd{item_id: @gear}, &1)
        )

      assert add.glyphs == [@fire_crit, @water, 0]
      # three bits per slot from bit 7: Fire 4, Water 2, Fusion 7
      # and the slot bought beyond the gear's 2 default ones in bits 3-5
      assert add.random_glyph_data ==
               Bitwise.bsl(4, 7) + Bitwise.bsl(2, 10) + Bitwise.bsl(7, 13) + Bitwise.bsl(1, 3)
    end

    test "a bound item stays bound for the client when a rune goes in, comes out or a slot is added",
         %{c: c, cid: cid} do
      give(cid, @gear, 1, Map.put(engraved([@fire_slot, @water_slot], [0, 0]), :bound, true))
      give(cid, @fire_crit)
      guid = stored(cid, @gear).id
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 10_000_000)

      flags = fn packets ->
        for %BezgelorProtocol.Packets.World.ServerItemAdd{item_id: @gear} = add <- packets,
            do: add.flags
      end

      assert {:ok, packets, false} =
               Runecrafting.install(ctx(c), %{item_guid: guid, rune_item_ids: [@fire_crit, 0]})

      assert flags.(packets) == [0x01]

      assert {:ok, packets, false} =
               Runecrafting.clear(ctx(c), %{
                 item_guid: guid,
                 slot_index: 0,
                 recover: false,
                 use_group_currency: false
               })

      assert flags.(packets) == [0x01]

      assert {:ok, packets, false} =
               Runecrafting.add_slot(ctx(c), %{
                 item_guid: guid,
                 not_fusion: false,
                 rune_type: 0
               })

      assert flags.(packets) == [0x01]
      assert stored(cid, @gear).bound
    end

    test "an item that is not bound stays free when a rune goes in", %{c: c, cid: cid} do
      give(cid, @gear, 1, engraved([@fire_slot, @water_slot], [0, 0]))
      give(cid, @fire_crit)

      assert {:ok, packets, false} =
               Runecrafting.install(ctx(c), %{
                 item_guid: stored(cid, @gear).id,
                 rune_item_ids: [@fire_crit, 0]
               })

      assert %{flags: 0} =
               Enum.find(
                 packets,
                 &match?(%BezgelorProtocol.Packets.World.ServerItemAdd{item_id: @gear}, &1)
               )
    end

    test "refusals change nothing", %{c: c, cid: cid} do
      give(cid, @gear, 1, engraved([4, 2, 7], [@fire_crit, 0, 0]))
      give(cid, @fire_reflect)
      give(cid, @water)
      give(cid, 14_426, 2)
      guid = stored(cid, @gear).id
      before = stored(cid, @gear).runes

      assert {:error, :invalid_slot} =
               Runecrafting.install(ctx(c), %{
                 item_guid: guid,
                 rune_item_ids: [@fire_crit, @fire_reflect, 0]
               })

      assert {:error, :rune_exists} =
               Runecrafting.install(ctx(c), %{
                 item_guid: guid,
                 rune_item_ids: [@fire_reflect, 0, 0]
               })

      assert {:error, :missing_rune} =
               Runecrafting.install(ctx(c), %{
                 item_guid: guid,
                 rune_item_ids: [@fire_crit, 0, @life]
               })

      assert {:error, :invalid_item} =
               Runecrafting.install(ctx(c), %{
                 item_guid: guid,
                 rune_item_ids: [@fire_crit, 14_426, 0]
               })

      assert {:error, :invalid_item} =
               Runecrafting.install(ctx(c), %{
                 item_guid: stored(cid, 14_426).id,
                 rune_item_ids: [0]
               })

      assert {:error, :invalid_item} =
               Runecrafting.install(ctx(c), %{item_guid: 999_999_999, rune_item_ids: [0]})

      assert count(cid, @water) == 1 and count(cid, @fire_reflect) == 1
      assert stored(cid, @gear).runes == before
    end

    test "clear: destroy is free, recovering costs credits and returns the rune", %{
      c: c,
      cid: cid
    } do
      give(cid, @gear, 1, engraved([4, 2, 7], [@fire_crit, @water, 0]))
      guid = stored(cid, @gear).id

      assert {:ok, packets, false} =
               Runecrafting.clear(ctx(c), %{
                 item_guid: guid,
                 slot_index: 0,
                 recover: false,
                 use_group_currency: false
               })

      encodes!(packets)
      assert %{"installed" => [0, @water, 0]} = stored(cid, @gear).runes
      assert count(cid, @fire_crit) == 0

      # recovering needs credits
      cost = price(:recover, @gear)

      assert {:error, {:cannot_pay, :recover, {:credits, ^cost}}} =
               Runecrafting.clear(ctx(c), %{
                 item_guid: guid,
                 slot_index: 1,
                 recover: true,
                 use_group_currency: false
               })

      assert %{"installed" => [0, @water, 0]} = stored(cid, @gear).runes

      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, cost + 10)

      assert {:ok, packets, false} =
               Runecrafting.clear(ctx(c), %{
                 item_guid: guid,
                 slot_index: 1,
                 recover: true,
                 use_group_currency: false
               })

      assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerCombatReward{}, &1))
      assert credits(cid) == 10
      assert count(cid, @water) == 1
      assert %{"installed" => [0, 0, 0]} = stored(cid, @gear).runes

      # an empty slot
      assert {:error, :invalid_slot} =
               Runecrafting.clear(ctx(c), %{
                 item_guid: guid,
                 slot_index: 2,
                 recover: false,
                 use_group_currency: false
               })
    end

    test "add slot: random element for credits, up to the quality's maximum",
         %{c: c, cid: cid} do
      give(cid, @gear, 1, engraved([4, 2], [0, 0]))
      guid = stored(cid, @gear).id

      cost = price(:add, @gear)

      assert {:error, {:cannot_pay, :add, {:credits, ^cost}}} =
               Runecrafting.add_slot(ctx(c), %{item_guid: guid, not_fusion: false, rune_type: 0})

      assert %{"slots" => [4, 2]} = stored(cid, @gear).runes

      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 100_000)

      assert {:ok, packets, false} =
               Runecrafting.add_slot(ctx(c), %{item_guid: guid, not_fusion: false, rune_type: 0})

      encodes!(packets)
      assert %{"slots" => [4, 2, type], "installed" => [0, 0, 0]} = stored(cid, @gear).runes
      assert type in 1..6

      assert credits(cid) == 100_000 - cost

      # the quality's maximum (3) is reached
      assert {:error, :rune_slot_limit} =
               Runecrafting.add_slot(ctx(c), %{item_guid: guid, not_fusion: false, rune_type: 0})
    end

    test "an item made with a power core costs by the core's level, as the window shows it",
         %{c: c, cid: cid} do
      # Artisan's Prototype Brand, level 42 in its row, with a core of level 8.
      brand = 81_446
      circuit = %{"props" => [], "charges" => [], "core" => 84_106, "level" => 8}
      give(cid, brand, 1, Map.put(engraved([4], [0]), :circuit, circuit))
      guid = stored(cid, brand).id
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 200_000)

      assert price(:add, brand) == 96_800

      assert {:ok, _packets, false} =
               Runecrafting.add_slot(ctx(c), %{item_guid: guid, not_fusion: false, rune_type: 0})

      assert credits(cid) == 200_000 - 2_200
    end

    test "fixed-socket gear adds a slot up to the client's limit (Rune Rundown shoulders, production report 5)",
         %{c: c, cid: cid} do
      give(cid, @rundown)
      guid = stored(cid, @rundown).id
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 100_000)

      # one fixed Life socket, the client's limit 2: one slot may be added
      assert {:ok, packets, false} =
               Runecrafting.add_slot(ctx(c), %{item_guid: guid, not_fusion: false, rune_type: 0})

      encodes!(packets)
      assert %{"slots" => [6, type], "installed" => [0, 0]} = stored(cid, @rundown).runes

      # The client counts an item's slots from the item object it built; one bought slot is only
      # seen when it builds a new one: the item is taken away and added again, in that order.
      guid_ = guid
      kinds = Enum.map(packets, fn %mod{} -> mod end)

      delete_at =
        Enum.find_index(
          packets,
          &match?(%BezgelorProtocol.Packets.World.ServerItemDelete{guid: ^guid_}, &1)
        )

      add_at =
        Enum.find_index(
          packets,
          &match?(%BezgelorProtocol.Packets.World.ServerItemAdd{item_id: @rundown}, &1)
        )

      assert is_integer(delete_at) and is_integer(add_at) and delete_at < add_at, inspect(kinds)

      # The open engraving window holds the old item object and redraws only for that object
      # (Runecrafting.lua OnItemModified), so the player is told to reopen it, before the result.
      notice_at =
        Enum.find_index(
          packets,
          &match?(
            %BezgelorProtocol.Packets.World.Chat.ServerChat{
              text: "The item's rune slots changed" <> _
            },
            &1
          )
        )

      assert is_integer(notice_at) and notice_at > add_at, inspect(kinds)
      assert %P.ServerTradeskillSigilResult{result: 0} = List.last(packets)
      assert type in 1..6
      assert credits(cid) < 100_000

      # the item message now carries both slots, so the client's slot count matches
      item = stored(cid, @rundown)
      f = NetworkItem.rune_fields(%{id: item.id, item_id: @rundown, runes: item.runes})
      # the bought slot is counted in bits 3-5 (bez-x8q7): the client's count is base + these
      assert f == %{
               random_glyph_data: Bitwise.bsl(6, 7) + Bitwise.bsl(type, 10) + Bitwise.bsl(1, 3),
               glyphs: [0, 0]
             }

      # at 2 the limit is reached; nothing changes and nothing is charged
      before = credits(cid)

      assert {:error, :rune_slot_limit} =
               Runecrafting.add_slot(ctx(c), %{item_guid: guid, not_fusion: false, rune_type: 0})

      assert %{"slots" => [6, ^type]} = stored(cid, @rundown).runes
      assert credits(cid) == before

      # the fixed socket still takes its rune
      give(cid, @life)

      assert {:ok, _, false} =
               Runecrafting.install(ctx(c), %{item_guid: guid, rune_item_ids: [@life, 0]})
    end

    test "reroll: an empty slot changes element; a filled one cannot", %{c: c, cid: cid} do
      give(cid, @gear, 1, engraved([4, 2, 7], [@fire_crit, 0, 0]))
      guid = stored(cid, @gear).id
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 10_000)

      assert {:error, :invalid_slot} =
               Runecrafting.reroll(ctx(c), %{item_guid: guid, slot_index: 0, rune_type: 0})

      assert {:ok, packets, false} =
               Runecrafting.reroll(ctx(c), %{item_guid: guid, slot_index: 1, rune_type: 0})

      encodes!(packets)
      assert %{"slots" => [4, new, 7]} = stored(cid, @gear).runes
      assert new in 1..6 and new != 2
      assert credits(cid) == 10_000 - price(:reroll, @gear)
    end

    test "the slot is the one the client names, counted from 0", %{c: c, cid: cid} do
      give(cid, @gear, 1, engraved([4, 2, 7], [0, @water, 0]))
      guid = stored(cid, @gear).id
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 10_000)

      # Slot 1 holds a rune, slot 2 none: neither is taken for the one before it.
      assert {:error, :invalid_slot} =
               Runecrafting.reroll(ctx(c), %{item_guid: guid, slot_index: 1, rune_type: 0})

      assert {:error, :invalid_slot} =
               Runecrafting.clear(ctx(c), %{
                 item_guid: guid,
                 slot_index: 2,
                 recover: false,
                 use_group_currency: false
               })

      assert %{"slots" => [4, 2, 7], "installed" => [0, @water, 0]} = stored(cid, @gear).runes
      assert credits(cid) == 10_000
    end

    test "a price that can't be paid is said in the chat, and nothing changes; with the last copper it goes through",
         %{c: c, cid: cid} do
      give(cid, @gear, 1, engraved([4, 2], [@fire_crit, 0]))
      item = stored(cid, @gear)
      run = &BezgelorWorld.Handler.TradeskillHandler.run(ctx(c), &1, &2)

      asks = [
        add:
          {:client_crafting_rune_slot_add, %{item_guid: item.id, not_fusion: false, rune_type: 0}},
        reroll:
          {:client_crafting_rune_slot_reroll, %{item_guid: item.id, slot_index: 1, rune_type: 0}},
        recover:
          {:client_crafting_rune_slot_clear,
           %{item_guid: item.id, slot_index: 0, recover: true, use_group_currency: false}}
      ]

      for {action, {opcode, message}} <- asks do
        cost = price(action, @gear)
        before = stored(cid, @gear)

        {:ok, %{gold: ^cost}} =
          BezgelorDb.Inventory.modify_currency(cid, :gold, cost - credits(cid))

        {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, -1)

        assert {:ok, [line, %P.ServerTradeskillSigilResult{result: 1}] = packets} =
                 run.(opcode, message)

        encodes!(packets)
        silver = cost |> div(100) |> rem(100)
        assert line.text =~ "#{div(cost, 10_000)} gold" or cost < 10_000
        assert line.text =~ "#{silver} silver" or silver == 0
        assert line.text =~ "Nothing was changed."
        assert stored(cid, @gear).runes == before.runes
        assert credits(cid) == cost - 1
        assert count(cid, @fire_crit) == 0

        {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 1)
        assert {:ok, packets} = run.(opcode, message)
        assert %P.ServerTradeskillSigilResult{result: 0} = List.last(packets)
        assert credits(cid) == 0
      end

      assert count(cid, @fire_crit) == 1
    end

    test "two clicks at once: what only one can be paid for happens once", %{c: c, cid: cid} do
      give(cid, @gear, 1, engraved([4], [0]))
      guid = stored(cid, @gear).id
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, price(:add, @gear))

      add = fn ->
        Runecrafting.add_slot(ctx(c), %{item_guid: guid, not_fusion: false, rune_type: 0})
      end

      results = [Task.async(add), Task.async(add)] |> Task.await_many(30_000)

      assert [{:error, {:cannot_pay, :add, {:credits, _}}}, {:ok, _, false}] =
               Enum.sort_by(results, &elem(&1, 0))

      assert %{"slots" => [4, _]} = stored(cid, @gear).runes
      assert credits(cid) == 0
    end

    # Gear of Superb quality (4): a chosen slot 10 + 5 x 2 tokens, another element 3 + 3 x 2; a green rune of no set 5.
    @asks [
      {:add, 20, :client_crafting_rune_slot_add, %{not_fusion: true, rune_type: 11}},
      {:reroll, 9, :client_crafting_rune_slot_reroll, %{slot_index: 1, rune_type: 12}},
      {:recover, 5, :client_crafting_rune_slot_clear,
       %{slot_index: 0, recover: true, use_group_currency: true}}
    ]

    test "a chosen element, and a rune recovered from the group currency, cost the account's service tokens",
         %{c: c, cid: cid, account: account} do
      give(cid, @gear, 1, engraved([4, 2], [@fire_crit, 0]))
      guid = stored(cid, @gear).id
      ctx = ctx(c, %{session: %{account_id: account}})

      for {action, cost, opcode, message} <- @asks do
        run = fn ->
          BezgelorWorld.Handler.TradeskillHandler.run(
            ctx,
            opcode,
            Map.put(message, :item_guid, guid)
          )
        end

        # One token short: refused with the price, and nothing changes.
        before = stored(cid, @gear).runes
        {:ok, _} = AccountCurrencies.set(account, 9, cost - 1, "test")
        written = length(AccountCurrencies.transactions(account))

        assert {:ok, [line, %P.ServerTradeskillSigilResult{result: 1}] = packets} = run.()
        encodes!(packets)
        assert line.text =~ "costs #{cost} service tokens"
        assert line.text =~ "Nothing was changed."
        assert stored(cid, @gear).runes == before, "#{action}"
        assert AccountCurrencies.balance(account, 9) == cost - 1
        assert length(AccountCurrencies.transactions(account)) == written
        assert count(cid, @fire_crit) == 0

        # With enough: taken once, and the client hears the new balance.
        {:ok, _} = AccountCurrencies.set(account, 9, cost + 3, "test")
        assert {:ok, packets} = run.()
        encodes!(packets)

        assert [%ServerAccountCurrencyGrant{type: 9, new_amount: 3}] =
                 Enum.filter(packets, &is_struct(&1, ServerAccountCurrencyGrant))

        assert %P.ServerTradeskillSigilResult{result: 0} = List.last(packets)
        assert AccountCurrencies.balance(account, 9) == 3

        assert [%{delta: delta, reason: "runecrafting"} | _] =
                 AccountCurrencies.transactions(account)

        assert delta == -cost
      end

      # Logic (11) was added and Life (12) took Water's place; the credits were not touched.
      assert %{"slots" => [4, 6, 5], "installed" => [0, 0, 0]} = stored(cid, @gear).runes
      assert count(cid, @fire_crit) == 1
      assert credits(cid) == 0
    end

    test "what the window doesn't offer is refused and takes no tokens", %{
      c: c,
      cid: cid,
      account: account
    } do
      give(cid, @gear, 1, engraved([4, 2, 7], [0, 0, 0]))
      guid = stored(cid, @gear).id
      ctx = ctx(c, %{session: %{account_id: account}})
      {:ok, _} = AccountCurrencies.set(account, 9, 500, "test")
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 1_000_000)
      before = stored(cid, @gear).runes

      # Fusion, numbers that name no element, the element the slot has already, and one slot too many.
      for type <- [13, 1, 6, 31] do
        assert {:error, :invalid_slot} =
                 Runecrafting.reroll(ctx, %{item_guid: guid, slot_index: 1, rune_type: type})
      end

      assert {:error, :invalid_slot} =
               Runecrafting.reroll(ctx, %{item_guid: guid, slot_index: 1, rune_type: 8})

      for {type, reason} <- [{13, :invalid_slot}, {2, :invalid_slot}, {8, :rune_slot_limit}] do
        assert {:error, ^reason} =
                 Runecrafting.add_slot(ctx, %{item_guid: guid, not_fusion: true, rune_type: type})
      end

      assert stored(cid, @gear).runes == before
      assert AccountCurrencies.balance(account, 9) == 500
      assert credits(cid) == 1_000_000
    end

    test "a random slot goes by its bit: the number beside it is the slot's", %{
      c: c,
      cid: cid,
      account: account
    } do
      give(cid, @gear, 1, engraved([4, 2], [0, 0]))
      guid = stored(cid, @gear).id
      {:ok, _} = AccountCurrencies.set(account, 9, 500, "test")
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, price(:add, @gear))

      assert {:ok, _, false} =
               Runecrafting.add_slot(ctx(c, %{session: %{account_id: account}}), %{
                 item_guid: guid,
                 not_fusion: false,
                 rune_type: 3
               })

      assert AccountCurrencies.balance(account, 9) == 500
      assert credits(cid) == 0
    end

    # (on one database connection: runecrafting_race_test.exs has them on two)
    test "two clicks at once take the tokens for one, and give one slot", %{
      c: c,
      cid: cid,
      account: account
    } do
      give(cid, @gear, 1, engraved([4], [0]))
      guid = stored(cid, @gear).id
      {:ok, _} = AccountCurrencies.set(account, 9, 39, "test")

      add = fn ->
        Runecrafting.add_slot(ctx(c, %{session: %{account_id: account}}), %{
          item_guid: guid,
          not_fusion: true,
          rune_type: 9
        })
      end

      results = [Task.async(add), Task.async(add)] |> Task.await_many(30_000)

      assert [{:error, {:cannot_pay, :add, {:tokens, 20}}}, {:ok, _, false}] =
               Enum.sort_by(results, &elem(&1, 0))

      assert %{"slots" => [4, 3], "installed" => [0, 0]} = stored(cid, @gear).runes
      assert AccountCurrencies.balance(account, 9) == 19
    end

    test "a free store takes no tokens", %{c: c, cid: cid, account: account} do
      :ok = Mode.put(:free)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :storefront_mode) end)
      give(cid, @gear, 1, engraved([4], [0]))
      guid = stored(cid, @gear).id

      assert {:ok, packets, false} =
               Runecrafting.add_slot(ctx(c, %{session: %{account_id: account}}), %{
                 item_guid: guid,
                 not_fusion: true,
                 rune_type: 9
               })

      refute Enum.any?(packets, &is_struct(&1, ServerAccountCurrencyGrant))
      assert %{"slots" => [4, 3]} = stored(cid, @gear).runes
      assert AccountCurrencies.transactions(account) == []
    end

    test "bags too full for the rune: nothing is taken", %{c: c, cid: cid, account: account} do
      give(cid, @gear, 1, engraved([4, 2], [@fire_crit, 0]))
      guid = stored(cid, @gear).id
      {:ok, _} = AccountCurrencies.set(account, 9, 500, "test")
      fill_bags(cid)

      assert {:error, :item_inventory_full} =
               Runecrafting.clear(ctx(c, %{session: %{account_id: account}}), %{
                 item_guid: guid,
                 slot_index: 0,
                 recover: true,
                 use_group_currency: true
               })

      item = Enum.find(BezgelorDb.Inventory.get_items(cid), &(&1.id == guid))
      assert %{"installed" => [@fire_crit, 0]} = item.runes
      assert AccountCurrencies.balance(account, 9) == 500
    end

    defp fill_bags(cid) do
      model = Inventory.load(cid)

      case Inventory.create(model, @gear, 1, :admin) do
        {:ok, model} ->
          {:ok, _} = Inventory.commit(model)
          fill_bags(cid)

        {:error, _} ->
          :ok
      end
    end

    test "fixed sockets cannot be rerolled; at the client's limit no slot can be added", %{
      c: c,
      cid: cid
    } do
      give(cid, @fixed)
      guid = stored(cid, @fixed).id
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 100_000)

      assert {:error, :invalid_item} =
               Runecrafting.reroll(ctx(c), %{item_guid: guid, slot_index: 0, rune_type: 0})

      # three fixed sockets, the client's limit 3 (quality maxRunes): full
      assert {:error, :rune_slot_limit} =
               Runecrafting.add_slot(ctx(c), %{item_guid: guid, not_fusion: false, rune_type: 0})

      assert credits(cid) == 100_000
      # but a Fusion rune goes in the Fusion socket and a Life rune in the Life socket
      give(cid, @life)
      give(cid, @fusion_rune)

      assert {:ok, _, false} =
               Runecrafting.install(ctx(c), %{
                 item_guid: guid,
                 rune_item_ids: [@life, 0, @fusion_rune]
               })

      assert %{"slots" => [6, 5, 7], "installed" => [@life, 0, @fusion_rune]} =
               stored(cid, @fixed).runes
    end

    test "conservation: runes installed plus runes in the bags stay constant through installs and recoveries",
         %{c: c, cid: cid} do
      give(cid, @gear, 1, engraved([4, 2, 7], [0, 0, 0]))
      for r <- [@fire_crit, @water, @fusion_rune], do: give(cid, r)
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 1_000_000)
      guid = stored(cid, @gear).id

      total = fn ->
        Enum.sum(for r <- [@fire_crit, @water, @fusion_rune], do: count(cid, r)) +
          length(Enum.reject(stored(cid, @gear).runes["installed"], &(&1 == 0)))
      end

      assert total.() == 3

      {:ok, _, _} =
        Runecrafting.install(ctx(c), %{
          item_guid: guid,
          rune_item_ids: [@fire_crit, @water, @fusion_rune]
        })

      assert total.() == 3

      {:ok, _, _} =
        Runecrafting.clear(ctx(c), %{
          item_guid: guid,
          slot_index: 1,
          recover: true,
          use_group_currency: false
        })

      assert total.() == 3

      {:ok, _, _} =
        Runecrafting.clear(ctx(c), %{
          item_guid: guid,
          slot_index: 0,
          recover: false,
          use_group_currency: false
        })

      assert total.() == 2
    end

    test "an equipped item reports it so the character's properties are refreshed", %{
      c: c,
      cid: cid
    } do
      give(cid, @gear, 1, engraved([4, 2, 7], [0, 0, 0]))
      give(cid, @fire_crit)
      item = stored(cid, @gear)
      {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, 1)

      assert {:ok, _, true} =
               Runecrafting.install(ctx(c), %{
                 item_guid: item.id,
                 rune_item_ids: [@fire_crit, 0, 0]
               })
    end
  end

  describe "stats" do
    test "installed runes give their properties to the item that is equipped" do
      bare = ItemProperties.sum([%{item_id: @gear, circuit: nil, runes: nil}])

      engraved =
        ItemProperties.sum([
          %{
            item_id: @gear,
            circuit: nil,
            runes: %{"slots" => [4, 4, 7], "installed" => [@fire_crit, @fire_reflect, 0]}
          }
        ])

      crit = ItemProperties.properties(@fire_crit)
      assert map_size(crit) > 0

      for {property, value} <- crit do
        assert_in_delta Map.get(engraved, property, 0.0) - Map.get(bare, property, 0.0),
                        value,
                        1.0e-6
      end

      # the unengraved forms give the same as before
      assert ItemProperties.sum([@gear]) == bare
    end
  end

  describe "the item message" do
    test "gear with default slots sends their types; fixed sockets send theirs too" do
      f = NetworkItem.rune_fields(%{id: 5, item_id: @gear})
      assert length(f.glyphs) == 2
      assert f.random_glyph_data != 0
      assert NetworkItem.rune_fields(%{id: 5, item_id: @gear}) == f

      fixed =
        NetworkItem.rune_fields(%{
          id: 6,
          item_id: @fixed,
          runes: %{"slots" => [6, 5, 7], "installed" => [@life, 0, 0]}
        })

      # Life 6, Logic 5, Fusion 7 from bit 7 (production report 4: a fixed Life socket sent 0 listed no rune).
      assert fixed == %{
               random_glyph_data: Bitwise.bsl(6, 7) + Bitwise.bsl(5, 10) + Bitwise.bsl(7, 13),
               glyphs: [@life, 0, 0]
             }

      # The Rune Rundown shoulders (one fixed Life socket), never engraved: their default slots.
      assert %{random_glyph_data: rgd} = NetworkItem.rune_fields(%{id: 8, item_id: 84_804})
      assert rgd == Bitwise.bsl(6, 7)
      assert NetworkItem.rune_fields(%{id: 7, item_id: 14_426}) == %{}
    end
  end

  describe "making a rune" do
    test "a runecrafting schematic is an auto-craft at a station" do
      {_account, character} = account_with_character()
      cid = character.id
      c = %{id: cid, name: character.name, level: 50}
      Tradeskills.enter_world(cid, 50)

      # 4373: Divine Furor Rune: Strikethrough (83545) from 24 Sign of Air, 12 Divine Rune Fragment, 1 Divine Set Focus
      for {item, n} <- [{78_092, 24}, {78_103, 12}, {78_119, 1}] do
        {satchel, _, _} =
          BezgelorWorld.SupplySatchel.add(BezgelorWorld.SupplySatchel.load(cid), item, n)

        BezgelorDb.Tradeskills.put_satchel(cid, satchel)
      end

      ctx = %{character: c, session: %{}, station_check: fn _, _, _ -> true end}

      assert {:ok, packets} =
               Crafting.auto_craft(ctx, %{schematic_id: 4373, station_unit_id: 1, count: 1})

      assert Enum.any?(packets, &match?(%P.ServerCraftingFinish{pass: true, item_id: 83_545}, &1))
      assert count(cid, 83_545) == 1
      assert BezgelorWorld.SupplySatchel.count(BezgelorWorld.SupplySatchel.load(cid), 78_092) == 0
    end

    # Reports 2463 and 2462: the bar filled, the server refused (missing materials) and sent nothing,
    # so the client's craft never ended and could be neither completed nor abandoned. A refused rune
    # craft ends it with ServerCraftingFinish (pass false), as a refused completion does; nothing is taken.
    test "a rune craft refused for missing materials ends the client's craft" do
      {_account, character} = account_with_character()
      cid = character.id
      c = %{id: cid, name: character.name, level: 50}
      Tradeskills.enter_world(cid, 50)
      ctx = %{character: c, session: %{}, station_check: fn _, _, _ -> true end}
      message = %{spellcast_id: 1, station_unit_id: 1, schematic_id: 3526, count: 1}

      assert {:ok, [%P.ServerCraftingFinish{pass: false, schematic_id: 3526}]} =
               BezgelorWorld.Handler.TradeskillHandler.run(ctx, :client_crafting_craft_item_auto_craft, message)

      assert count(cid, 78_250) == 0
    end

    # Lesser Life Rune: Health (3526): 2 x 78093 and 1 x 78096, both satchel materials; made from the satchel.
    test "Lesser Life Rune: Health is made from its two satchel materials" do
      {_account, character} = account_with_character()
      cid = character.id
      c = %{id: cid, name: character.name, level: 50}
      Tradeskills.enter_world(cid, 50)
      ctx = %{character: c, session: %{}, station_check: fn _, _, _ -> true end}

      {satchel, _, _} = BezgelorWorld.SupplySatchel.add(BezgelorWorld.SupplySatchel.load(cid), 78_093, 2)
      {satchel, _, _} = BezgelorWorld.SupplySatchel.add(satchel, 78_096, 1)
      BezgelorDb.Tradeskills.put_satchel(cid, satchel)

      message = %{spellcast_id: 1, station_unit_id: 1, schematic_id: 3526, count: 1}

      assert {:ok, packets} = BezgelorWorld.Handler.TradeskillHandler.run(ctx, :client_crafting_craft_item_auto_craft, message)
      assert Enum.any?(packets, &match?(%P.ServerCraftingFinish{pass: true, item_id: 78_250}, &1))
      assert count(cid, 78_250) == 1
      assert BezgelorWorld.SupplySatchel.count(BezgelorWorld.SupplySatchel.load(cid), 78_093) == 0
      assert BezgelorWorld.SupplySatchel.count(BezgelorWorld.SupplySatchel.load(cid), 78_096) == 0
    end

    # The client names its engraving station's unit when it makes a rune (reports #377, #659, #1261:
    # the bar reached 100 % at a Runecrafting Station and the server refused for no station).
    test "a Runecrafting Station serves rune schematics; it is no station for other tradeskills" do
      rune = BezgelorData.Tradeskills.schematic(3523)
      weapon = BezgelorData.Tradeskills.schematic(5599)
      assert rune.tradeSkillId == BezgelorData.Tradeskills.id(:runecrafting)

      # 49962 the Runecrafting Station of the cities and hubs (Woodhaven, Thayd, Illium),
      # 63333 the Dorian one, 71681 the personal one
      for station <- [49_962, 63_333, 71_681] do
        assert Crafting.station_serves?(station, rune), "station #{station}"
        refute Crafting.station_serves?(station, weapon), "station #{station}"
      end

      # A crafting station (21793, every tradeskill) still serves both; a creature that is no station neither
      assert Crafting.station_serves?(21_793, rune)
      assert Crafting.station_serves?(21_793, weapon)
      refute Crafting.station_serves?(32_275, rune)
      refute Crafting.station_serves?(nil, rune)
    end
  end
end
