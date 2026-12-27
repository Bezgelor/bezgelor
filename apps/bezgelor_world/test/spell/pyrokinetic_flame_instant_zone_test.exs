defmodule BezgelorWorld.Spell.PyrokineticFlameInstantZoneTest do
  @moduledoc """
  Pyrokinetic Flame is instant at 3 Psi Points (GitHub #2911). The Esper's On Start passive (75261) holds the
  Proc row 205153 (trigger 87) that casts "is now instant" (78231); the buff's ModifySpell row 205149 takes the
  1.25 s off the cast. The Psi Points here come from Telekinetic Strikes, and the passive from entering the zone.
  `TierSpellModsTest` has the rows on their own.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorDb.ActionSets
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.Procs
  alias BezgelorWorld.Zone.SpecHooks

  @pos {1000.0, 10.0, 1000.0}
  @esper 3
  @telekinetic_strike 19_102
  @pyrokinetic_flame 22_282
  @on_start 75_261
  @instant 78_231
  @instant_row 205_153
  # Tier 8 Incapacitate's Blind on an interrupt (`IncapacitateBlindTest`).
  @blind_row 194_025
  @psi 6

  setup do
    # The class passives are off in the tests' config; this one is about the Esper's.
    before = Application.get_env(:bezgelor_world, :innate_passives)
    Application.put_env(:bezgelor_world, :innate_passives, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, before) end)

    {zone, world_id} = start_zone()
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 5.0), health: 10_000_000, level: 50)
    {:ok, zone: zone, foe: foe}
  end

  defp enter(ctx, id, class, abilities) do
    slots = abilities |> Enum.with_index() |> Map.new(fn {base, slot} -> {slot, base} end)
    set = %{ActionSets.empty_set() | slots: slots}
    :ok = Persistence.save(id, %{ActionSets.new_state() | sets: %{0 => set}})
    on_exit(fn -> Persistence.reset(id) end)

    enter_player(ctx.zone, id,
      class: class,
      level: 50,
      position: @pos,
      health: 1_000_000,
      report: false
    )
  end

  defp esper(ctx, id, abilities \\ [@telekinetic_strike, @pyrokinetic_flame]) do
    guid = enter(ctx, id, @esper, abilities)

    eventually(
      fn -> has?(ctx, guid, @on_start) end,
      3_000,
      "the Esper's On Start passive never came on"
    )

    guid
  end

  defp info(ctx, guid), do: zone_state(ctx.zone).player_info[guid]
  defp auras(ctx, guid), do: Map.values(Map.get(info(ctx, guid), :auras) || %{})
  defp has?(ctx, guid, spell4_id), do: Enum.any?(auras(ctx, guid), &(&1.spell4_id == spell4_id))
  defp psi(ctx, guid), do: info(ctx, guid).vitals[@psi] || 0

  defp ready(ctx, guid) do
    eventually(
      fn ->
        now = System.monotonic_time(:millisecond)
        Enum.all?(Map.values(info(ctx, guid).caster.global_cooldowns), &(&1 <= now))
      end,
      5_000,
      "the global cooldown never ended"
    )
  end

  # Telekinetic Strikes until the Esper has `points` Psi Points.
  defp build(ctx, guid, points) do
    for n <- 1..points do
      ready(ctx, guid)
      cast(ctx.zone, guid, @telekinetic_strike, ctx.foe, n)

      eventually(
        fn -> psi(ctx, guid) >= n end,
        4_000,
        "Telekinetic Strike #{n} gave no Psi Point"
      )
    end

    assert psi(ctx, guid) == points
  end

  # The ms from the press of Pyrokinetic Flame to its Psi Point, which comes as the cast executes.
  defp flame_ms(ctx, guid) do
    ready(ctx, guid)
    before = psi(ctx, guid)
    pressed = System.monotonic_time(:millisecond)
    cast(ctx.zone, guid, @pyrokinetic_flame, ctx.foe, 50)

    eventually(
      fn -> psi(ctx, guid) == before + 1 end,
      4_000,
      "Pyrokinetic Flame gave no Psi Point"
    )

    System.monotonic_time(:millisecond) - pressed
  end

  test "three Telekinetic Strikes make Pyrokinetic Flame instant", ctx do
    guid = enter(ctx, 88_201, @esper, [@telekinetic_strike, @pyrokinetic_flame])
    build(ctx, guid, 3)

    eventually(
      fn -> has?(ctx, guid, @instant) end,
      1_000,
      "no buff #{@instant} at 3 Psi Points"
    )

    assert flame_ms(ctx, guid) < 700
  end

  test "at 2 Psi Points it keeps its 1.25 s cast", ctx do
    guid = esper(ctx, 88_202)
    build(ctx, guid, 2)
    refute has?(ctx, guid, @instant)
    assert flame_ms(ctx, guid) >= 1_200
  end

  test "3 Psi Points give no buff while Pyrokinetic Flame is not on the action set", ctx do
    guid = esper(ctx, 88_203, [@telekinetic_strike])
    build(ctx, guid, 3)
    Process.sleep(300)
    refute has?(ctx, guid, @instant)
  end

  test "another class does not enter with the Esper's passive", ctx do
    guid = enter(ctx, 88_204, 1, [])
    eventually(fn -> has?(ctx, guid, 46_707) end, 3_000, "the Warrior's On Start never came on")
    refute has?(ctx, guid, @on_start)
  end

  test "of the passive's procs, only the Pyrokinetic Flame and Incapacitate rows listen", ctx do
    assert @on_start in SpecHooks.aura_spells(%{class: @esper}, ActionSets.new_state(), 50)

    guid = esper(ctx, 88_205)
    # The passive's Proxy row casts 29461, whose procs come with it.
    eventually(fn -> has?(ctx, guid, 29_461) end, 2_000, "the passive's Proxy never came on")

    procs =
      for %{proc: %{}} = aura <- auras(ctx, guid), aura.spell4_id in [@on_start, 29_461], do: aura

    rows = Enum.map(procs, & &1.effect_id)

    assert Enum.sort(rows) == [
             51_762,
             51_823,
             51_829,
             51_830,
             194_025,
             200_694,
             201_501,
             @instant_row
           ]

    listening = for aura <- procs, Procs.listens?(aura), do: aura.effect_id
    assert Enum.sort(listening) == [@blind_row, @instant_row]
  end
end
