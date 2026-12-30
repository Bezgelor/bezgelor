defmodule BezgelorWorld.Spell.NullifierFieldTicksTest do
  @moduledoc """
  The Medic's Nullifier deals damage while its field stands (reports 605, 1089, 1718, 1880).

  Client data: the field 58868 (6 s) puts a periodic proxy on the foes it covers (effect
  141450, every 1 s), which casts the Affliction 77099 (effect 200387: damage every 1 s for
  2 s). The tooltip (text 574032) says the Affliction is applied every second and deals its
  damage every second. The renewal comes as often as the damage tick, and each renewal
  used to start the tick over, so the damage hardly ever came.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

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
      periodic: %{tick_ms: 1_000}
    }
  end

  defp rage(cast_id, unique_id) do
    %{
      affliction(cast_id, unique_id)
      | effect_id: 210_337,
        spell4_id: 79_757,
        type: 26,
        duration: 0,
        periodic: %{tick_ms: 250}
    }
  end

  test "a renewal does not put off the damage tick that is waiting" do
    {auras, _} = Auras.add(Auras.new(), affliction(1, 10), 0)
    {auras, _} = Auras.add(auras, affliction(2, 11), 990)

    assert {auras, [%{effect_unique_id: 11}]} = Auras.advance_ticks(auras, 1_000)
    assert [%{next_tick_at: 2_000, expires_at: 2_990}] = Map.values(auras)
  end

  test "Rage keeps its matching drain cadence" do
    previous = rage(1, 10)
    {auras, _} = Auras.add(Auras.new(), previous, 0)
    {auras, _} = Auras.add(auras, %{previous | effect_unique_id: 11, cast_id: 2}, 200)

    assert {_, [%{effect_unique_id: 11}]} = Auras.advance_ticks(auras, 250)
  end

  test "a different effect row or interval starts a fresh tick" do
    previous = affliction(1, 10)
    replacement = affliction(2, 11)

    for {aura, expected} <- [
          {%{replacement | effect_id: previous.effect_id + 1}, 1_990},
          {%{replacement | periodic: %{tick_ms: 1_500}}, 2_490}
        ] do
      {auras, _} = Auras.add(Auras.new(), previous, 0)
      {auras, _} = Auras.add(auras, aura, 990)

      assert [%{effect_unique_id: 11, next_tick_at: ^expected}] = Map.values(auras)
      assert {_, []} = Auras.advance_ticks(auras, 1_000)
    end
  end

  test "Rage does not inherit a tick from a different interval" do
    previous = rage(1, 10)
    replacement = %{previous | effect_unique_id: 11, cast_id: 2, periodic: %{tick_ms: 500}}
    {auras, _} = Auras.add(Auras.new(), previous, 0)
    {auras, _} = Auras.add(auras, replacement, 200)

    assert [%{effect_unique_id: 11, next_tick_at: 700}] = Map.values(auras)
    assert {_, []} = Auras.advance_ticks(auras, 250)
  end

  test "another Medic replacing a shared Affliction starts a fresh tick" do
    {auras, _} = Auras.add(Auras.new(), affliction(1, 10), 0)
    {auras, _} = Auras.add(auras, %{affliction(2, 11) | caster_guid: 2}, 990)

    assert [%{effect_unique_id: 11, caster_guid: 2, next_tick_at: 1_990}] = Map.values(auras)
    assert {_, []} = Auras.advance_ticks(auras, 1_000)
  end

  test "Ignite does not inherit a tick that fell after the old expiry" do
    # Build 16042: Spell4 34754, row 77498, a 1 s tick and a 7.25 s duration.
    ignite = %{affliction(1, 10) | effect_id: 77_498, spell4_id: 34_754, duration: 7_250}
    {auras, _} = Auras.add(Auras.new(), ignite, 0)

    auras =
      Enum.reduce(1..7, auras, fn tick, auras ->
        {auras, [%{effect_unique_id: 10}]} = Auras.advance_ticks(auras, tick * 1_000)
        auras
      end)

    assert [%{next_tick_at: 8_000, expires_at: 7_250}] = Map.values(auras)
    {auras, _} = Auras.add(auras, %{ignite | cast_id: 2, effect_unique_id: 11}, 7_251)

    assert [%{effect_unique_id: 11, next_tick_at: 8_251}] = Map.values(auras)
    assert {_, []} = Auras.advance_ticks(auras, 8_000)
  end

  test "a first application still waits one tick" do
    {auras, _} = Auras.add(Auras.new(), affliction(1, 10), 500)
    assert [%{next_tick_at: 1_500}] = Map.values(auras)
  end

  test "Nullifier damages a foe in its field about once a second" do
    {zone, world_id} = start_zone()
    player = enter_player(zone, 1, position: @pos, health: 100_000, class: 4, level: 20)
    mob = spawn_creature(world_id, ahead(@pos, 0.0, 8.0), health: 100_000, level: 20)
    for vital <- 0..20, do: Instance.change_vital(zone, player, vital, 1000)

    Instance.cast_spell(zone, player, %{spell4_id: @nullifier, target_id: mob, client_cast_id: 1})

    # The field stands 6 s: its Affliction first lands as the field does and first damages after 1 s,
    # so by 5.5 s it has damaged at 1, 2, 3, 4 and 5 s. Three is asked, for a loaded host.
    hits = hits(zone, mob, System.monotonic_time(:millisecond) + 5_500, [100_000])
    assert hits >= 3, "Nullifier damaged only #{hits} times in 5.5 s"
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
