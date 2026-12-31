defmodule BezgelorWorld.Zone.AllyListeners do
  @moduledoc """
  A passive whose proc listens on the allies round its holder: the Medic AMP Emergency (Spell4 58932,
  "When an ally within 15m of you takes damage that puts them below 30% health, restore ... health to
  them. Can only occur every 1s per ally").

  The holder carries the row as an aura that listens for nothing (`:ally_listener`, `Spell.AuraEffects`).
  Every creature tick (250 ms) the zone puts its proc on the units the spell's AoE target constraints take
  round the holder then (`Spell.Caster.ally_listener_targets/3`) and takes it off the others. Each ally's
  proc is an aura of its own on that ally, cast by the holder, so its window ("every 1s per ally") is its
  own too, and `Spell.Procs` fires it as any other proc.

    * An ally out of range keeps a proc whose window is still open until it closes: it cannot fire
      meanwhile, and coming back does not start a new window.
    * One proc of a spell on a unit, whoever keeps it there (the spell's stack group has a cap of 1 across
      casters): the holder who came first keeps it, and another takes over once it is gone.

  Power Link's mark is kept so too (Spell4 79790 and 79824, `Spell.Caster.ally_mark?/2`): an endless row with no proc, on
  the allies in the spell's circle round the Warrior. Its buff lasts while its holder has the mark, so it ends with it: when
  the ally or the Warrior walks away, and when the Warrior's own mark goes (switched off, out of energy, dead, gone).
  Each Warrior keeps a mark of their own on the ally, and each buff lasts under its Warrior's (prerequisite 37409).

  Designed (docs/design/designed-values.md, "Emergency listens on the allies round the Medic", "Power Link is for who is
  in range").
  """

  import Bitwise

  alias BezgelorWorld.Spell.{Auras, Caster}
  alias BezgelorWorld.Zone.Creatures

  @doc """
  One sweep. `ops`: `unit.(state, guid)` (a spell unit or nil), `world.(state)` (the spells' world),
  `add.(state, guid, aura)` and `remove.(state, guid, aura)`. `state.ally_listeners` holds the units that
  carry such a proc, so a zone without the passive does nothing.
  """
  @spec tick(map(), integer(), map()) :: map()
  def tick(%{ally_listeners: placed} = state, now, ops) do
    holders =
      for {guid, info} <- state.player_info,
          {_id, %{ally_listener: %{}} = aura} <- Map.get(info, :auras) || %{},
          do: {guid, aura}

    if holders == [] and MapSet.size(placed) == 0,
      do: state,
      else: sweep(state, holders, now, ops)
  end

  defp sweep(state, holders, now, ops) do
    in_range =
      for {holder, aura} <- holders,
          do: {aura, targets(state, holder, aura, ops)}

    wanted =
      for {aura, guids} <- in_range, guid <- guids, into: MapSet.new(), do: {key(aura), guid}

    state =
      for guid <- state.ally_listeners,
          aura <- placed_on(state, guid),
          not MapSet.member?(wanted, {key(aura), guid}),
          not is_map_key(aura, :proc) or Auras.proc_ready?(aura, now),
          reduce: state do
        state -> ops.remove.(state, guid, aura)
      end

    state =
      for {aura, guids} <- in_range, guid <- guids, reduce: state do
        state ->
          if Enum.any?(placed_on(state, guid), &same?(&1, aura)),
            do: state,
            else: put_on(state, guid, aura, ops)
      end

    candidates =
      for {_aura, guids} <- in_range, guid <- guids, into: state.ally_listeners, do: guid

    %{state | ally_listeners: MapSet.filter(candidates, &(placed_on(state, &1) != []))}
  end

  defp key(aura), do: {aura.caster_guid, aura.effect_id}

  # Is the ally's aura the one the holder would put on: a proc from any caster, a mark from this one alone?
  defp same?(on_ally, %{ally_listener: %{proc: _}} = aura),
    do: on_ally.effect_id == aura.effect_id

  defp same?(on_ally, aura), do: key(on_ally) == key(aura)

  defp targets(state, holder, %{ally_listener: listener}, ops) do
    in_range =
      if is_map_key(listener, :proc),
        do: &Caster.ally_listener_targets/3,
        else: &Caster.ally_mark_targets/3

    case ops.unit.(state, holder) do
      nil -> []
      unit -> for target <- in_range.(listener.spell4, unit, ops.world.(state)), do: target.guid
    end
  end

  defp put_on(state, guid, %{ally_listener: %{proc: _}} = aura, ops),
    do: ops.add.(state, guid, placed(aura))

  # A mark is listed for the clients as well (`Caster.ally_mark/4`).
  defp put_on(state, guid, aura, ops) do
    with %{} = ally <- ops.unit.(state, guid),
         %{} = holder <- ops.unit.(state, aura.caster_guid),
         {mark, go} <- Caster.ally_mark(aura, ally, holder, ops.world.(state)) do
      state |> ops.show.(aura.caster_guid, :server_spell_go, go) |> ops.add.(guid, mark)
    else
      _ -> state
    end
  end

  # The holder's aura as the ally carries it: its own effect id and the proc, unfired.
  defp placed(%{ally_listener: %{proc: proc}} = aura) do
    aura
    |> Map.delete(:ally_listener)
    |> Map.merge(%{
      proc: proc,
      placed: true,
      effect_unique_id: band(System.unique_integer([:positive, :monotonic]), 0xFFFF_FFFF)
    })
  end

  defp placed_on(state, guid) do
    auras =
      case state.player_info[guid] do
        nil -> Creatures.auras(state.zone_creatures, guid)
        info -> Map.get(info, :auras) || %{}
      end

    for {_id, %{placed: true} = aura} <- auras, do: aura
  end
end
