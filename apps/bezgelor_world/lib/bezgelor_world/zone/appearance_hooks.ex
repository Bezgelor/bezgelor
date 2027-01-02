defmodule BezgelorWorld.Zone.AppearanceHooks do
  @moduledoc """
  The zone's side of dyes, pet flair and vanity pets: one-line hooks in
  `BezgelorWorld.Zone.Instance` call these functions with the zone state and
  get the state back, so the zone process holds the pet and nothing else.

    * **Spell effects** (`effect/4`), from the caster's `{:appearance_effect, ...}`:
      LearnDyeColor (unlock a dye for the account), UnlockPetFlair, UnlockVanityPet
      (the pet's spell joins the character's spells, with its ability item,
      ServerSpellUpdate and ServerUnlockVanityPet) and SummonVanityPet.
    * **Summon button** (`request/3`): the VanityPets window sends the pet's
      Spell4Base (ClientSummonVanityPet). The pet must be one the character
      knows. Asking for the pet that is already out **dismisses it**: that is
      what the window's Dismiss button sends (it summons the selected pet again;
      NexusForever has no dismissal). Otherwise the pet's spell is cast.
    * **Following** (`moved/3`), **latecomers** (`introduce/3`) and **leaving**
      (`left/3`).

  The pet lives in the owner's player info as `:vanity_pet`
  (`BezgelorWorld.Zone.VanityPets`); its creature is also told to the owner's
  connection (`{:vanity_pet, creature_id}`) so a teleport can summon it again in
  the next map.
  """

  alias BezgelorData.Store
  alias BezgelorDb.Collections
  alias BezgelorProtocol.{AbilityPackets, Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Account.{Delivery, Unlocks}
  alias BezgelorWorld.Appearance.Pets
  alias BezgelorWorld.WorldManager
  alias BezgelorWorld.Zone.{PlayerViews, Stored, VanityPets}

  require Logger

  # -- spell effects -------------------------------------------------------------------

  @doc """
  Apply an appearance spell effect to a player of the zone. What it teaches is saved by the character's writer
  (`Zone.Stored.write/4`), and the client is told after that.
  """
  @spec effect(
          map(),
          non_neg_integer(),
          atom(),
          non_neg_integer() | {non_neg_integer(), pos_integer()}
        ) :: map()
  def effect(state, guid, :learn_dye, entry_id) do
    with_player(state, guid, fn info ->
      Unlocks.unlock_behind(info.character.id, info.character.account_id, entry_id, fn {status, packets} ->
        Logger.info("[Dye] LearnDyeColor #{entry_id}: #{status}", character_id: info.character.id)
        Delivery.push(info.connection, packets)
      end)
    end)
  end

  def effect(state, guid, :unlock_pet_flair, flair_id) do
    with_player(state, guid, fn info ->
      Pets.unlock_flair_behind(info.character.id, flair_id, fn
        {:ok, packets} -> Delivery.push(info.connection, packets)
        {:error, reason} -> Logger.info("[Pet] UnlockPetFlair #{flair_id} not applied: #{reason}", character_id: info.character.id)
      end)
    end)
  end

  def effect(state, guid, :unlock_vanity_pet, spell4_id) do
    with_player(state, guid, fn info -> unlock_pet(info, spell4_id) end)
  end

  # One that lasts `ms` (Betsy's Kite) goes by itself (`follow_owners/1`), and does not come along to the next map.
  def effect(state, guid, :summon_vanity_pet, {creature_id, ms}) do
    state = summon(state, guid, creature_id, nil)

    case state.player_info[guid] do
      %{vanity_pet: %{creature_id: ^creature_id} = pet, connection: connection} ->
        send(connection, {:vanity_pet, nil})
        put_in(state.player_info[guid].vanity_pet, Map.put(pet, :until, now() + ms))

      _ ->
        state
    end
  end

  def effect(state, guid, :summon_vanity_pet, creature_id), do: summon(state, guid, creature_id, nil)

  # NexusForever HandleEffectUnlockVanityPet: AddSpell of the pet's Spell4Base (nothing
  # when it is already known), ServerUnlockVanityPet.
  defp unlock_pet(info, spell4_id) do
    character = info.character

    Stored.write("vanity pet #{spell4_id}", character.id, fn -> add_pet(character.id, spell4_id) end, fn
      {:ok, index} ->
        for {opcode, data} <- AbilityPackets.pet_unlock_packets(character, spell4_id, index),
            do: Connection.send_packet(info.connection, opcode, data)

        Logger.info("[Pet] vanity pet spell #{spell4_id} unlocked", character_id: character.id)
        Bezgelor.Events.emit(:pet_unlocked, %{character_id: character.id, spell4_id: spell4_id})

      other ->
        Logger.debug("[Pet] vanity pet #{spell4_id} not unlocked: #{inspect(other)}", character_id: character.id)
    end)
  end

  # `{:ok, index}`: its place among the character's pets.
  defp add_pet(character_id, spell4_id) do
    known = for pet <- Collections.get_character_pets(character_id), base = base_spell(pet), uniq: true, do: base
    base = base_spell(spell4_id)

    cond do
      base == nil -> :unknown_spell
      base in known -> :already_unlocked
      true -> with {:ok, _} <- Collections.unlock_character_pet(character_id, spell4_id, "spell"), do: {:ok, length(known)}
    end
  end

  defp base_spell(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, %{base_spell_id: base}} when is_integer(base) and base > 0 -> base
      _ -> nil
    end
  end

  # -- summon, dismiss ------------------------------------------------------------------

  @doc """
  ClientSummonVanityPet for a Spell4Base: `{:dismissed | :cast | :refused, state}`.
  `:cast` means the caller casts `spell4_id` (the Spell4 the character learnt, returned
  with it) as a normal spell, whose SummonVanityPet effect then calls `effect/4`.
  """
  @spec request(map(), non_neg_integer(), non_neg_integer()) ::
          {:dismissed, map()} | {{:cast, non_neg_integer()}, map()} | {:refused, map()}
  def request(state, guid, spell4_base_id) do
    case state.player_info[guid] do
      nil ->
        {:refused, state}

      %{vanity_pet: %{spell4_base_id: ^spell4_base_id}} ->
        {:dismissed, dismiss(state, guid)}

      info ->
        case learnt_spell(info.character, spell4_base_id) do
          {:ok, nil} ->
            Logger.warning("[Pet] summon of unknown vanity pet #{spell4_base_id}", character_id: info.character.id)
            {:refused, state}

          {:ok, spell4_id} ->
            if unknown_out?(info, spell4_id),
              do: {:dismissed, dismiss(state, guid)},
              else: {{:cast, spell4_id}, state}

          {:error, :unavailable} ->
            Delivery.push(info.connection, [
              ServerChat.system("You cannot summon a pet right now. Try again in a moment.")
            ])

            {:refused, state}
        end
    end
  end

  # The Spell4 a character learnt for this Spell4Base (nil: none).
  defp learnt_spell(character, base) do
    with {:ok, learnt} <- learnt(character), do: {:ok, Enum.find(learnt, &(base_spell(&1) == base))}
  end

  # The pet that is out is this spell's, and came while the pets could not be read (`base_of_summon/2`).
  defp unknown_out?(info, spell4_id) do
    case info do
      %{vanity_pet: %{spell4_base_id: nil, creature_id: creature_id}} -> summons?(spell4_id, creature_id)
      _ -> false
    end
  end

  defp learnt(character),
    do: Stored.read("vanity pets", character.id, fn -> Collections.get_character_pets(character.id) end)

  @doc "Summon a pet of `creature_id` for the player (replacing the one it has)."
  @spec summon(map(), non_neg_integer(), non_neg_integer(), non_neg_integer() | nil) :: map()
  def summon(state, guid, creature_id, spell4_base_id) do
    with %{connection: connection, character: character} = info <- state.player_info[guid],
         %{health: health} = entity when health > 0 <- state.entities[guid] do
      state = dismiss(state, guid)
      now = now()

      owner = %{
        guid: guid,
        position: entity.position,
        rotation: entity.rotation,
        faction: Map.get(character, :faction_id) || 166
      }

      # Not a creature id: the zone has no such creature, so the connection would drop the pet's movement as that of
      # a creature its client does not have (`Connection`, `stale_creature_command?/3`).
      pet_guid = WorldManager.generate_guid(:object)
      pet = VanityPets.new(owner, creature_id, spell4_base_id || base_of_summon(info, creature_id), pet_guid, now)
      deliver(state, guid, VanityPets.summon_packets(pet, now))
      send(connection, {:vanity_pet, creature_id})

      Logger.info("[Pet] vanity pet #{creature_id} summoned", character_id: character.id)
      Bezgelor.Events.emit(:pet_summoned, %{character_id: character.id, creature_id: creature_id, world_id: state.zone_id})
      put_in(state.player_info[guid].vanity_pet, pet)
    else
      _ -> state
    end
  end

  # The Spell4Base of the spell that summoned it, so asking for the same pet again can dismiss it (nil: not known).
  defp base_of_summon(info, creature_id) do
    case learnt(info.character) do
      {:ok, learnt} -> Enum.find_value(learnt, &if(summons?(&1, creature_id), do: base_spell(&1)))
      {:error, :unavailable} -> nil
    end
  end

  defp summons?(spell4_id, creature_id) do
    Enum.any?(Store.get_spell4_effects(spell4_id), fn e ->
      Map.get(e, :effectType) == 0x89 and Map.get(e, :dataBits00) == creature_id
    end)
  end

  @doc "Dismiss the player's pet, if it has one."
  @spec dismiss(map(), non_neg_integer()) :: map()
  def dismiss(state, guid) do
    case state.player_info[guid] do
      %{vanity_pet: %{} = pet, connection: connection} ->
        deliver(state, guid, VanityPets.dismiss_packets(pet))
        send(connection, {:vanity_pet, nil})
        Logger.info("[Pet] vanity pet dismissed", character_id: state.player_info[guid].character.id)
        put_in(state.player_info[guid].vanity_pet, nil)

      _ ->
        state
    end
  end

  # -- following, arrivals, departures --------------------------------------------------

  @doc "The owner moved: the pet follows (once a second)."
  @spec moved(map(), non_neg_integer(), {float(), float(), float()}) :: map()
  def moved(state, guid, position) do
    case state.player_info[guid] do
      %{vanity_pet: %{} = pet} ->
        {pet, outbound} = VanityPets.follow(pet, position, now())
        if outbound != [], do: deliver(state, guid, outbound)
        put_in(state.player_info[guid].vanity_pet, pet)

      _ ->
        state
    end
  end

  @doc """
  Once a second: the pets follow owners who stand still, too. A client sends no position while its player stands,
  so a pet that only looked when its owner moved stopped short of an owner who had stopped. One whose time is up goes.
  """
  @spec follow_owners(map()) :: map()
  def follow_owners(state) do
    now = now()

    state =
      for {guid, %{vanity_pet: %{until: until}}} <- state.player_info,
          until <= now,
          reduce: state,
          do: (state -> dismiss(state, guid))

    for {guid, %{vanity_pet: %{}}} <- state.player_info,
        %{position: position} <- [state.entities[guid]],
        reduce: state,
        do: (state -> moved(state, guid, position))
  end

  @doc """
  A player arrived: show it the pets that are out. With a view range set it got those of the players it sees
  with their owners (`Zone.Instance`, `introduce_player_to/3`).
  """
  @spec introduce(map(), pid()) :: :ok
  def introduce(state, connection) do
    now = now()

    for {_guid, %{vanity_pet: %{} = pet}} <- state.player_info,
        PlayerViews.settings() == nil,
        packet <- VanityPets.introduce(pet, now) do
      {opcode, data} = Delivery.encode(packet)
      Connection.send_packet(connection, opcode, data)
    end

    :ok
  end

  @doc "The owner left the zone: its pet goes (the owner's own client is changing world)."
  @spec left(map(), non_neg_integer(), map()) :: :ok
  def left(state, guid, %{vanity_pet: %{} = pet}) do
    for {opcode, data} <- encode_all(VanityPets.dismiss_packets(pet)),
        {other, connection} <- viewers(state, guid),
        other != guid,
        do: Connection.send_packet(connection, opcode, data)

    :ok
  end

  def left(_state, _guid, _info), do: :ok

  # -- delivery ----------------------------------------------------------------------------

  # Encode once, send to the owner and the players who have it.
  defp deliver(state, guid, outbound) do
    for {opcode, data} <- encode_all(outbound),
        {_viewer, connection} <- viewers(state, guid),
        do: Connection.send_packet(connection, opcode, data)

    :ok
  end

  # A pet is created and destroyed with its owner (`Zone.PlayerViews`), so its packets go to the owner and those who
  # have the owner; to the whole zone with the view range off.
  defp viewers(state, guid) do
    viewers =
      if PlayerViews.settings() == nil,
        do: Map.keys(state.player_info),
        else: [guid | state |> Map.get(:player_views, %{}) |> PlayerViews.seen(guid) |> MapSet.to_list()]

    for viewer <- viewers, %{connection: connection} <- [state.player_info[viewer]], do: {viewer, connection}
  end

  defp encode_all(outbound) do
    Enum.map(outbound, fn {_to, %module{} = packet} ->
      {:ok, writer} = module.write(packet, PacketWriter.new())
      {module.opcode(), PacketWriter.to_binary(writer)}
    end)
  end

  defp with_player(state, guid, fun) do
    case state.player_info[guid] do
      nil -> :ok
      info -> fun.(info)
    end

    state
  end

  defp now, do: System.monotonic_time(:millisecond)
end
