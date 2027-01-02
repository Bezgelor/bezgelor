defmodule BezgelorWorld.ClientUse do
  @moduledoc """
  Uses a unit as a player does: only when the client offers the use, and with the message the client would send.

  A test that hands the zone an activation of any unit passes for one no player can click (the flags of the Siege of Tempest Refuge). This follows
  the builder of a unit's activations (WildStar64 0x140479560), as far as the units of an adventure need it:

    * a unit whose AnimState prerequisite fails for the player gets none (0x14046c4d0);
    * a unit with UI flag 0x80 gets none unless its AnimState prerequisite holds (0x14046c6a0, which also lets a few kinds pass that are not
      modelled here: mail, vendors, taxis);
    * an active public event objective that names the unit gives "activate" (types 3, 4, 7, 26, 27, 28, 30) or "talk" (17, 18; 0x1405f5860);
    * the unit's own activate spell gives "activate" when its prerequisite holds (0x14046c580).

  Using it casts the unit's own spell (ClientActivateUnitCast) when it has one, else sends ClientActivateUnit (0x14039d4a0); a talk sends
  ClientEntityInteract (0x14039d5d0). Quests are not read.
  """

  import Bitwise

  alias BezgelorData.{Store, UnitFlags}
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.{Instance, PublicEvents}

  @no_pick 0x80
  @activate_types [
    :activate_target_group,
    :activate_target_group_checklist,
    :interact_depot,
    :gather_resource,
    :capture_point_defend,
    :virtual_item_deposit,
    :capture_point
  ]
  @talk_types [:talk_to, :talk_to_checklist]

  @doc """
  What the client offers on a creature: `:cast` (its own spell), `:plain` (an activation without a spell), `:talk`, or nil. `unit` is the player as
  the prerequisites read it; `objectives` the active objectives of the public events they are in, `[{type, object_id}]`.
  """
  def offer(creature_id, unit, objectives) do
    {:ok, row} = Store.get_creature_full(creature_id)
    {_flags, ui_flags} = UnitFlags.shown(creature_id)
    anim = column(row, :prerequisiteIdAnimState)
    anim_holds? = anim > 0 and Prerequisite.decide(anim, unit) == true

    cond do
      anim > 0 and not anim_holds? -> nil
      (ui_flags &&& @no_pick) != 0 and not anim_holds? -> nil
      own_spell(row, unit) != nil -> :cast
      named?(creature_id, objectives, @activate_types) -> :plain
      named?(creature_id, objectives, @talk_types) -> :talk
      true -> nil
    end
  end

  @doc "What the client of player `guid` offers on `unit_id` in the running `zone` now."
  def offered(zone, guid, unit_id) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))
    info = Map.fetch!(state.player_info, guid)
    entity = Map.fetch!(state.entities, guid)
    creature = Map.fetch!(state.zone_creatures.creatures, unit_id)

    unit =
      Map.merge(
        %{
          type: :player,
          guid: guid,
          alive?: (entity.health || 0) > 0,
          auras: for({_, aura} <- Map.get(info, :auras) || %{}, do: Map.get(aura, :spell4_id))
        },
        PublicEvents.unit_view(state, guid)
      )

    objectives =
      for {_id, event} <- PublicEvents.get(state).events,
          PublicEvent.member?(event, guid),
          {_oid, %{status: :active, def: d}} <- event.objectives,
          do: {d.type, d.object_id}

    # A unit used up for the player is gone from their client.
    if MapSet.member?(gone(info), unit_id),
      do: nil,
      else: offer(creature.entity.creature_id, unit, objectives)
  end

  @doc "Player `guid` uses `unit_id`; raises when their client offers nothing on it."
  def use!(zone, guid, unit_id) do
    case offered(zone, guid, unit_id) do
      nil ->
        raise ExUnit.AssertionError,
          message: "the client offers player #{guid} no use of unit #{unit_id}"

      :talk ->
        Instance.entity_interact(zone, guid, unit_id)

      kind ->
        Instance.activate_unit(zone, guid, unit_id, kind)
    end
  end

  defp gone(info) do
    used = Map.get(info, :hidden_units) || MapSet.new()
    kept = Map.get(info, :kept_units) || MapSet.new()
    MapSet.union(MapSet.difference(used, kept), Map.get(info, :script_hidden) || MapSet.new())
  end

  defp own_spell(row, unit) do
    Enum.find_value(0..3, fn i ->
      spell = column(row, :"spell4IdActivate0#{i}")

      if spell > 0 and
           Prerequisite.decide(column(row, :"prerequisiteIdActivateSpell0#{i}"), unit) == true,
         do: spell
    end)
  end

  defp named?(creature_id, objectives, types) do
    groups = Relations.target_groups(creature_id)
    Enum.any?(objectives, fn {type, object} -> type in types and object in groups end)
  end

  defp column(row, key), do: Map.get(row, key) || 0
end
