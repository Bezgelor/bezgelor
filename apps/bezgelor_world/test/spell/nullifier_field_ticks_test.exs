defmodule BezgelorWorld.Spell.NullifierFieldTicksTest do
  @moduledoc """
  The Medic's Nullifier deals damage while its field stands (reports 605, 1089, 1718, 1880).

  Client data: the field 58868 (6 s) puts a periodic proxy on the foes it covers (effect
  141450, every 1 s), which casts the Affliction 77099 (effect 200387: damage every 1 s for
  2 s). The tooltip (text 574032) says the Affliction is applied every second and deals its
  damage every second. The renewal comes as often as the damage tick. The Affliction's row has
  no delay, so each renewal ticks as it lands (`Spell.TickTimes`); while it waited one tick
  first, each renewal put the damage off.

  These tests used to state that a renewal keeps the tick that was waiting. The retail logs
  show none of that for a player's effect: a refresh ticks at once and starts the schedule anew.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @nullifier 70_757
  @affliction 77_099

  defp affliction(cast_id, unique_id) do
    %{
      effect_unique_id: unique_id,
      effect_id: 200_387,
      spell4_id: @affliction,
      type: 8,
      cast_id: cast_id,
      caster_guid: 1,
      duration: 2_000,
      # What a field's pulse casts.
      periodic_origin: true,
      periodic: periodic(@affliction, 200_387, 1_000)
    }
  end

  defp periodic(spell4_id, row, tick_ms, caster \\ %{guid: 1, type: :player}) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    {:ok, effect} = Store.get(:spell4_effects, row)
    %{tick_ms: tick_ms, effect: effect, spell4: spell4, caster: caster}
  end

  defp rage(cast_id, unique_id) do
    %{
      affliction(cast_id, unique_id)
      | effect_id: 210_337,
        spell4_id: 79_757,
        type: 26,
        duration: 0,
        periodic: periodic(79_757, 210_337, 250)
    }
  end

  test "a first application ticks as it lands" do
    {auras, _} = Auras.add(Auras.new(), affliction(1, 10), 500)
    assert [%{next_tick_at: 500}] = Map.values(auras)
  end

  test "a renewal ticks at once and starts the schedule anew" do
    {auras, _} = Auras.add(Auras.new(), affliction(1, 10), 0)
    {auras, [_]} = Auras.advance_ticks(auras, 0)
    {auras, _} = Auras.add(auras, affliction(2, 11), 400)

    assert {auras, [%{effect_unique_id: 11}]} = Auras.advance_ticks(auras, 400)
    assert [%{next_tick_at: 1_400, expires_at: 2_400}] = Map.values(auras)
  end

  # The field's pulse and the Affliction's tick fall in the same sweep of the zone.
  test "a renewal in the very moment of a tick adds none" do
    {auras, _} = Auras.add(Auras.new(), affliction(1, 10), 0)
    {auras, [_]} = Auras.advance_ticks(auras, 0)
    {auras, [_]} = Auras.advance_ticks(auras, 1_000)
    {auras, _} = Auras.add(auras, affliction(2, 11), 1_003)

    assert {auras, []} = Auras.advance_ticks(auras, 1_250)
    assert [%{next_tick_at: 2_000, expires_at: 3_003}] = Map.values(auras)
  end

  # The zone sweeps every 250 ms, and a sweep takes its time: the pulse may land well after the tick was due.
  test "a renewal in a late and slow sweep adds no tick either" do
    {auras, _} = Auras.add(Auras.new(), affliction(1, 10), 0)
    {auras, [_]} = Auras.advance_ticks(auras, 0)
    {auras, [_]} = Auras.advance_ticks(auras, 1_180)
    {auras, _} = Auras.add(auras, affliction(2, 11), 1_270)
    assert [%{next_tick_at: 2_000}] = Map.values(auras)
  end

  test "a player's own renewal ticks at once, however soon after a tick" do
    own = &Map.delete(affliction(&1, 10 + &1), :periodic_origin)
    {auras, _} = Auras.add(Auras.new(), own.(1), 0)
    {auras, [_]} = Auras.advance_ticks(auras, 0)
    {auras, _} = Auras.add(auras, own.(2), 40)
    assert [%{next_tick_at: 40}] = Map.values(auras)
  end

  # 9 ticks for a foe who stands in the whole field: 7 pulses, and the last Affliction's other two.
  test "seven pulses a second apart make nine ticks" do
    {_, at} =
      Enum.reduce(0..12_000//250, {Auras.new(), []}, fn sweep, {auras, at} ->
        {auras, due} = Auras.advance_ticks(auras, sweep)

        auras =
          if sweep <= 6_000 and rem(sweep, 1_000) == 0,
            do: auras |> Auras.add(affliction(sweep, 100 + sweep), sweep + 3) |> elem(0),
            else: auras

        {auras, at ++ Enum.map(due, fn _ -> sweep end)}
      end)

    assert length(at) == 9, "the Affliction ticked at #{inspect(at)}"
  end

  # Augmented Blade casts a new stack each second (79753), and the stacks drain every 250 ms.
  test "a new stack of Rage keeps the cadence of the drain" do
    previous = rage(1, 10)
    {auras, _} = Auras.add(Auras.new(), previous, 0)
    {auras, [_]} = Auras.advance_ticks(auras, 0)
    renewed = &%{previous | effect_unique_id: &1, cast_id: &1}

    {between, _} = Auras.add(auras, renewed.(11), 200)
    assert [%{effect_unique_id: 11, next_tick_at: 250}] = Map.values(between)

    {auras, [_]} = Auras.advance_ticks(auras, 250)
    {auras, _} = Auras.add(auras, renewed.(12), 252)
    assert [%{next_tick_at: 500}] = Map.values(auras)
  end

  test "another Medic replacing a shared Affliction ticks at once" do
    {auras, _} = Auras.add(Auras.new(), affliction(1, 10), 0)
    {auras, [_]} = Auras.advance_ticks(auras, 0)
    {auras, _} = Auras.add(auras, %{affliction(2, 11) | caster_guid: 2}, 990)

    assert [%{effect_unique_id: 11, caster_guid: 2, next_tick_at: 990}] = Map.values(auras)
  end

  # What the rule was for everybody, and still is for a creature's.
  test "a creature's renewal keeps the tick that is waiting" do
    creature = &Map.update!(&1, :periodic, fn p -> %{p | caster: %{guid: 1, type: :creature}} end)
    {auras, _} = Auras.add(Auras.new(), creature.(affliction(1, 10)), 0)
    assert [%{next_tick_at: 1_000}] = Map.values(auras)
    {auras, _} = Auras.add(auras, creature.(affliction(2, 11)), 990)

    assert {auras, [%{effect_unique_id: 11}]} = Auras.advance_ticks(auras, 1_000)
    assert [%{next_tick_at: 2_000, expires_at: 2_990}] = Map.values(auras)

    # Not of another row or another interval.
    for {aura, expected} <- [
          {%{affliction(3, 12) | effect_id: 1}, 2_100},
          {put_in(affliction(3, 12).periodic.tick_ms, 1_500), 2_600}
        ] do
      {auras, _} = Auras.add(auras, creature.(aura), 1_100)
      assert [%{effect_unique_id: 12, next_tick_at: ^expected}] = Map.values(auras)
    end
  end

  test "Ignite ticks eight times in its 7.25 s, and a new one after its end starts at once" do
    # Build 16042: Spell4 34754, row 77498, a 1 s tick and a 7.25 s duration.
    ignite = %{
      affliction(1, 10)
      | effect_id: 77_498,
        spell4_id: 34_754,
        duration: 7_250,
        periodic: periodic(34_754, 77_498, 1_000)
    }

    # (a player's own hit, no field's pulse)
    ignite = Map.delete(ignite, :periodic_origin)

    {auras, _} = Auras.add(Auras.new(), ignite, 0)

    auras =
      Enum.reduce(0..7, auras, fn tick, auras ->
        {auras, [%{effect_unique_id: 10}]} = Auras.advance_ticks(auras, tick * 1_000)
        auras
      end)

    assert {_, []} = Auras.advance_ticks(auras, 8_000)
    assert [%{next_tick_at: 8_000, expires_at: 7_250}] = Map.values(auras)
    {auras, _} = Auras.add(auras, %{ignite | cast_id: 2, effect_unique_id: 11}, 7_251)
    assert [%{effect_unique_id: 11, next_tick_at: 7_251}] = Map.values(auras)
  end

  test "Nullifier damages a foe in its field about once a second" do
    {zone, world_id} = start_zone()
    player = enter_player(zone, 1, position: @pos, health: 100_000, class: 4, level: 20)
    mob = spawn_creature(world_id, ahead(@pos, 0.0, 8.0), health: 100_000, level: 20)
    for vital <- 0..20, do: Instance.change_vital(zone, player, vital, 1000)

    Instance.cast_spell(zone, player, %{spell4_id: @nullifier, target_id: mob, client_cast_id: 1})

    # The field stands 6 s: its Affliction lands as the field does and damages at once, so by 5.5 s it has
    # damaged at 0, 1, 2, 3, 4 and 5 s. Three is asked, for a loaded host. Were each pulse to add a tick to
    # the one of its moment, it would be about eleven.
    hits = hits(zone, mob, System.monotonic_time(:millisecond) + 5_500, [100_000])
    assert hits >= 3, "Nullifier damaged only #{hits} times in 5.5 s"
    assert hits <= 7, "Nullifier damaged #{hits} times in 5.5 s"
    assert_consistent(zone)
  end

  # How often the creature's health fell before the deadline.
  defp hits(zone, mob, deadline, seen) do
    seen = Enum.dedup(seen ++ [creature(zone, mob).entity.health])

    if System.monotonic_time(:millisecond) > deadline do
      length(seen) - 1
    else
      Process.sleep(50)
      hits(zone, mob, deadline, seen)
    end
  end
end
