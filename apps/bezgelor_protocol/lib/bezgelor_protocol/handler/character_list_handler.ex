defmodule BezgelorProtocol.Handler.CharacterListHandler do
  @moduledoc """
  Handler for ClientCharacterList packets on the world server.

  This handler is called when the client requests the character list
  after connecting to the world server.

  ## Response Packets

  Sends the following packets in order:
  1. ServerAccountCurrencySet (currencies like NCoins)
  2. ServerGenericUnlockAccountList (account-wide unlocks)
  3. ServerAccountEntitlements
  4. ServerAccountTier
  5. ServerMaxCharacterLevelAchieved
  6. ServerPendingAccountItemsAdd (only when the account has pending items)
  7. ServerCharacterList

  The pending items are sent here because this is where the client can claim them: it
  draws the account's pending list at character select, and names a row by its transaction
  id when it claims one (`ClientPendingAccountItemClaim`). Nothing is claimed, credited or
  deleted here; the list is read and sent as it is, the 100 oldest items at most (the next ones
  follow at a later character list, when some of these are claimed).

  This matches NexusForever's CharacterListManager. ServerPremiumRewards
  (ServerRewardPropertySet) is not sent here: NexusForever sends it after the
  player is added to the map, and the client rejects it at character select
  ("Unhandled network message ... #2348").
  """

  @behaviour BezgelorProtocol.Handler

  @compile {:no_warn_undefined,
            [
              BezgelorWorld.Account.Currencies,
              BezgelorWorld.Account.GiveBack,
              BezgelorWorld.Account.Unlocks
            ]}

  alias BezgelorProtocol.Packets.World.{
    ClientCharacterList,
    ServerAccountCurrencySet,
    ServerGenericUnlockAccountList,
    ServerAccountEntitlements,
    ServerAccountTier,
    ServerMaxCharacterLevelAchieved,
    ServerCharacterList,
    ServerPendingAccountItemsAdd,
    PendingAccountItem
  }

  alias BezgelorProtocol.{Appearance, PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerCharacterList.ItemVisual
  alias BezgelorDb.{Authorization, Characters, Inventory}

  require Logger

  # RewardProperty CharacterSlots: the base every account has (RewardPropertyPremiumModifier row 117)
  @base_slots 2
  # Entitlement 12's maxCount when the client table is not loaded
  @default_slot_entitlement_max 12
  @slot_entitlement 12
  # Entitlement.tbl ids the creation screen requires for two race and class combinations
  # (CharacterCreation.tbl entitlementIdRequired: Chua Warrior 61, Aurin Engineer 62). Without
  # the entitlement the client shows the yellow 'must be purchased first' banner on the class.
  @combination_entitlements [61, 62]
  # The most pending items one character list sends.
  @pending_items 100

  @doc """
  The entitlements a Signature account holds beyond its slots: the race and class combinations
  that the creation screen otherwise offers only for purchase. A free account holds none.
  """
  @spec combination_entitlements(boolean()) :: %{non_neg_integer() => pos_integer()}
  def combination_entitlements(true), do: Map.new(@combination_entitlements, &{&1, 1})
  def combination_entitlements(false), do: %{}

  @doc """
  The total character slots a tier gives. The client's character select shows
  'Unlock additional character slots' while the most the tier can reach is above the
  account's slots (CharacterSelect.lua `bCanGetNewSlot`), so a Signature account gets
  that maximum and the button goes away.

  How the client counts (WildStar64.exe, decompiled): `GetStaticRewardPropertyForTier`
  (0x1404e7650) reads one of two per-tier maps built from RewardPropertyPremiumModifier
  (0x140436310, 0x1403aaba0). The maximum (`bBase` false) adds every row, a row tied to an
  entitlement counting as that entitlement's maxCount: row 117 (2) plus row 118
  (Entitlement 12, maxCount 12) is 14. The base (`bBase` true) leaves entitlement rows
  out: 2. Both rows have flag 1, which copies them to every higher tier (0x140436700),
  so tier 0 and tier 1 give the same 2 and 14. The Lua then shows
  2 + the account's BaseCharacterSlots count as the account's slots.
  """
  @spec character_slots(boolean()) :: pos_integer()
  def character_slots(true), do: @base_slots + slot_entitlement_max()
  def character_slots(false), do: @base_slots

  @doc """
  The account entitlements sent at character select (ServerAccountEntitlements): the
  stored ones, with what the tier gives as a floor. A stored count below the tier's
  (a BaseCharacterSlots grant to a Signature account) never takes slots away.
  """
  @spec account_entitlements(integer(), boolean()) :: %{non_neg_integer() => non_neg_integer()}
  def account_entitlements(account_id, has_signature) do
    account_id
    |> BezgelorDb.Entitlements.list_account()
    |> Map.merge(tier_entitlements(has_signature), fn _id, stored, tier -> max(stored, tier) end)
  end

  @doc "What the tier alone gives an account, without a stored count."
  @spec tier_entitlements(boolean()) :: %{non_neg_integer() => non_neg_integer()}
  def tier_entitlements(has_signature) do
    %{
      # BaseCharacterSlots: the client adds this to the base 2.
      @slot_entitlement => character_slots(has_signature) - @base_slots,
      # EconomyParticipation (15): the commodity exchange, auction house and CREDD refuse a
      # guest account without it (Lua `MarketplaceCommodity`); every account here is a full one.
      15 => 1
    }
    |> Map.merge(combination_entitlements(has_signature))
  end

  @doc """
  The character slots an account has, as the client counts them: the base 2 plus the
  BaseCharacterSlots count it is sent. Character creation refuses a character beyond them
  (CreateFailed_AccountFull), so the server and the client's 'Create' button agree.
  """
  @spec account_slots(integer()) :: pos_integer()
  def account_slots(account_id) do
    has_signature = Authorization.has_permission?(account_id, "account.signature")
    @base_slots + Map.get(account_entitlements(account_id, has_signature), @slot_entitlement, 0)
  end

  # The pending items message, or nothing when the account has none.
  defp pending_items_packet(account_id) do
    case BezgelorDb.AccountItems.pending(account_id, limit: @pending_items) do
      [] ->
        []

      pending ->
        [
          {:server_pending_account_items_add,
           encode_packet(%ServerPendingAccountItemsAdd{
             items: Enum.map(pending, &PendingAccountItem.from_row/1)
           })}
        ]
    end
  end

  defp slot_entitlement_max do
    case BezgelorData.Store.get_entitlement(@slot_entitlement) do
      {:ok, %{maxCount: max}} when is_integer(max) and max > 0 -> max
      _ -> @default_slot_entitlement_max
    end
  end

  @impl true
  def handle(payload, state) do
    reader = PacketReader.new(payload)

    {:ok, _packet, _reader} = ClientCharacterList.read(reader)
    send_character_list(state)
  end

  defp send_character_list(state) do
    # Get account_id from session data (set by WorldAuthHandler)
    account_id = get_in(state.session_data, [:account_id])
    realm_id = BezgelorCore.Realm.id()

    if is_nil(account_id) do
      Logger.warning("CharacterListHandler: No account_id in session")
      {:error, :not_authenticated}
    else
      # Filter characters to only show those on the current realm
      # A look stored with a value its race and sex cannot pick, or drawn otherwise than its
      # values are, is repaired first (BezgelorProtocol.Customization.repair_all/1, one index
      # per race, sex and faction for the list), so the list and the world show the body the
      # client draws for it.
      characters =
        account_id
        |> Characters.list_characters(realm_id)
        |> BezgelorProtocol.Customization.repair_all()

      # Calculate max level achieved across all characters
      # Always report at least level 50 to unlock all character creation options
      # (Veteran requires level 3+, Level50 start requires level 50)
      actual_max =
        characters
        |> Enum.map(& &1.level)
        |> Enum.max(fn -> 1 end)

      max_level = max(actual_max, 50)

      # Determine account tier based on signature permission
      has_signature = Authorization.has_permission?(account_id, "account.signature")
      account_tier = if has_signature, do: 1, else: 0

      # Once per account: the Multi-Claim account items an older version deleted.
      BezgelorWorld.Account.GiveBack.once(account_id)

      # Build all the pre-character-list packets
      # The account layer (BezgelorWorld.Account): currency balances and the
      # unlocked dyes. NexusForever CharacterListManager sends them here.
      currency_set = BezgelorWorld.Account.Currencies.list_packet(account_id)
      unlock_list = BezgelorWorld.Account.Unlocks.list_packet(account_id)

      # The stored entitlements (BezgelorDb.Entitlements) with the tier's as a floor: the
      # BaseCharacterSlots count (EntitlementType 12) is what the client adds to the base 2.
      account_entitlements = account_entitlements(account_id, has_signature)
      total_slots = @base_slots + Map.get(account_entitlements, @slot_entitlement, 0)
      remaining_slots = max(0, total_slots - length(characters))

      entitlements = %ServerAccountEntitlements{
        entitlements:
          account_entitlements
          |> Enum.sort()
          |> Enum.map(fn {id, count} -> %ServerAccountEntitlements.Entitlement{type: id, count: count} end)
      }

      tier = %ServerAccountTier{tier: account_tier}
      max_level_packet = %ServerMaxCharacterLevelAchieved{level: max_level}

      # The pending items the client may claim at the selection screen. Sent only when there are
      # some: the client clears its list when the message arrives, so an empty one would say the
      # same thing as no message, and an account with none gets none.
      pending_packet = pending_items_packet(account_id)

      # Build gear visuals for each character, with its worn costume over them
      # (NexusForever CharacterListManager), and the costume's visibility mask.
      gear_by_character =
        characters
        |> Enum.map(fn char -> {char.id, get_gear_visuals(char.id, char.class)} end)
        |> Map.new()

      costume_by_character = Map.new(characters, &{&1.id, Appearance.worn_costume(&1.id)})

      # The creation rows the client may offer (its IsCharacterCreationStartAllowed
      # checks this set): every enabled CharacterCreation row (CreationStart).
      enabled_ids = BezgelorProtocol.CreationStart.enabled_ids()

      character_list =
        characters
        |> ServerCharacterList.from_characters(remaining_slots, %{gear: gear_by_character, costumes: costume_by_character})
        |> Map.put(:enabled_character_creation_ids, enabled_ids)

      log_sent(account_id, account_tier, total_slots, length(characters), account_entitlements, enabled_ids)

      # Send all packets as encrypted world packets
      responses =
        [
          {:server_account_currency_set, encode_packet(currency_set)},
          {:server_generic_unlock_account_list, encode_packet(unlock_list)},
          {:server_account_entitlements, encode_packet(entitlements)},
          {:server_account_tier, encode_packet(tier)},
          {:server_max_character_level_achieved, encode_packet(max_level_packet)}
        ] ++
          pending_packet ++
          [{:server_character_list, encode_packet(character_list)}]

      {:reply_multi_world_encrypted, responses, state}
    end
  end

  # One line per character list: what decides the client's slot count, its 'Unlock
  # additional character slots' button (shown while 14 > slots) and the classes its
  # creation screen offers on the Novice start.
  defp log_sent(account_id, tier, slots, characters, entitlements, enabled_ids) do
    offered = BezgelorProtocol.CreationStart.offered(enabled_ids, entitlements)

    Logger.info(
      "[CharacterList] account #{account_id}: tier #{tier}, slots #{slots} " <>
        "(base #{@base_slots} + BaseCharacterSlots #{Map.get(entitlements, @slot_entitlement, 0)}, " <>
        "client maximum #{character_slots(true)}), characters #{characters}, " <>
        "entitlements #{inspect(entitlements |> Enum.sort())}, " <>
        "enabled creation ids #{length(enabled_ids)}, novice classes #{inspect(offered.classes)}, " <>
        "held back #{inspect(offered.blocked)}"
    )
  end

  defp encode_packet(%ServerAccountCurrencySet{} = packet) do
    writer = PacketWriter.new()
    {:ok, writer} = ServerAccountCurrencySet.write(packet, writer)
    PacketWriter.to_binary(writer)
  end

  defp encode_packet(%ServerGenericUnlockAccountList{} = packet) do
    writer = PacketWriter.new()
    {:ok, writer} = ServerGenericUnlockAccountList.write(packet, writer)
    PacketWriter.to_binary(writer)
  end

  defp encode_packet(%ServerAccountEntitlements{} = packet) do
    writer = PacketWriter.new()
    {:ok, writer} = ServerAccountEntitlements.write(packet, writer)
    PacketWriter.to_binary(writer)
  end

  defp encode_packet(%ServerAccountTier{} = packet) do
    writer = PacketWriter.new()
    {:ok, writer} = ServerAccountTier.write(packet, writer)
    PacketWriter.to_binary(writer)
  end

  defp encode_packet(%ServerMaxCharacterLevelAchieved{} = packet) do
    writer = PacketWriter.new()
    {:ok, writer} = ServerMaxCharacterLevelAchieved.write(packet, writer)
    PacketWriter.to_binary(writer)
  end

  defp encode_packet(%ServerPendingAccountItemsAdd{} = packet) do
    writer = PacketWriter.new()
    {:ok, writer} = ServerPendingAccountItemsAdd.write(packet, writer)
    PacketWriter.to_binary(writer)
  end

  defp encode_packet(%ServerCharacterList{} = packet) do
    writer = PacketWriter.new()
    {:ok, writer} = ServerCharacterList.write(packet, writer)
    PacketWriter.to_binary(writer)
  end

  # Get gear visuals for a character from their equipped inventory items
  # Falls back to class default visuals if inventory items have no display_id
  defp get_gear_visuals(character_id, class_id) do
    character_id
    |> plain_gear_visuals(class_id)
    |> apply_worn_costume(character_id)
  end

  # The worn costume lies over the gear (BezgelorProtocol.Appearance). In this message the client
  # takes a dye as it is, without the colour set behind it, so a partly dyed piece is filled in here.
  defp apply_worn_costume(visuals, character_id) do
    visuals
    |> Enum.map(&{&1.slot, &1.display_id, &1.colour_set_id, &1.dye_data})
    |> Appearance.apply_costume(Appearance.worn_costume(character_id))
    |> Enum.map(fn {slot, display_id, colour_set_id, dye_data} ->
      %ItemVisual{
        slot: slot,
        display_id: display_id,
        colour_set_id: colour_set_id,
        dye_data: Appearance.fill_dye(dye_data, colour_set_id)
      }
    end)
  end

  defp plain_gear_visuals(character_id, class_id) do
    # Get all equipped items for this character
    equipped_items = Inventory.get_items(character_id, :equipped)

    # Visible equipped items, keyed by the item's ItemSlot
    gear_from_inventory =
      equipped_items
      |> BezgelorProtocol.EquippedSlot.coloured_visuals()
      |> Enum.map(fn {slot, display_id, colour_set_id, dye_data} ->
        %ItemVisual{
          slot: slot,
          display_id: display_id,
          colour_set_id: colour_set_id,
          dye_data: dye_data
        }
      end)

    # If we have gear with display_ids, use that; otherwise fall back to class defaults
    if Enum.any?(gear_from_inventory) do
      gear_from_inventory
    else
      # Get default gear visuals based on class
      BezgelorData.Store.get_class_gear_visuals(class_id)
      |> Enum.map(fn %{slot: slot, display_id: display_id} ->
        %ItemVisual{
          slot: slot,
          display_id: display_id,
          colour_set_id: 0,
          dye_data: 0
        }
      end)
    end
  end
end
