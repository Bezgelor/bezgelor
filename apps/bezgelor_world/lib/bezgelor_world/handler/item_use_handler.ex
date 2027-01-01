defmodule BezgelorWorld.Handler.ItemUseHandler do
  @moduledoc """
  ClientItemUse (0x0943), NexusForever `ClientItemUseHandler`: the player uses an
  item. Quest items, path items, mount items and consumables all go through the
  same steps:

    1. the item at the packet's location (any container the player may reach)
       and its ItemSpecial (`BezgelorData.Store.get_item_special/1`, Item2's
       itemSpecialId00); an item or special that isn't there, a special that
       casts nothing on use, or an item with nothing left is answered with a
       refused cast (ServerSpellCastResult, "spell unknown", carrying the client's
       CastingId so it drops the cast it made);
    2. the special's prerequisite (`BezgelorWorld.Spell.Prerequisite`), checked in
       the player's zone, with the pets and mounts the character knows, if it asks for
       them, read here; not met is NexusForever's GenericError UnlockItemFailed plus the
       refused cast. An item that would teach a pet or
       mount the character knows is refused the same way, whatever its prerequisite says:
       34025, 53824, 53858 and 73671 ask nothing and 91367 names another spell. So is one
       whose pet or mount is not in the data (40686), which could teach nothing. A rental
       licence, whose unlock row has a duration, may be used again once the running one has ended
       (its own prerequisite asks that no spell of group 576, the rental's, is on the player);
    3. the Spell4IdOnActivate is cast through the zone's normal cast path
       (`Zone.Instance.use_item/5`) at the packet's target. A cast the caster refuses
       (still on cooldown, global cooldown, costs) is answered by the caster with
       ServerSpellCastResult; a second press while a cast of the same item is going
       is refused the same way (it would cancel and restart the cast).
    4. the item is used up (`BezgelorWorld.ItemUse`, NexusForever `Inventory.ItemUse`:
       a charge or one of the stack; an item with neither, a quest clicky, costs
       nothing) when the cast executes, not when it starts: a cast that is
       cancelled or interrupted (the player moves) first costs nothing.

  An item that starts a quest (Item2 `quest2IdActivation`; "Use to start quest" in its tooltip)
  has no special: the client builds the offer from its own tables (there is no quest-offer
  message; `DialogSys.IsItemQuestGiver` marks the dialog) and accepting it sends ClientQuestAccept
  with the item's location (`BezgelorWorld.Zone.PlayerQuests.accept/5`). A ClientItemUse for it
  is ignored, not refused, so the client has no cast to cancel.

  The cooldown is the cast spell's own (Spell4.cooldown); ItemSpecial has no cooldown
  or charge columns.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorData.{AchievementTypes, Store}
  alias BezgelorDb.{Achievements, Collections}
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.{ClientItemUse, ServerGenericError, ServerSpellCastResult}
  alias BezgelorWorld.Bank.Access
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Spell.{Caster, Prerequisite}
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  # NexusForever GenericError.UnlockItemFailed (its handler's "confirm right error message" TODO).
  @unlock_item_failed 0x51

  # Spell4Effects types whose dataBits00 is the mount or pet Spell4 they teach.
  @effect_unlock_mount 0x7D
  @effect_unlock_vanity_pet 0x88

  @impl true
  def handle(payload, state) do
    case ClientItemUse.read(PacketReader.new(payload)) do
      {:ok, %ClientItemUse{} = use, _reader} ->
        session = state.session_data
        gate = Access.check(session, [use.location])

        InventoryHandler.run(state, "ClientItemUse", fn model ->
          with :ok <- gate,
               {:ok, item, special} <- find(model, use),
               :ok <- check_usable(model, item) do
            cast(model, item, special, use, session)
          else
            {:error, reason} when reason in [:no_special, :nothing_left] ->
              {:error, cast_result(use, 0, :spell_unknown)}

            {:error, reason} ->
              {:ignore, reason}
          end
        end)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp find(model, use) do
    case Inventory.get_item(model, use.location.location, use.location.bag_index) do
      %{item_id: item_id} = item ->
        case BezgelorData.Store.get_item_special(item_id) do
          %{spell4IdOnActivate: spell} = special when spell > 0 ->
            {:ok, item, special}

          # An item that starts a quest (Item2 quest2IdActivation) casts nothing: the client opens the
          # quest dialog itself and answers with ClientQuestAccept (an item location).
          _ ->
            if BezgelorData.Store.item_quest_activation(item_id) > 0,
              do: {:error, :quest_item},
              else: {:error, :no_special}
        end

      _ ->
        {:error, :no_special}
    end
  end

  # NexusForever Inventory.ItemUse returns false when nothing is left; nothing is cast then.
  defp check_usable(model, item) do
    case Inventory.use_item(model, item) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # A gathering tool used on something: whether and how the client does this for a node has not
  # been seen (`BezgelorWorld.Harvest.Tools`), so each one is logged.
  defp log_tool_use(item, use) do
    case BezgelorData.Store.get(:items, item.item_id) do
      {:ok, %{type_id: type}} ->
        if BezgelorWorld.Harvest.Tools.tool_type?(type),
          do: Logger.info("[Harvest] tool #{item.item_id} used on unit #{use.target_unit_id}")

      _ ->
        :ok
    end
  end

  defp cast(model, item, special, use, session) do
    log_tool_use(item, use)

    request = %{
      spell4_id: special.spell4IdOnActivate,
      tier: 1,
      target_id: use.target_unit_id,
      client_cast_id: use.casting_id,
      # The ground point (+0x6D10, 0x140399131): aims a ground-targeted spell.
      ground_position: use.position,
      item_use: %{
        guid: item.id,
        item_id: item.item_id,
        character_id: session[:character_id],
        zone: {session[:world_id], session[:instance_id] || 1},
        entity_guid: session[:entity_guid]
      }
    }

    zone = {session[:world_id], session[:instance_id] || 1}
    prerequisite = special.prerequisiteIdGeneric00

    result =
      with {:ok, gate} <- completion_gate(prerequisite, item.item_id, special.spell4IdOnActivate),
           false <- gate != nil and Achievements.completed_any?(session.character_id, gate.ids),
           {:ok, facts} <- saved_facts(prerequisite, special.spell4IdOnActivate, session) do
        request = put_in(request.item_use[:completion_gate], gate)

        ZoneInstance.use_item(
          zone,
          session[:entity_guid],
          request,
          prerequisite,
          facts
        )
      else
        _ -> :prerequisite
      end

    case result do
      # Used up when the cast executes (BezgelorWorld.ItemUse).
      :started ->
        {:ok, model}

      :prerequisite ->
        {:error,
         [
           %ServerGenericError{error: @unlock_item_failed},
           cast_result(use, special.spell4IdOnActivate, :spell_unknown)
         ]}

      # A cast of this item is going on: the same answer as a spell still on cooldown.
      :in_flight ->
        {:error, cast_result(use, special.spell4IdOnActivate, :spell_cooldown)}

      # The caster has told the client why (ServerSpellCastResult).
      :refused ->
        {:ignore, :cast_refused}

      :not_found ->
        {:error, cast_result(use, special.spell4IdOnActivate, :spell_unknown)}
    end
  end

  # What a prerequisite asks about saved state the zone does not hold, read here (the connection) so that
  # the zone does not wait on the database: the pet and mount spells the character knows. If they can't be
  # read, or the item's spell teaches one of them or one the data doesn't have, the item is refused.
  defp saved_facts(prerequisite, spell4_id, session) do
    taught = taught_for_good(spell4_id)
    collection = collection(prerequisite, taught, session[:character_id])

    if Enum.any?(taught, &(&1 in collection or Store.get(:spells, &1) == :error)),
      do: :prerequisite,
      else: {:ok, collected_spells(prerequisite, collection)}
  rescue
    error -> facts_unread(prerequisite, Exception.message(error))
  catch
    :exit, reason -> facts_unread(prerequisite, inspect(reason))
  end

  defp facts_unread(prerequisite, reason) do
    Logger.warning("[ItemUse] facts for prerequisite #{prerequisite} not read: #{reason}")
    :prerequisite
  end

  # The pets and mounts (Spell4) a spell teaches for good: its UnlockMount and UnlockVanityPet rows without
  # a duration. The three rental licences (49854, 49979, 74276) have one of an hour or two.
  defp taught_for_good(spell4_id) do
    for effect <- Store.get_spell4_effects(spell4_id),
        effect.effectType in [@effect_unlock_mount, @effect_unlock_vanity_pet],
        Map.get(effect, :durationTime, 0) == 0,
        do: Map.get(effect, :dataBits00, 0)
  end

  # Read from the collection itself: `AbilityPackets.pet_abilities/1` and `mount_abilities/1` answer a
  # failed read with an empty list, which would use up the item of a pet the character knows.
  defp collection(prerequisite, taught, character_id) do
    if is_integer(character_id) and
         (taught != [] or Prerequisite.reads_known_spells?(prerequisite)),
       do:
         Collections.get_character_pets(character_id) ++
           Collections.get_character_mounts(character_id),
       else: []
  end

  defp collected_spells(prerequisite, collection) do
    if Prerequisite.reads_known_spells?(prerequisite),
      do: %{
        collected_spells:
          for(
            id <- collection,
            {:ok, %{base_spell_id: base}} <- [Store.get(:spells, id)],
            do: base
          )
      },
      else: %{}
  end

  # These point items use "achievement == 0" as a once-per-character gate.
  # Some variants share a conjunctive gate, so record the achievement for the
  # actual item but reject a prior completion anywhere in that group.
  defp completion_gate(prerequisite, item_id, spell_id) do
    case Enum.uniq(unrecorded_use_gates(prerequisite, 0, true)) do
      [] ->
        {:ok, nil}

      gates ->
        with true <- point_grant?(spell_id),
             true <- Enum.all?(gates, &match?({%{achievementTypeId: 79, value: 1}, true}, &1)),
             [id] <- for({%{id: id, objectId: ^item_id}, true} <- gates, do: id) do
          {:ok, %{id: id, ids: Enum.map(gates, fn {row, _} -> row.id end)}}
        else
          # Keep refusing other gates whose completion we cannot record.
          _ -> :prerequisite
        end
    end
  end

  # Only the single self-grants that the caster sends through the atomic item path.
  defp point_grant?(spell_id) when spell_id in [67_476, 67_478] do
    case {spell_id, Store.get_spell4_effects(spell_id)} do
      {67_476, [%{effectType: 128, targetFlags: 1, dataBits00: 1}]} -> true
      {67_478, [%{effectType: 78, targetFlags: 1, dataBits00: 1}]} -> true
      _ -> false
    end
  end

  defp point_grant?(_spell_id), do: false

  defp unrecorded_use_gates(id, depth, _conjunctive?) when id in [0, nil] or depth > 4, do: []

  defp unrecorded_use_gates(id, depth, conjunctive?) do
    case Store.get_prerequisite(id) do
      {:ok, entry} ->
        conjunctive? = conjunctive? and Bitwise.band(Map.get(entry, :flags, 0), 1) == 0

        Enum.flat_map(0..2, fn i ->
          case {Map.get(entry, :"prerequisiteTypeId#{i}", 0),
                Map.get(entry, :"prerequisiteComparisonId#{i}", 0),
                Map.get(entry, :"objectId#{i}", 0), Map.get(entry, :"value#{i}", 0)} do
            {7, 1, achievement_id, 0} ->
              unrecorded_achievement(achievement_id, conjunctive?)

            {11, comparison, other, _value} ->
              unrecorded_use_gates(other, depth + 1, conjunctive? and comparison == 1)

            _ ->
              []
          end
        end)

      :error ->
        []
    end
  end

  defp unrecorded_achievement(achievement_id, conjunctive?) do
    case Store.get_achievement(achievement_id) do
      {:ok, %{achievementTypeId: type} = row} ->
        if AchievementTypes.implemented?(type), do: [], else: [{row, conjunctive?}]

      _ ->
        [{nil, conjunctive?}]
    end
  end

  defp cast_result(use, spell4_id, result) do
    %ServerSpellCastResult{
      client_spell_cast_unique_id: use.casting_id,
      spell4_id: spell4_id,
      cast_result: Map.fetch!(Caster.cast_results(), result)
    }
  end
end
