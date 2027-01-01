defmodule BezgelorWorld.Account.Login do
  @moduledoc """
  What the account layer, costumes and pet customisation tell the client when
  the player is added to a map (`BezgelorProtocol.MapEntry`, NexusForever
  `Player.SendPacketsAfterAddToMap`), in NexusForever's order:

    * **before ServerPlayerCreate:** the costume list and the unlocked costume
      items (`CostumeManager`, `Account.CostumeManager`);
    * **after it:** the pet flair and customisations (`PetCustomisationManager`),
      the account currencies (`Account.CurrencyManager.SendInitialPackets`), the
      reward properties (`RewardPropertyManager`) and, ours, the account
      inventory and pending items, the reward tracks and the daily login update
      (`BezgelorWorld.Rewards.Login`).

  ServerPlayerCreate itself carries the active costume index and the
  character's entitlements (`character_entitlements/1`).
  """

  alias BezgelorDb.{Costumes, PetCustomisations}

  alias BezgelorProtocol.Packets.World.{
    ServerCostumeItemList,
    ServerCostumeList,
    ServerPetCustomisationList
  }

  alias BezgelorWorld.Account.{Currencies, Entitlements, Items, Rewards, Tier}
  alias BezgelorWorld.Bank

  @doc "Packets sent just before ServerPlayerCreate."
  @spec before_player_create(map()) :: [struct()]
  def before_player_create(character) do
    [
      %ServerCostumeList{costumes: Costumes.list(character.id)},
      %ServerCostumeItemList{item2_ids: Costumes.unlocked_items(character.account_id)}
    ]
  end

  @doc "Packets sent after ServerPlayerCreate (and the title and ability packets)."
  @spec after_player_create(map()) :: [struct()]
  def after_player_create(character) do
    ctx = %{account_id: character.account_id, character_id: character.id}

    [pet_customisation_list(character)] ++
      Currencies.initial_packets(character.account_id) ++
      BezgelorWorld.Account.OmniBits.weekly_packets(character.account_id) ++
      [Rewards.packet(Tier.of(character.account_id), Entitlements.counts(ctx))] ++
      Items.initial_packets(character.account_id) ++
      BezgelorWorld.Rewards.Login.packets(character) ++
      # Group loot still tradable: the client forgets the list with the item.
      BezgelorWorld.Trade.GroupWindow.packets(character.id)
  end

  @doc "The Elder Points ServerPlayerCreate starts the client with (`BezgelorWorld.ElderPoints.login/1`)."
  @spec elder_points(integer()) :: map()
  def elder_points(character_id), do: BezgelorWorld.ElderPoints.login(character_id)

  # The character entitlements that make a character a full (not trial) one. Entitlement.tbl marks
  # them character scope and disabled (flags 3), so nothing grants them but the server. The client
  # (WildStar64.exe 0x1403d2140) counts an entitlement as the account's plus the character's, and
  # falls back to its free-trial limits when the count is 0:
  #   * BaseCharacterProgressionCaps (10): the level cap it reports is GameFormula 1098 (20)
  #     instead of 145 (50) (0x140705830, 0x1406f0a40);
  #   * BaseCurrencyCaps (14): the Credits cap is GameFormula 1115 (500000 copper, 50 gold) and
  #     currency 2's 1116 (5000), and every wallet update at or above it prints the "can't earn
  #     more" loot warning (0x1403b59f0, 0x1403b5730).
  @full_character_entitlements %{10 => 1, 14 => 1}

  @doc """
  The character's entitlement counts, `[{id, count}]`, for ServerPlayerCreate: the stored ones,
  with the full character entitlements (`@full_character_entitlements`) as a floor.
  """
  @spec character_entitlements(integer()) :: [{integer(), non_neg_integer()}]
  def character_entitlements(character_id) do
    character_id
    |> BezgelorDb.Entitlements.list_character()
    |> put_bank_slots(character_id)
    |> Map.merge(@full_character_entitlements, fn _id, stored, full -> max(stored, full) end)
    |> Enum.sort()
  end

  # The client is told one count of bank slots for the character: those from the store and those
  # it bought with credits.
  defp put_bank_slots(counts, character_id) do
    case Bank.Slots.client_count(character_id) do
      count when count > 0 -> Map.put(counts, Bank.entitlement(), count)
      _ -> counts
    end
  end

  @doc "ServerPetCustomisationList for a character."
  @spec pet_customisation_list(map()) :: ServerPetCustomisationList.t()
  def pet_customisation_list(character) do
    flairs = PetCustomisations.flairs(character.id)

    %ServerPetCustomisationList{
      unlocked_bits: BezgelorWorld.Appearance.Pets.unlock_bits(flairs),
      customisations: PetCustomisations.customisations(character.id)
    }
  end
end
