defmodule BezgelorWorld.Appearance.Pets do
  @moduledoc """
  Pet flair and naming (NexusForever `PetCustomisationManager`): the flair a
  character has unlocked (PetFlair.tbl) and what its pets wear and are called.
  The client's MountCustomization and PathScientistCustomize windows drive it.

  A customisation is per pet: `type` 0 ScanBot (the object is the path scanbot
  profile), 1 GroundMount or 2 HoverBoard (the object is the mount's Spell4 id,
  as the Lua passes `tMountData.nSpellId`), four flair slots and a name. Flair
  is chosen with ClientPetCustomisation, the name with
  ClientPathScientistSetScannerName; both are answered with ServerPetCustomisation
  (the pet's new state) or ServerPetCustomisationFailed.

  NexusForever throws on every bad request; here each is refused with the
  client's own failure reason (`PetCustomizeResult`), which the windows show.
  Differences from NexusForever, both on purpose:

    * a flair with a prerequisite (3 of 336 rows) unlocks anyway: NexusForever
      returns without unlocking, and nothing here can evaluate the prerequisite;
    * the unlock set sends only the real bit indexes (1-375): NexusForever also
      sets bit 0 for every flair with a single index.

  A ground mount's side flair (38 rows) has two unlock bits, one per side, and the client shows how many the player has.
  Like NexusForever, the server keeps a flair as unlocked or not, so one of them counts for both sides (designed): the
  world entry sends both bits, and an unlock tells the client of both at once.

  Names are 1-#{24} characters of letters, digits, spaces, apostrophes and
  hyphens (designed: NexusForever uses the text filter, which isn't ported).
  """

  alias BezgelorData.Store
  alias BezgelorDb.{Collections, PetCustomisations}

  alias BezgelorProtocol.Packets.World.{
    ServerPetCustomisation,
    ServerPetCustomisationFailed,
    ServerUnlockPetFlair
  }

  alias BezgelorProtocol.AbilityPackets
  alias BezgelorWorld.Zone.Stored

  require Logger

  @max_name 24
  @slots 4
  @types 0..2

  @doc "The unlock bit indexes (1-375) of these PetFlair ids, for ServerPetCustomisationList."
  @spec unlock_bits([integer()]) :: [non_neg_integer()]
  def unlock_bits(flair_ids) do
    for id <- flair_ids,
        {:ok, flair} <- [Store.get_pet_flair(id)],
        bit <- [flair.unlockBitIndex00, flair.unlockBitIndex01],
        bit > 0,
        do: bit
  end

  @doc "Unlock a flair. Packets: ServerUnlockPetFlair (the client fires PetFlairUnlocked)."
  @spec unlock_flair(integer(), integer()) :: {:ok, [struct()]} | {:error, :unknown_flair | :already_unlocked}
  def unlock_flair(character_id, flair_id) do
    with {:ok, _flair} <- known_flair(flair_id),
         do: flair_answer(character_id, flair_id, PetCustomisations.unlock_flair(character_id, flair_id))
  end

  @doc "`unlock_flair/2` for a zone (`Zone.Stored.write/4`): `told` gets the answer once it is saved."
  @spec unlock_flair_behind(
          integer(),
          integer(),
          ({:ok, [struct()]} | {:error, :unknown_flair | :already_unlocked} -> term())
        ) :: term()
  def unlock_flair_behind(character_id, flair_id, told) do
    case known_flair(flair_id) do
      {:ok, _flair} ->
        Stored.write(
          "pet flair #{flair_id}",
          character_id,
          fn -> PetCustomisations.unlock_flair(character_id, flair_id) end,
          &told.(flair_answer(character_id, flair_id, &1))
        )

      error ->
        told.(error)
    end
  end

  defp flair_answer(_character_id, _flair_id, :already), do: {:error, :already_unlocked}

  # The client counts the ServerUnlockPetFlair messages (WildStar64.exe 1.7.8.16042, 0x1403a8e10) and offers a ground
  # mount's side flair only with a count of two (`unlockBitIndex01`): one message for each bit the world entry sends.
  defp flair_answer(character_id, flair_id, :ok) do
    Logger.info("[Pet] flair #{flair_id} unlocked", character_id: character_id)
    :telemetry.execute([:bezgelor, :pet, :flair_unlocked], %{count: 1}, %{flair_id: flair_id})
    {:ok, for(_bit <- unlock_bits([flair_id]), do: %ServerUnlockPetFlair{pet_flair_id: flair_id})}
  end

  @doc """
  Put a flair (0: none) in one of a pet's slots (ClientPetCustomisation).
  `pet_unit_id` is only echoed in a failure.
  """
  @spec equip_flair(map(), map(), non_neg_integer()) :: [struct()]
  def equip_flair(character, request, pet_unit_id \\ 0) do
    %{type: type, object_id: object_id, slot: slot, flair_id: flair_id} = request

    with :ok <- check_type(type),
         :ok <- check_object(character, type, object_id),
         :ok <- check_slot(slot),
         :ok <- check_flair(character.id, flair_id) do
      pet = PetCustomisations.set_flair(character.id, type, object_id, slot, flair_id)
      Logger.info("[Pet] flair #{flair_id} in slot #{slot} of pet #{type}/#{object_id}", character_id: character.id)
      [%ServerPetCustomisation{pet: pet}]
    else
      {:error, reason} -> refuse(character, reason, request, pet_unit_id)
    end
  end

  @doc "Name a pet (ClientPathScientistSetScannerName)."
  @spec rename(map(), map(), non_neg_integer()) :: [struct()]
  def rename(character, %{type: type, object_id: object_id, name: name} = request, pet_unit_id \\ 0) do
    with :ok <- check_type(type),
         :ok <- check_object(character, type, object_id),
         {:ok, name} <- check_name(name) do
      pet = PetCustomisations.rename(character.id, type, object_id, name)
      Logger.info("[Pet] pet #{type}/#{object_id} named #{inspect(name)}", character_id: character.id)
      [%ServerPetCustomisation{pet: pet}]
    else
      {:error, reason} -> refuse(character, reason, Map.merge(%{slot: 0, flair_id: 0}, request), pet_unit_id)
    end
  end

  @doc "Is this a name a pet may have?"
  @spec valid_name?(String.t()) :: boolean()
  def valid_name?(name), do: match?({:ok, _}, check_name(name))

  @doc "The longest pet name."
  def max_name_length, do: @max_name

  # -- checks -------------------------------------------------------------------------

  defp check_type(type), do: if(type in @types, do: :ok, else: {:error, :pet_type_not_supported})

  # Scanbot profiles are the path's; a mount or board must be one the character knows.
  defp check_object(_character, 0, _object_id), do: :ok

  defp check_object(character, _type, object_id) do
    owned = Collections.get_character_mounts(character.id)
    bases = AbilityPackets.mount_abilities(character)

    if object_id in owned or object_id in bases,
      do: :ok,
      else: {:error, :invalid_object}
  end

  defp check_slot(slot), do: if(slot in 0..(@slots - 1)//1, do: :ok, else: {:error, :invalid_slot})

  defp check_flair(_character_id, 0), do: :ok

  defp check_flair(character_id, flair_id) do
    with {:ok, _} <- Store.get_pet_flair(flair_id) |> wrap(:invalid_flair) do
      if flair_id in PetCustomisations.flairs(character_id), do: :ok, else: {:error, :not_unlocked}
    end
  end

  defp check_name(name) when is_binary(name) do
    name = String.trim(name)

    if name != "" and String.length(name) <= @max_name and Regex.match?(~r/\A[\p{L}\p{N} '\-]+\z/u, name),
      do: {:ok, name},
      else: {:error, :invalid_name}
  end

  defp check_name(_), do: {:error, :invalid_name}

  defp known_flair(flair_id) do
    case Store.get_pet_flair(flair_id) do
      {:ok, flair} -> {:ok, flair}
      :error -> {:error, :unknown_flair}
    end
  end

  defp wrap({:ok, v}, _reason), do: {:ok, v}
  defp wrap(:error, reason), do: {:error, reason}

  defp refuse(character, reason, request, pet_unit_id) do
    Logger.warning("[Pet] customisation refused (#{reason}): #{inspect(request)}", character_id: character.id)
    :telemetry.execute([:bezgelor, :pet, :customisation_refused], %{count: 1}, %{reason: reason})

    [
      %ServerPetCustomisationFailed{
        reason: reason,
        type: Map.get(request, :type, 0),
        pet_unit_id: pet_unit_id,
        slot: Map.get(request, :slot, 0),
        flair_id: Map.get(request, :flair_id, 0)
      }
    ]
  end
end
