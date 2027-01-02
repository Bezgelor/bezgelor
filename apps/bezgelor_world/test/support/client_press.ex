defmodule BezgelorWorld.ClientPress do
  @moduledoc """
  What the WildStar client offers a player on a unit of a public event: a press, a talk or nothing. A run that sends uses the
  client never sends passes where a player stands still, so a test that plays an event as a player asks here first.

  The client's own rule (WildStar64.exe 1.7.8.16042, the unit's activation 0x140479560 and the event's share in it 0x1405f5860):

    * the unit's `prerequisiteIdAnimState` is read for the player. It fails: nothing is offered. A unit with the UI flag 0x80 and
      without such a prerequisite is offered nothing either;
    * an active objective that has the player use the units of a TargetGroup (types 3 and 4) offers a press on them, one that has
      him talk to them (17 and 18) a talk; no other type offers anything. The press comes before the talk. 18 is a
      checklist: it offers the talk while the unit's own entry is open. A unit without an entry of its own has the first one;
    * else a prerequisite that holds, or an activate spell whose own prerequisite holds, offers a press;
    * a press casts the first activate spell whose prerequisite holds (ClientActivateUnitCast); a unit without one is used by a
      plain message (ClientActivateUnit).

  A unit that is hostile to the player is attacked, never used.
  """

  import Bitwise

  alias BezgelorData.{Paths, PublicEvents, Store}
  alias BezgelorWorld.Faction

  @no_activation 0x80

  @doc """
  The offer on `creature_id` to a player who sees `seen`: `:talk`, `{:cast, spell4_id}`, `:plain` or nil. `seen` is
  `%{event: id, statuses: %{objective_id => status}, auras: [spell4_id], faction: player's, unit_faction: the unit's}`, and for
  a checklist `entry:` the unit's own (0 without) and `entries: %{objective_id => the bits of those done}`.
  """
  @spec offer(non_neg_integer(), map()) :: :talk | {:cast, non_neg_integer()} | :plain | nil
  def offer(creature_id, seen) do
    {:ok, row} = Store.get_creature_full(creature_id)

    lit =
      if((row[:prerequisiteIdAnimState] || 0) > 0, do: holds?(row.prerequisiteIdAnimState, seen))

    spell = spell(row, seen)
    wanted = wanted(creature_id, seen)

    cond do
      Faction.client_disposition(seen.faction, seen.unit_faction) == :hostile -> nil
      lit == false -> nil
      ((row[:uiFlags] || 0) &&& @no_activation) != 0 and lit != true -> nil
      :use not in wanted and :talk in wanted -> :talk
      spell != nil -> {:cast, spell}
      :use in wanted or lit == true -> :plain
      true -> nil
    end
  end

  # What the event's active objectives want of the unit.
  defp wanted(creature_id, seen) do
    for %{id: id, type: type, object_id: group} <- PublicEvents.template(seen.event).objectives,
        seen.statuses[id] == :active,
        kind = kind(type),
        type != :talk_to_checklist or not entry_done?(seen, id),
        kind != nil and is_integer(group) and group > 0,
        creature_id in Paths.target_group_creatures(group),
        uniq: true,
        do: kind
  end

  # (Type 4 is a checklist of uses. Its entries are not modelled: the units these events place for one have none of their own.)
  defp kind(:activate_target_group), do: :use
  defp kind(type) when type in [:talk_to, :talk_to_checklist], do: :talk
  defp kind(_type), do: nil

  defp entry_done?(seen, objective),
    do: ((get_in(seen, [:entries, objective]) || 0) >>> (seen[:entry] || 0) &&& 1) == 1

  defp spell(row, seen) do
    Enum.find_value(0..3, fn i ->
      id = row[:"spell4IdActivate0#{i}"] || 0
      prerequisite = row[:"prerequisiteIdActivateSpell0#{i}"] || 0
      if id > 0 and (prerequisite == 0 or holds?(prerequisite, seen)), do: id
    end)
  end

  # Prerequisite.tbl: up to three conditions, all of them or (flag 1) any.
  defp holds?(id, seen) do
    {:ok, row} = Store.get_prerequisite(id)

    answers =
      for i <- 0..2,
          type = row[:"prerequisiteTypeId#{i}"] || 0,
          type > 0,
          do:
            condition(
              type,
              row[:"prerequisiteComparisonId#{i}"],
              row[:"objectId#{i}"] || 0,
              row[:"value#{i}"] || 0,
              seen
            )

    if ((row[:flags] || 0) &&& 1) == 1, do: Enum.any?(answers), else: Enum.all?(answers)
  end

  @equal 1
  @not_equal 2
  @status %{active: 1, succeeded: 2}

  defp condition(11, compare, object, _value, seen), do: compare(compare, holds?(object, seen))
  # UnderSpell and its twin
  defp condition(type, compare, _object, value, seen) when type in [15, 50],
    do: compare(compare, value in seen.auras)

  # in combat: the player presses when the fight is over
  defp condition(28, compare, _object, _value, _seen), do: compare(compare, false)
  defp condition(39, compare, _object, _value, _seen), do: compare(compare, true)
  # not in a vehicle of that kind
  defp condition(83, compare, _object, _value, _seen), do: compare(compare, false)
  defp condition(117, compare, object, _value, seen), do: compare(compare, object == seen.event)

  defp condition(118, compare, object, value, seen),
    do: compare(compare, Map.get(@status, seen.statuses[object], 0) == value)

  # the unit's own entry of an event objective's checklist: not modelled, as for type 4, so it is always open
  defp condition(119, compare, _object, _value, _seen), do: compare(compare, false)
  # nobody is using the unit
  defp condition(149, compare, _object, _value, _seen), do: compare(compare, true)

  defp condition(type, _compare, _object, _value, _seen),
    do: raise(ArgumentError, "prerequisite type #{type} is not modelled")

  defp compare(@equal, answer), do: answer
  defp compare(@not_equal, answer), do: not answer
end
