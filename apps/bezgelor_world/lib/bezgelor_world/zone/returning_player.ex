defmodule BezgelorWorld.Zone.ReturningPlayer do
  @moduledoc """
  A player who comes back to a zone under another unit id than the one they left it with.

  A change of world gives a player their other id (`BezgelorCore.EntityId.next_player/1`), and so does a
  reload of the same instance: the wake at a Holo-Crypt is a world change into the instance the player is
  in. What the zone keeps for a player over their absence is kept under the id: a creature's
  `combat_participants` (the credit for its kill), loot rights, the effects they left on others, the units
  that are theirs alone (a Discovery Stash, a Wurm Tunnel), the discoveries they uncovered and the units they
  used for an event's objectives (each counts once), a map
  script's run for them (the SuperMall's shoppers on their way back, the visits of Opening Doors, what the
  Wishing Well brought). `returned/2` renames the old id to the new one in all of it, once, as the
  player enters and before anything else of the zone looks at them.

  The zone notes the id a character leaves with (`left/2`), and only an entry under the other id walks the
  state. A round trip (out and back) is two changes: the id is the same again.

  Whole ids only (`rename/3`): an element of a list, a tuple or a set, a map's key or value. A script's timer
  is a message on its way, so it is renamed as it arrives (`BezgelorWorld.Zone.Scripts.current/2`). What
  a function closed over cannot be renamed: a script must not keep a player's id in a closure over an absence.
  """

  alias BezgelorCore.EntityId
  alias BezgelorWorld.Zone.{Creatures, Scripts}

  # The parts of the zone's state that are renamed whole. (The scripts, the creatures and the other players have
  # steps of their own in `rename_kept/3`.)
  @kept [:event_units, :uncovered_discoveries, :discovery_stashes]

  # The keys of a creature that can name a player, next to its AI and (for a unit of the player's own) its definition.
  @creature_keys [:busy_by, :fixate]
  @drop_keys [:owner, :members, :can_loot, :shown_to, :master, :rolls, :rollers]
  @event_keys [:members, :participants, :fighters, :virtual_items, :vote]

  @doc "The player `guid` is leaving the zone: remember the id, and of which account and when (`left_accounts`)."
  @spec left(map(), non_neg_integer()) :: map()
  def left(state, guid) do
    case EntityId.character_id(guid) do
      nil ->
        state

      character_id ->
        state
        |> Map.update(:left_ids, %{character_id => guid}, &Map.put(&1, character_id, guid))
        |> left_account(guid, character_id)
    end
  end

  # (an entry that is refused leaves without having been in the zone: what was noted before stays)
  defp left_account(state, guid, character_id) do
    case get_in(state, [:player_info, guid, :character]) do
      %{account_id: account} when is_integer(account) ->
        left = {account, System.monotonic_time()}

        Map.update(
          state,
          :left_accounts,
          %{character_id => left},
          &Map.put(&1, character_id, left)
        )

      _ ->
        state
    end
  end

  @doc """
  The unit id the character of `guid` still stands in the zone with, when that is their other one: an old
  connection that is lost and not timed out yet, or a second client. `nil` when there is none.
  """
  @spec still_here(map(), non_neg_integer()) :: non_neg_integer() | nil
  def still_here(state, guid) do
    other = EntityId.other(guid)
    if other != nil and is_map_key(state.player_info, other), do: other
  end

  @doc "The player `guid` is entering: what the zone kept under their other id is theirs again."
  @spec returned(map(), non_neg_integer()) :: map()
  def returned(state, guid) do
    case Map.pop(Map.get(state, :left_ids, %{}), EntityId.character_id(guid)) do
      {nil, _} -> state
      {^guid, ids} -> Map.put(state, :left_ids, ids)
      {old, ids} -> state |> Map.put(:left_ids, ids) |> rename_kept(old, guid)
    end
  end

  defp rename_kept(state, old, new) do
    state =
      Enum.reduce(@kept, state, fn key, state ->
        rename_part(state, key, &rename(&1, old, new))
      end)

    state
    |> rename_part(:loot, &rename_records(&1, :drops, @drop_keys, old, new))
    |> rename_part(:public_events, &rename_events(&1, old, new))
    |> rename_part(:scripts, &Scripts.rename_player(&1, old, new))
    |> rename_part(:zone_creatures, &rename_creatures(&1, old, new))
    |> rename_part(:player_info, &rename_players(&1, old, new))
  end

  defp rename_part(state, key, fun) do
    case state do
      %{^key => part} when part != nil -> Map.put(state, key, fun.(part))
      _ -> state
    end
  end

  # Run seeds also occupy the player id ranges. Keep the event definitions and draw history intact.
  defp rename_events(events, old, new) do
    events
    |> rename_part(:zones, &rename(&1, old, new))
    |> rename_records(:events, @event_keys, old, new)
  end

  defp rename_records(state, part, keys, old, new) do
    rename_part(state, part, fn records ->
      Map.new(records, fn {id, record} ->
        updated =
          Enum.reduce(keys, record, fn key, acc ->
            rename_part(acc, key, &rename(&1, old, new))
          end)

        {id, updated}
      end)
    end)
  end

  # Only the creatures that fought the player, carry an effect, are the player's own, are busy with the player or
  # are fixed on them by a script.
  defp rename_creatures(%{creatures: creatures, aura_holders: holders} = zone_creatures, old, new) do
    for {guid, creature} <- creatures,
        MapSet.member?(holders, guid) or names?(creature, old),
        reduce: zone_creatures do
      zone_creatures -> Creatures.update(zone_creatures, guid, &rename_creature(&1, old, new))
    end
  end

  defp rename_creatures(zone_creatures, _old, _new), do: zone_creatures

  defp rename_creature(creature, old, new) do
    creature = Map.update!(creature, :ai, &rename_ai(&1, old, new))
    creature = rename_part(creature, :auras, &rename_auras(&1, old, new))
    creature = rename_part(creature, :hit_at, &rename_stamp(&1, old, new))
    creature = rename_part(creature, :helped, &rename(&1, old, new))
    creature = rename_part(creature, :fought_adds, &rename(&1, old, new))
    creature = rename_part(creature, :taunted_by, &rename(&1, old, new))
    keys = if owned?(creature, old), do: [:spawn_def | @creature_keys], else: @creature_keys

    Enum.reduce(keys, creature, fn key, creature ->
      if is_map_key(creature, key),
        do: Map.update!(creature, key, &rename(&1, old, new)),
        else: creature
    end)
  end

  defp names?(creature, guid),
    do:
      fought?(creature, guid) or owned?(creature, guid) or busy?(creature, guid) or
        fixed?(creature, guid)

  defp busy?(creature, guid), do: Map.get(creature, :busy_by) == guid
  defp fixed?(creature, guid), do: match?(%{fixate: {^guid, _until}}, creature)

  defp fought?(%{ai: %{threat_table: threat, combat_participants: participants}} = creature, guid),
    do:
      is_map_key(threat, guid) or MapSet.member?(participants, guid) or
        is_map_key(Map.get(creature, :hit_at, %{}), guid) or
        MapSet.member?(Map.get(creature, :helped, MapSet.new()), guid) or
        MapSet.member?(Map.get(creature, :fought_adds, MapSet.new()), guid) or
        MapSet.member?(Map.get(creature, :taunted_by, MapSet.new()), guid)

  defp fought?(_creature, _guid), do: false

  defp rename_stamp(stamps, old, new),
    do: Map.new(stamps, fn {id, at} -> {rename(id, old, new), at} end)

  # A unit shown to the player alone, or one that is to open something for the player who found it.
  defp owned?(%{spawn_def: %{only_for: guid}}, guid), do: true
  defp owned?(%{spawn_def: %{ore_wurm: %{dug_up_by: guid}}}, guid), do: true
  defp owned?(%{spawn_def: %{relic_probe: %{gatherer: guid}}}, guid), do: true
  defp owned?(_creature, _guid), do: false

  defp rename_ai(%{threat_table: threat, combat_participants: participants} = ai, old, new) do
    %{
      ai
      | threat_table: Map.new(threat, fn {id, amount} -> {rename(id, old, new), amount} end),
        combat_participants: rename(participants, old, new),
        target_guid: rename(ai.target_guid, old, new)
    }
  end

  defp rename_ai(ai, _old, _new), do: ai

  # The effects the player left on the others.
  defp rename_players(infos, old, new) do
    Map.new(infos, fn {guid, info} ->
      {guid, rename_part(info, :auras, &rename_auras(&1, old, new))}
    end)
  end

  # Cast and effect ids are independent uint32 counters. Only the first half of a cast key is a unit.
  defp rename_auras(auras, old, new) do
    Map.new(auras, fn {id, aura} ->
      updated =
        aura
        |> rename_part(:caster_guid, &rename(&1, old, new))
        |> rename_part(:cast_key, fn
          {^old, cast} -> {new, cast}
          key -> key
        end)
        |> rename_part(:periodic, &rename(&1, old, new))
        |> rename_part(:tether, &rename(&1, old, new))

      {id, updated}
    end)
  end

  @doc "`term` with every whole `old` in it replaced by `new`; functions are left as they are."
  @spec rename(term(), non_neg_integer(), non_neg_integer()) :: term()
  def rename(term, old, new), do: rename(term, %{old => new})

  @doc "`term` with every whole id that is a key of `ids` replaced by its value, in one walk."
  @spec rename(term(), %{non_neg_integer() => non_neg_integer()}) :: term()
  def rename(id, ids) when is_integer(id), do: Map.get(ids, id, id)
  def rename([head | tail], ids), do: [rename(head, ids) | rename(tail, ids)]

  def rename(term, ids) when is_tuple(term) and tuple_size(term) > 0,
    do: term |> Tuple.to_list() |> rename(ids) |> List.to_tuple()

  # (Structs too, a MapSet among them: its members are a map's keys.)
  def rename(term, ids) when is_map(term),
    do:
      :maps.from_list(
        for {key, value} <- :maps.to_list(term), do: {rename(key, ids), rename(value, ids)}
      )

  def rename(term, _ids), do: term
end
