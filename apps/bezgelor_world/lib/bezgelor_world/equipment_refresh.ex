defmodule BezgelorWorld.EquipmentRefresh do
  @moduledoc """
  What a zone instance does when a player's equipment changes (NexusForever
  `Inventory.AddItem`/`RemoveItem` -> `ApplyProperties`/`RemoveProperties`
  and `Player.AddVisual`/`RemoveVisual`):

    * recompute the player's properties (base + equipped items) and default
      attack spell (which depends on the primary weapon) in its player info;
    * send ServerEntityVisualUpdate with the player's complete visual set to
      everyone in the zone, the player included (NexusForever emits it to the
      entity and every player who sees it on the next world update).

  NexusForever also emits ServerEntityPropertiesUpdate for the changed
  properties; that isn't sent yet because the player's entity is created with
  only BaseHealth (see docs/research/2026-10-10-inventory.md).
  """

  alias BezgelorProtocol.{Connection, Holomark, PacketWriter}

  alias BezgelorProtocol.Packets.World.{
    ServerEntityBoneUpdate,
    ServerEntityCreate,
    ServerEntityVisualUpdate
  }

  alias BezgelorWorld.Spell.{DefaultAttack, PlayerProperties}

  require Logger

  @doc "Refresh player `guid` in a zone instance state; returns the new state."
  @spec refresh(map(), non_neg_integer()) :: map()
  def refresh(state, guid) do
    case Map.get(state.player_info, guid) do
      nil ->
        state

      info ->
        character = info.character
        BezgelorDb.WornCache.invalidate(Map.get(character, :id))
        equipped = PlayerProperties.equipped_items(character)

        info = %{
          info
          | properties:
              PlayerProperties.for_character(
                character,
                equipped,
                BezgelorWorld.LevelScaling.level(info)
              ),
            default_attack: DefaultAttack.spell4_id(character, equipped)
        }

        broadcast_visuals(state, guid, character)
        state = put_in(state.player_info[guid], info)
        sync_set_spells(state, guid, equipped)
    end
  end

  @doc """
  Put on player `guid` the spells its rune set bonuses and its items' done
  imbuements (`BezgelorWorld.Imbuements.spells/2`) grant and take off the ones
  they no longer do, as lasting passives (`{:spec_auras, ...}`); the
  granted list is kept in its player info (`:set_spells`). `equipped` is read
  from the database unless given.
  """
  @spec sync_set_spells(map(), non_neg_integer(), [map()] | nil, {reference(), map()} | nil) :: map()
  def sync_set_spells(state, guid, equipped \\ nil, entry \\ nil) do
    case Map.get(state.player_info, guid) do
      nil ->
        state

      # A dead player casts nothing: nothing is recorded, so the wake, the next change or the next entry grants it.
      %{ghost: %{}} ->
        state

      info ->
        worn =
          (equipped || PlayerProperties.equipped_items(info.character))
          |> Enum.reject(&BezgelorWorld.Durability.broken?/1)

        # (the item specials' tooltips all end with "Disabled while in PvP instances")
        imbued =
          if BezgelorWorld.Instances.Rules.kind(state[:zone_id]) in [:pvp, :warplot],
            do: [],
            else: Enum.flat_map(worn, &BezgelorWorld.Imbuements.spells(&1.item_id, Map.get(&1, :imbuement_progress)))

        spells = Enum.uniq(BezgelorWorld.ItemProperties.set_spells(worn) ++ imbued)
        had = Map.get(info, :set_spells, [])

        if spells != had do
          remove = had -- spells
          cast = spells -- had

          message =
            if entry,
              do: {:spec_auras, guid, remove, cast, entry},
              else: {:spec_auras, guid, remove, cast}

          send(self(), message)
        end
        put_in(state.player_info[guid], Map.put(info, :set_spells, spells))
    end
  end

  @doc """
  Show a player's complete visuals to the zone again (a costume was saved, worn
  or taken off: what `BezgelorDb.WornCache` holds is dropped and read again).
  Returns the state unchanged.
  """
  @spec refresh_visuals(map(), non_neg_integer()) :: map()
  def refresh_visuals(state, guid) do
    case Map.get(state.player_info, guid) do
      nil ->
        state

      info ->
        BezgelorDb.WornCache.invalidate(Map.get(info.character, :id))
        tap(state, &broadcast_visuals(&1, guid, info.character))
    end
  end

  @doc """
  A player chose where its guild's holomark is shown (`flags`, the holomark bits of the character flags):
  its player info takes them and the zone sees its visuals. Returns the new state.
  """
  @spec set_holomark(map(), non_neg_integer(), non_neg_integer()) :: map()
  def set_holomark(state, guid, flags) do
    case Map.get(state.player_info, guid) do
      nil ->
        state

      info ->
        others =
          Bitwise.band(Map.get(info.character, :flags) || 0, Bitwise.bnot(Holomark.flag_mask()))

        character = Map.put(info.character, :flags, Bitwise.bor(others, flags))
        broadcast_visuals(state, guid, character)
        put_in(state.player_info[guid], %{info | character: character})
    end
  end

  @doc """
  A player's new look from a stylist (`BezgelorWorld.Appearance.Stylist`): its player info
  takes the stored character's race, sex and appearance, and everyone in the zone, the
  player included, is sent its visuals (ServerEntityVisualUpdate, with race and sex) and
  bones (ServerEntityBoneUpdate). Returns the new state.
  """
  @spec appearance_changed(map(), non_neg_integer(), map()) :: map()
  def appearance_changed(state, guid, stored) do
    case Map.get(state.player_info, guid) do
      nil ->
        state

      info ->
        character =
          Map.merge(info.character, %{
            race: stored.race,
            sex: stored.sex,
            appearance: stored.appearance
          })

        state = put_in(state.player_info[guid], %{info | character: character})
        broadcast_visuals(state, guid, character)
        broadcast_bones(state, guid, stored.appearance.bones || [])
        # The who list and friends list (Presence) and the group (on its next zone change) read
        # race and sex from the online record.
        if is_integer(Map.get(stored, :id)),
          do: BezgelorWorld.Social.Presence.update(stored.id, race: stored.race, sex: stored.sex)

        state
    end
  end

  @doc "ServerEntityVisualUpdate for a player entity."
  @spec visual_update(non_neg_integer(), map()) :: ServerEntityVisualUpdate.t()
  def visual_update(guid, character) do
    %ServerEntityVisualUpdate{
      unit_id: guid,
      race: character.race || 0,
      sex: character.sex || 0,
      item_visuals: ServerEntityCreate.player_visuals(character, default_gear: false)
    }
  end

  defp broadcast_bones(state, guid, bones) do
    {:ok, writer} =
      ServerEntityBoneUpdate.write(
        %ServerEntityBoneUpdate{unit_id: guid, bones: bones},
        PacketWriter.new()
      )

    payload = PacketWriter.to_binary(writer)

    Enum.each(state.player_info, fn {_guid, other} ->
      Connection.send_packet(other.connection, :server_entity_bone_update, payload)
    end)
  rescue
    error ->
      Logger.warning("Could not send bone update for #{guid}: #{Exception.message(error)}")
  end

  @doc """
  `visual_update/2` for the player as the zone has it: a rider's hoverboard and its flair are the pilot's item
  visuals (`Zone.Mounts.pilot_visuals/1`), part of the complete visual set while it rides, so a
  refresh (a gear change, a costume, a new look) does not take the board away. A Disguise the player is
  under is its creature and display (`Zone.DisguiseAuras`), so a refresh does not undo it either.
  """
  @spec visual_update(map(), non_neg_integer(), map()) :: ServerEntityVisualUpdate.t()
  def visual_update(state, guid, character) do
    update = visual_update(guid, character)
    info = get_in(state, [:player_info, guid])
    # (a DisguiseOutfit the player wears stays over the gear: Zone.OutfitAuras)
    update = %{update | item_visuals: BezgelorWorld.Zone.OutfitAuras.overlay(update.item_visuals, info)}
    # (a Disguise the player is under is its look: Zone.DisguiseAuras)
    update = BezgelorWorld.Zone.DisguiseAuras.dress(update, info)

    riding = BezgelorWorld.Zone.Mounts.pilot_visuals(get_in(state, [:player_info, guid, :mount]))
    %{update | item_visuals: update.item_visuals ++ riding}
  end

  defp broadcast_visuals(state, guid, character) do
    {:ok, writer} =
      ServerEntityVisualUpdate.write(visual_update(state, guid, character), PacketWriter.new())

    payload = PacketWriter.to_binary(writer)

    Enum.each(state.player_info, fn {_guid, other} ->
      Connection.send_packet(other.connection, :server_entity_visual_update, payload)
    end)
  rescue
    error ->
      Logger.warning("Could not send visual update for #{guid}: #{Exception.message(error)}")
  end
end
