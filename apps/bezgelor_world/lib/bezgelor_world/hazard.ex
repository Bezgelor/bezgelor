defmodule BezgelorWorld.Hazard do
  @moduledoc """
  Environmental hazards: a meter that fills while a player is exposed to something and empties
  once they are not, and the spell of the threshold it has reached, which runs on them. The
  client has the whole system: the table Hazard (`Store.get(:hazards, id)`), the meter its
  interface draws and the messages ServerHazardList and ServerHazardAction
  (`BezgelorProtocol.Packets.World.ServerHazardList`).

  The Everstar Grove's Radioactive Pool (190) is a radiation meter (`hazardTypeEnum` 1) of 100
  that rises by `meterChangeRate` 2 a second, with the thresholds 10, 50 and 90, whose spells are
  "Radiation Poison T1, T2 and T3 - Hazard - Everstar Grove" (50276, 50298, 50299): each has a
  Damage row of 2, 5 and 15 % of the maximum health every second (parameter type 7,
  `tickTime` 1000). Where the pools are: `BezgelorWorld.Hazard.Areas`.

  This module is pure: `step/4` takes a player's meter and whether they are exposed for one second
  and says what to do (`BezgelorWorld.Scripts.EverstarRadioactivePools` does it); `packets/4` gives
  the script actions that show a hazard to a player or take it away.

  **Designed** (docs/design/designed-values.md, "Everstar Grove Radioactive Pools"): the meter
  goes down at the rate it goes up (the table says only one rate); a threshold's spell runs while
  the meter is at or above it and below the next; its damage is dealt here once a second, from
  its Damage row, rather than by the spell (a player's spell on themselves deals them no damage);
  who is not exposed is not hurt (`BezgelorWorld.Hazard.Meter` leaves the damage out);
  the hazard's `CurrentThreshold` is the number of thresholds reached; it is removed once the
  meter is empty again.
  """

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.{ServerHazardAction, ServerHazardList}

  @poison_damage 8
  @target_max_health 7

  @typedoc "A player's meter of one hazard."
  @type meter :: %{hazard_id: non_neg_integer(), value: float(), tier: 0..3}

  @typedoc """
  What `step/4` asks for: the hazard appears (`:enable`), changes (`:update`) or goes
  (`:remove`); a threshold's spell starts or ends; damage, as a fraction of the maximum health.
  """
  @type action ::
          :enable
          | :update
          | :remove
          | {:start_spell, non_neg_integer()}
          | {:end_spell, non_neg_integer()}
          | {:damage, float()}

  @doc "The hazard's row (`Hazard.tbl`), or nil."
  @spec entry(non_neg_integer()) :: map() | nil
  def entry(hazard_id) do
    case Store.get(:hazards, hazard_id) do
      {:ok, row} -> row
      _ -> nil
    end
  end

  @doc """
  One second of a hazard for a player: `meter` (nil while they have none), whether they are
  exposed. Returns the new meter (nil once it is gone) and the actions, in order.
  """
  @spec step(map(), meter() | nil, boolean(), number()) :: {meter() | nil, [action()]}
  def step(entry, meter, exposed?, seconds \\ 1)

  def step(_entry, nil, false, _seconds), do: {nil, []}

  def step(entry, nil, true, seconds) do
    {meter, actions} = step(entry, %{hazard_id: entry.id, value: 0.0, tier: 0}, true, seconds)
    {meter, [:enable | actions]}
  end

  def step(entry, %{value: value, tier: tier} = meter, exposed?, seconds) do
    rate = (entry.meterChangeRate || 0) * seconds
    max = entry.meterMaxValue * 1.0
    value = (value + if(exposed?, do: rate, else: -rate)) |> max(0.0) |> min(max)
    new_tier = tier(entry, value / max * 100)

    switch =
      if new_tier != tier,
        do: Enum.reject([end_spell(entry, tier), start_spell(entry, new_tier)], &is_nil/1),
        else: []

    meter = %{meter | value: value, tier: new_tier}

    cond do
      not exposed? and value <= 0.0 ->
        {nil, switch ++ [:remove]}

      true ->
        {meter, switch ++ [:update] ++ damage(new_tier, entry)}
    end
  end

  @doc """
  Which threshold `value`, a percentage of the meter's maximum, has reached: the last of the row's three (1 to 3) that has
  a spell and is at or below it, or 0.
  """
  @spec tier(map(), number()) :: 0..3
  def tier(entry, value) do
    [
      {entry.meterThreshold00, entry.spell4IdThresholdProc00},
      {entry.meterThreshold01, entry.spell4IdThresholdProc01},
      {entry.meterThreshold02, entry.spell4IdThresholdProc02}
    ]
    |> Enum.with_index(1)
    |> Enum.reduce(0, fn {{threshold, spell}, i}, acc ->
      if (spell || 0) > 0 and value >= threshold, do: i, else: acc
    end)
  end

  @doc "The spell of threshold `tier` (1-3), or nil."
  @spec spell(map(), non_neg_integer()) :: non_neg_integer() | nil
  def spell(entry, 1), do: nonzero(entry.spell4IdThresholdProc00)
  def spell(entry, 2), do: nonzero(entry.spell4IdThresholdProc01)
  def spell(entry, 3), do: nonzero(entry.spell4IdThresholdProc02)
  def spell(_entry, _tier), do: nil

  @doc """
  The fraction of the maximum health a spell's Damage row deals a second (`parameterType00` 7,
  of the target's maximum health), or nil.
  """
  @spec damage_fraction(non_neg_integer()) :: float() | nil
  def damage_fraction(spell4_id) do
    # By the spell's own rows (the index), not a scan of every effect row: this runs once a second
    # for each player in a pool, inside the zone's process.
    Store.get_spell4_effects(spell4_id)
    |> Enum.find_value(fn
      %{effectType: @poison_damage, parameterType00: @target_max_health} = row ->
        row.parameterValue00

      _ ->
        nil
    end)
  end

  @doc """
  The script actions that show a player's one hazard at `meter` (`:enable`, `:update`) or take it
  away. For `:enable` and `:update` the list goes first: the client's ServerHazardAction handler
  only finds a hazard its ServerHazardList handler has added, and fails the message otherwise.
  `:clear` is the empty list alone, for a player who is already leaving the zone. `tier` is the number
  of thresholds the meter has reached, for the list's `CurrentThreshold` and that threshold's spell.
  """
  @spec packets(
          non_neg_integer(),
          map(),
          number(),
          :enable | :update | :remove | :clear,
          0..3
        ) :: [tuple()]
  def packets(guid, entry, meter, action, tier \\ 0)

  def packets(guid, _entry, _meter, :clear, _tier),
    do: [{:packet, guid, %ServerHazardList{hazards: []}}]

  def packets(guid, entry, _meter, :remove, _tier),
    do: packets(guid, entry, 0, :clear) ++ [action(guid, entry, ServerHazardAction.remove())]

  def packets(guid, entry, meter, action, tier) when action in [:enable, :update] do
    hazard =
      ServerHazardList.hazard(
        hazard_id: entry.id,
        type: entry.hazardTypeEnum,
        meter: max(meter, 0) * 1.0,
        max: entry.meterMaxValue * 1.0,
        current_threshold: tier,
        proc_spell4_id: spell(entry, tier) || 0
      )

    code =
      if action == :enable, do: ServerHazardAction.enable(), else: ServerHazardAction.updated()

    [{:packet, guid, %ServerHazardList{hazards: [hazard]}}, action(guid, entry, code)]
  end

  defp action(guid, entry, code),
    do: {:packet, guid, %ServerHazardAction{hazard_id: entry.id, action: code}}

  defp start_spell(entry, tier), do: if(s = spell(entry, tier), do: {:start_spell, s})
  defp end_spell(entry, tier), do: if(s = spell(entry, tier), do: {:end_spell, s})

  defp damage(tier, entry) do
    with s when is_integer(s) <- spell(entry, tier),
         f when is_number(f) and f > 0 <- damage_fraction(s) do
      [{:damage, f}]
    else
      _ -> []
    end
  end

  defp nonzero(0), do: nil
  defp nonzero(nil), do: nil
  defp nonzero(n), do: n
end
