defmodule BezgelorWorld.Spell.ZeroSpeedMultiplierTest do
  @moduledoc """
  A UnitPropertyModifier row of MoveSpeedMultiplier (100) or MountSpeedMultiplier (191) with no value multiplies the
  speed by 0: the unit stands still. Extricate holds its Medic for 200 ms (row 95644), 600 ms from Tier 1 (143924); an
  Eldan teleporter (29073, rows 50552 and 207344) holds its player for 1650 ms. The row was read as no change.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.PropertyModifiers

  @speed 100
  @mount_speed 191

  defp medic(id) do
    {zone, _world_id} = start_zone()
    medic = enter_player(zone, id, class: 4, level: 50, position: {1000.0, 10.0, 1000.0})
    flush_sent()
    {zone, medic}
  end

  # The values of `property` the client is told for `unit`, each with the time since the call.
  defp speeds(ms, id, unit, property) do
    from = System.monotonic_time(:millisecond)
    loop(from, from + ms, id, unit, property, [])
  end

  defp loop(from, deadline, id, unit, property, acc) do
    now = System.monotonic_time(:millisecond)

    receive do
      {:sent, ^id, :server_entity_properties_update,
       <<^unit::little-32, 1, ^property, _base::little-float-32, value::little-float-32>>} ->
        loop(from, deadline, id, unit, property, [{now - from, value} | acc])

      {:sent, _, _, _} ->
        loop(from, deadline, id, unit, property, acc)
    after
      max(deadline - now, 0) -> Enum.reverse(acc)
    end
  end

  for {spell, ms, property} <- [
        {42_241, 200, @speed},
        {59_847, 600, @speed},
        {59_854, 600, @speed},
        {29_073, 1_650, @speed},
        {29_073, 1_650, @mount_speed}
      ] do
    @spell spell
    @ms ms
    @property property
    test "Spell4 #{spell} sets the client's property #{property} to 0 for #{ms} ms, and then back" do
      {zone, medic} = medic(5_201)
      cast(zone, medic, {:spell4, @spell}, medic)

      assert [{on, +0.0}, {off, 1.0}] = speeds(@ms + 3_000, 5_201, medic, @property)
      # The zone takes auras off at its tick, and a busy machine is late with both.
      assert off - on >= @ms / 2 and off - on <= @ms + 2_500, "held for #{off - on} ms"
    end
  end

  # The speeds the client is told, to two places.
  defp told(ms, id, unit),
    do: for({_at, value} <- speeds(ms, id, unit, @speed), do: Float.round(value, 2))

  # 35225 adds 0.12 to the speed for 10 s, 41551 (Urgency) 0.2 for 5 s: flat amounts, after the multipliers.
  @potion 35_225
  @urgency 41_551

  test "a speed potion adds nothing to a player an Eldan teleporter holds, and is back after it" do
    {zone, medic} = medic(5_202)
    cast(zone, medic, {:spell4, @potion}, medic, 1)
    assert told(500, 5_202, medic) == [1.12]
    cast(zone, medic, {:spell4, 29_073}, medic, 2)
    assert told(4_000, 5_202, medic) == [0.0, 1.12]
  end

  test "Urgency cast while Extricate holds its Medic moves nobody, and both bonuses are back after it" do
    {zone, medic} = medic(5_203)
    cast(zone, medic, {:spell4, @potion}, medic, 1)
    assert told(500, 5_203, medic) == [1.12]
    cast(zone, medic, {:spell4, 59_847}, medic, 2)
    cast(zone, medic, {:spell4, @urgency}, medic, 3)
    assert told(3_000, 5_203, medic) == [0.0, 0.0, 1.32]
  end

  defp modifier(row_id, spell) do
    row = Enum.find(Store.get_spell4_effects(spell), &(&1.id == row_id))
    PropertyModifiers.from_effect(row)
  end

  test "a speed buff does not free a unit held at 0" do
    hold = %{modifier: modifier(95_644, 42_241)}
    faster = %{modifier: %{hold.modifier | percentage: 1.5} |> Map.delete(:zero)}

    for auras <- [[hold, faster], [faster, hold]],
        do: assert(PropertyModifiers.apply(%{@speed => 1.0}, auras, 50)[@speed] == 0.0)

    assert PropertyModifiers.apply(%{@speed => 1.0}, [faster], 50)[@speed] == 1.5
  end

  test "rows with no value on other properties are read as before" do
    # Sprint stops Endurance's regeneration by a rule of its own (`Zone.Mobility.regen_blocked/1`).
    rows =
      for row <- Store.get_spell4_effects(1_316),
          row.effectType == 11,
          do: PropertyModifiers.from_effect(row)

    assert rows != []

    for m <- rows, m.property != @speed do
      refute Map.get(m, :zero, false)
    end

    for m <- rows, m.property == @speed do
      refute Map.get(m, :zero, false), "Sprint would stop its player"
    end
  end
end
