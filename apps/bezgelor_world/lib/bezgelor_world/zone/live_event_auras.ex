defmodule BezgelorWorld.Zone.LiveEventAuras do
  @moduledoc """
  The world auras of a live event: a player in the right zone while the event is on has them, without
  anybody casting them. For the events we run they are the skies of Thayd and Illium for Winterfest
  (Spell4 83708, 83709) and for Shade's Eve (75744, 75799).

  **Which spells.** The client's tables hold the spells and name no caster for them, so that the
  server puts them on, and when, is our own choice (docs/design/designed-values.md, "Live event world
  auras"). The spells themselves are read from the rows: every effect row of the spell is gated, on
  applying and on persisting, by one prerequisite that asks for a live event (LiveEvent167) and a zone
  (InSubZone) and nothing else, and the event is one of ours (`BezgelorWorld.LiveEvents`).

  **When.** `Zone.Instance` asks `missing/1` where the answer can change: a player joins the map
  (login, relog, a world change), the client reports another WorldZone, a live event starts or ends.
  Nothing here runs on a tick. An aura goes by its own persistence prerequisite, which the zone checks on
  its 250 ms tick for every aura that has one, so it ends when the player leaves the zone and when the
  event ends.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Spell.Prerequisite

  @type_in_sub_zone 26
  @type_live_event 167
  @equal 1
  # Prerequisite flag 1: any one condition is enough.
  @eval_or 1

  @doc """
  The world auras of our events as `{spell4_id, prerequisite_id}`, sorted. Built once from the client
  tables (`BezgelorWorld.Warmup`).
  """
  @spec spells() :: [{pos_integer(), pos_integer()}]
  def spells do
    case :persistent_term.get({__MODULE__, :spells}, nil) do
      nil ->
        effects = Store.list(:spell4_effects)
        spells = build(effects)
        # Static data not loaded yet (a test without the Store): don't cache.
        if effects != [], do: :persistent_term.put({__MODULE__, :spells}, spells)
        spells

      spells ->
        spells
    end
  end

  defp build(effects) do
    gates = for %{id: id} = entry <- Store.list(:prerequisites), gate?(entry), do: id

    candidates =
      for %{spellId: spell} = effect <- effects,
          gate = Map.get(effect, :prerequisiteIdTargetApply, 0),
          gate in gates,
          uniq: true,
          do: {spell, gate}

    candidates
    |> Enum.filter(fn {spell, gate} ->
      Enum.all?(Store.get_spell4_effects(spell), fn effect ->
        Map.get(effect, :prerequisiteIdTargetApply) == gate and
          Map.get(effect, :prerequisiteIdTargetPersistence) == gate
      end)
    end)
    |> Enum.sort()
  end

  # "One of our live events is on, and the player is in this zone": both conditions and no other.
  defp gate?(entry) do
    conditions =
      for i <- 0..2,
          type = Map.get(entry, :"prerequisiteTypeId#{i}", 0),
          type != 0,
          do:
            {type, Map.get(entry, :"prerequisiteComparisonId#{i}", 0),
             Map.get(entry, :"objectId#{i}", 0)}

    with false <- Map.get(entry, :flags, 0) == @eval_or,
         [{@type_in_sub_zone, @equal, _}, {@type_live_event, @equal, event}] <-
           Enum.sort(conditions) do
      LiveEvents.known_live_event_id?(event)
    else
      _ -> false
    end
  end

  @doc """
  The world auras a player (its zone's `player_info`) should have now and neither has nor is getting: a
  cast lands its aura in a later message, and the client's zone report comes right behind the entry.
  """
  @spec missing(map() | nil) :: [pos_integer()]
  def missing(%{character: character, caster: _} = info) do
    there = on_or_coming(info)
    # As `Zone.Instance` gives it to the persistence check: the zone the client last reported.
    unit = %{world_zone_id: info[:world_zone_id] || Map.get(character, :world_zone_id)}

    for {spell, gate} <- spells(),
        spell not in there,
        Prerequisite.met?(gate, unit),
        do: spell
  end

  def missing(_info), do: []

  @doc "The spells whose auras the player has, and those it is casting (their auras land in a later message)."
  @spec on_or_coming(map()) :: [pos_integer()]
  def on_or_coming(%{caster: caster} = info) do
    held = for {_id, %{spell4_id: spell}} <- info[:auras] || %{}, do: spell
    coming = for {_cast_id, %{spell4: %{id: spell}}} <- caster.pending, do: spell
    held ++ coming
  end
end
