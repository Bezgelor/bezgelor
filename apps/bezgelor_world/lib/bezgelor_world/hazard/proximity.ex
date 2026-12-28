defmodule BezgelorWorld.Hazard.Proximity do
  @moduledoc """
  Proximity hazards (`hazardTypeEnum` 3, HazardType Proximity): a meter the client draws that says how
  near a player is to something hidden, and the spell of the threshold it reaches. Wigwalli Treasure
  (quest 9212, step 17651 "Find a Wigwalli Buried Shiny") is the first: Hazard 116 "Wigwalli Treasure
  Proximity" ("There is a buried Wigwalli Shiny in close proximity. Dig around to find the Shiny!"),
  meter 75, threshold 50 with Spell4 44477 "Dig for Treasure Action Bar", whose ActionBarSet (23)
  shows ActionBarShortcutSet 410 until removed, a bar with the one button Spell4 44479 "Dig for
  Treasure!" (3.5 s cast, whose only effect is a RavelSignal to retail's server script). The treasure
  is Creature2 45442 "Wigwalli Treasure", spawned at 28 places in Whitevale.

  The client tables say what the meter and its threshold are, and nothing of what fills the meter or
  what a dig finds: retail's server script did both. What this module does in its place is designed
  (docs/design/designed-values.md, "Proximity hazards"):

    * the meter is shown while the player's quest step is open and a target unit is within the
      meter's maximum, in metres (75 m for 116), and its value is that maximum less the distance to
      the nearest target unit: it fills as the player closes in. A Proximity row with no threshold
      spell (85 "Proximity", "Find the buried treasure.") makes sense only as such a gauge;
    * the threshold's spell is put on the player while the meter is at or above it, and taken off when
      it falls below, the step is done or the meter goes. A threshold is a percentage of the maximum
      (50 % of 75 for 116: within 37.5 m), as the client reads it: its window writes the meter in
      percent and draws the threshold's mark at that percentage of the bar (`UI/Hazards/hazards.lua`,
      `tMeterThresholds`);
    * a dig (`dig_found/3`) finds the nearest target unit within #{5.0} m and gives the item the
      step collects.

  `meterChangeRate` and `minDistanceToUnit` are not used. The pure part is here; the zone side is
  `BezgelorWorld.Scripts.ProximityHazards` (the meter) and `BezgelorWorld.Scripts.ProximityDig` (the
  dig).
  """

  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Quest.{Info, QuestLog}

  @dig_range 5.0

  @hazards [
    %{
      hazard: 116,
      world: 51,
      quest: 9_212,
      objective: 17_651,
      unit: 45_442,
      dig: 44_479
    }
  ]

  @typedoc "A player's meter of one proximity hazard."
  @type meter :: %{hazard_id: non_neg_integer(), value: float(), tier: 0..3}

  @doc "The proximity hazards the server runs."
  @spec all() :: [map()]
  def all, do: @hazards

  @doc "The worlds they are in."
  @spec worlds() :: [non_neg_integer()]
  def worlds, do: @hazards |> Enum.map(& &1.world) |> Enum.uniq()

  @doc "The dig spells."
  @spec dig_spells() :: [non_neg_integer()]
  def dig_spells, do: @hazards |> Enum.map(& &1.dig) |> Enum.uniq()

  @doc "The proximity hazards of a world."
  @spec in_world(non_neg_integer()) :: [map()]
  def in_world(world_id), do: Enum.filter(@hazards, &(&1.world == world_id))

  @doc "The proximity hazard a dig spell belongs to, or nil."
  @spec for_dig(non_neg_integer()) :: map() | nil
  def for_dig(spell4_id), do: Enum.find(@hazards, &(&1.dig == spell4_id))

  @doc "How near a dig must be to a target unit (m)."
  def dig_range, do: @dig_range

  @doc "Is the hazard's quest step open for the player (its quest log)?"
  @spec step_open?(map(), QuestLog.t() | nil) :: boolean()
  def step_open?(_hazard, nil), do: false

  def step_open?(hazard, log) do
    case objective_index(hazard) do
      nil -> false
      index -> QuestLog.objective_active?(log, hazard.quest, index)
    end
  end

  @doc "The item the hazard's step collects (QuestObjective type 4 CollectItem), or nil."
  @spec item(map()) :: non_neg_integer() | nil
  def item(hazard) do
    with {:ok, info} <- Info.get(hazard.quest),
         %{} = objective <- Enum.find(info.objectives, &(&1.id == hazard.objective)) do
      Info.collect_item(objective)
    else
      _ -> nil
    end
  end

  defp objective_index(hazard) do
    case Info.get(hazard.quest) do
      {:ok, info} -> Enum.find_index(info.objectives, &(&1.id == hazard.objective))
      _ -> nil
    end
  end

  @doc "The distance from `position` to the nearest of `targets` (positions), or nil."
  @spec nearest([{number(), number(), number()}], {number(), number(), number()}) :: float() | nil
  def nearest([], _position), do: nil

  def nearest(targets, position),
    do: targets |> Enum.map(&distance(&1, position)) |> Enum.min()

  @doc """
  Does a dig at `position` find a target (positions `targets`)? Within #{@dig_range} m of the nearest.
  """
  @spec dig_found?([{number(), number(), number()}], {number(), number(), number()}) :: boolean()
  def dig_found?(targets, position) do
    case nearest(targets, position) do
      d when is_number(d) -> d <= @dig_range
      nil -> false
    end
  end

  @doc """
  One pulse of a proximity hazard for a player: the hazard's row (`Hazard.entry/1`), their meter (nil
  while they have none) and the distance to the nearest target unit (nil when the step is not open
  or there is none). Returns the new meter (nil once it is gone) and the actions, as
  `BezgelorWorld.Hazard.step/4` names them.
  """
  @spec step(map(), meter() | nil, number() | nil) :: {meter() | nil, [Hazard.action()]}
  def step(entry, meter, distance) do
    max = entry.meterMaxValue * 1.0

    case distance do
      d when is_number(d) and d < max ->
        value = Float.round(max - d, 1)
        tier = Hazard.tier(entry, value / max * 100)
        old = if meter, do: meter.tier, else: 0

        switch =
          if tier != old,
            do: Enum.reject([end_spell(entry, old), start_spell(entry, tier)], &is_nil/1),
            else: []

        enable = if meter, do: [], else: [:enable]
        update = if meter && meter.value == value && switch == [], do: [], else: [:update]

        {%{hazard_id: entry.id, value: value, tier: tier}, enable ++ switch ++ update}

      _ ->
        if meter,
          do: {nil, Enum.reject([end_spell(entry, meter.tier), :remove], &is_nil/1)},
          else: {nil, []}
    end
  end

  defp start_spell(entry, tier), do: if(s = Hazard.spell(entry, tier), do: {:start_spell, s})
  defp end_spell(entry, tier), do: if(s = Hazard.spell(entry, tier), do: {:end_spell, s})

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
