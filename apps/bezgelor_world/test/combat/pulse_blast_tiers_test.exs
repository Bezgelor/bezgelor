defmodule BezgelorWorld.Combat.PulseBlastTiersTest do
  @moduledoc """
  Pulse Blast's displayed Tier 4 and Tier 8, in a real zone instance. The client's tier texts name
  what each gives, and no Spell4Effects row of the ability casts it (`Spell.DesignedLinks`):

    * Tier 4, text 491161: "While between 30 and 70 Volatility, generate an additional
      $(eff=178842.data01rawint) Volatility", the one row of 70453. Its caster prerequisite 38896 is
      29786 (in combat, Volatility 30 to 70) or an aura of Spell4Group 503 (47860, 51513).
    * Tier 8, text 491180: "Empower: Increases outgoing damage by $(eff=178844.data03pct) for
      $(eff=178844.durationMS)s", a row of 42277 ("Engineer - Pulse Blast - T8 Buff").

  Displayed Tier N is Spell4 tier index N + 1. The Engineers of one test stand 100 m apart, each
  with a creature of its own, and blast at the same time.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{DesignedLinks, Prerequisite, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @engineer 2
  @volatility 6
  @damage_base 22_522

  # Pulse Blast by displayed tier.
  @t0 42_276
  @t3 56_139
  @t4 56_140
  @t7 56_143
  @t8 56_144

  @add_15 42_148
  @add_5 70_453
  @empower 42_277
  @suit_aura 47_860
  # Damage dealt, by damage type.
  @dealt [141, 142, 143]

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  test "Tier 4 adds 5 Volatility from 30 through 70, and only there", ctx do
    cases = [
      {@t4, 10, 15},
      # The blast's own 15 brings these two into the range; the blast found them below it.
      {@t4, 20, 15},
      {@t4, 29, 15},
      {@t4, 30, 20},
      {@t4, 50, 20},
      {@t4, 70, 20},
      {@t4, 71, 15}
    ]

    assert gains(ctx, cases) == cases
  end

  test "below Tier 4 there is no extra Volatility in the range; Tier 8 keeps it", ctx do
    cases = [{@t0, 50, 15}, {@t3, 50, 15}, {@t7, 50, 20}, {@t8, 50, 20}, {@t8, 10, 15}]
    assert gains(ctx, cases) == cases
  end

  # The suit aura ticks Volatility of its own, so its half of the condition is checked on the row.
  test "the client's row for the extra 5: in combat from 30 through 70, or under a suit aura" do
    assert [%{dataBits00: @volatility, dataBits01: 5, prerequisiteIdCasterApply: id}] =
             Store.get_spell4_effects(@add_5)

    met? = fn volatility, extra ->
      unit = %{
        class: @engineer,
        vitals: %{@volatility => volatility},
        in_combat?: true,
        auras: []
      }

      Prerequisite.met?(id, Map.merge(unit, extra))
    end

    assert Enum.filter([0, 29, 30, 70, 71, 100], &met?.(&1, %{})) == [30, 70]
    refute met?.(50, %{in_combat?: false})
    assert met?.(10, %{auras: [@suit_aura]})
  end

  test "Tier 8 gives the Engineer one Empower of 9.5% for 6 s, renewed by the next blast", ctx do
    [t4, t7, t8] = for n <- 1..3, do: fighter(ctx, n)
    before = dealt(ctx, t8)

    for _press <- 1..2 do
      blast(ctx, [{t4, @t4}, {t7, @t7}, {t8, @t8}])

      assert auras(ctx, t4, @empower) == []
      assert auras(ctx, t7, @empower) == []

      buff = auras(ctx, t8, @empower)
      assert Enum.sort(for a <- buff, do: a.effect_id) == [178_844, 178_846, 178_847]
      assert Enum.all?(buff, &(&1.duration == 6_000))

      for {base, now} <- Enum.zip(before, dealt(ctx, t8)),
          do: assert_in_delta(now, base * 1.095, 0.0001)
    end
  end

  test "each blast casts its bonuses once, at itself", ctx do
    fighter = fighter(ctx, 1)
    set_volatility(ctx, fighter, 50)
    flush_sent()
    blast(ctx, [{fighter, @t8}])

    started =
      for {:server_spell_start, bin} <- collect(0, fighter.id),
          %{caster_id: caster, spell4_id: id} = SpellPacketDecode.start(bin),
          caster == fighter.guid,
          do: id

    assert Enum.sort(started -- [@t8, 56_152]) == Enum.sort([@add_15, @add_5, @empower])
  end

  test "a blast at nothing, out of combat, builds nothing in the range", ctx do
    fighter = fighter(ctx, 1, creature: false)
    set_volatility(ctx, fighter, 50)
    blast(ctx, [{fighter, @t8}])

    refute MapSet.member?(zone_state(ctx.zone).players_in_combat, fighter.guid)
    # It may have started to drain; it has not grown.
    assert volatility(ctx, fighter) <= 50
  end

  test "the bonuses go with the damage spell's tier index, 5 and 9 up" do
    for tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(@damage_base, tier)
      linked = DesignedLinks.on_finish(spell4)

      assert @add_15 in linked
      assert @add_5 in linked == tier >= 5, "tier index #{tier}: #{inspect(linked)}"
      assert @empower in linked == tier >= 9, "tier index #{tier}: #{inspect(linked)}"
    end
  end

  # -- the Engineers ---------------------------------------------------------------------------

  # `{Pulse Blast, Volatility before, Volatility gained}` for each case.
  defp gains(ctx, cases) do
    fighters =
      for {{spell4, start, _gain}, n} <- Enum.with_index(cases, 1),
          do: {fighter(ctx, n), spell4, start}

    for {fighter, _, start} <- fighters, do: set_volatility(ctx, fighter, start)
    blast(ctx, for({fighter, spell4, _} <- fighters, do: {fighter, spell4}))

    for {fighter, spell4, start} <- fighters,
        do: {spell4, start, round(volatility(ctx, fighter)) - start}
  end

  defp fighter(ctx, n, opts \\ []) do
    id = 8_100 + n
    position = {1000.0 + 100.0 * n, 10.0, 1000.0}

    guid =
      enter_player(ctx.zone, id,
        class: @engineer,
        level: 50,
        position: position,
        health: 1_000_000
      )

    target =
      if Keyword.get(opts, :creature, true) do
        target = spawn_creature(ctx.world_id, ahead(position, 0.0, 4.0), health: 50_000_000)
        Instance.set_target(ctx.zone, guid, target)
        target
      else
        0
      end

    %{id: id, guid: guid, target: target}
  end

  # The blast goes off at 1250 ms; its damage spell's three hits and the bonuses follow.
  defp blast(ctx, presses) do
    for {fighter, spell4} <- presses,
        do: cast(ctx.zone, fighter.guid, {:spell4, spell4}, fighter.target)

    Process.sleep(2_500)
  end

  defp info(ctx, fighter), do: zone_state(ctx.zone).player_info[fighter.guid]
  defp volatility(ctx, fighter), do: Vital.value(info(ctx, fighter), @volatility)

  defp set_volatility(ctx, fighter, value) do
    Instance.change_vital(ctx.zone, fighter.guid, @volatility, value - volatility(ctx, fighter))
    assert volatility(ctx, fighter) == value
  end

  defp auras(ctx, fighter, spell4_id) do
    auras = Map.values(Map.get(info(ctx, fighter), :auras) || %{})
    for %{spell4_id: ^spell4_id} = aura <- auras, do: aura
  end

  defp dealt(ctx, fighter) do
    properties = PlayerResources.effective_properties(info(ctx, fighter))
    for property <- @dealt, do: Map.get(properties, property, 1.0)
  end
end
