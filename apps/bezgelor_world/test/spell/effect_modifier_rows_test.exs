defmodule BezgelorWorld.Spell.ShockPulseAbsorbTest do
  @moduledoc """
  GitHub #2911: Shock Pulse's tier 8, "Each beam that hits increases absorption effects you apply by ..
  for 4s, stacks .. times" (text 490324), changed nothing.

  Client data: its last rank (Spell4 55774) casts 70449 on the Engineer. The one row of 70449, 178836, is a
  ModifySpellEffect (type 56) on the Absorption rows (type 29) of spell group 750, and its
  Spell4EffectModification row 650 adds 0.1 to their dataBits00, not above 5.0. Those 23 rows all hold 1.0
  there and no flat amount.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties, SpellModification}

  @me 0x2000_0001
  @buff 70_449
  @row 178_836
  # Personal Defense Unit's absorb: rank 1 is in group 750, rank 9 (55754) is not.
  @absorb 49_506
  @absorb_outside 55_754

  test "each stack adds a tenth to an absorb of the group" do
    plain = absorb(@absorb, [])
    assert plain > 1_000

    for stacks <- 1..3 do
      assert_in_delta absorb(@absorb, [{@row, stacks}]), plain * (1 + 0.1 * stacks), 1.0
    end
  end

  test "the row's bound holds: not above 5 times" do
    assert_in_delta absorb(@absorb, [{@row, 60}]), absorb(@absorb, []) * 5, 1.0
  end

  test "an absorb outside the group, and the group's own under another row, stay as they were" do
    refute 750 in Store.get_spell4_groups(@absorb_outside)
    assert absorb(@absorb_outside, [{@row, 3}]) == absorb(@absorb_outside, [])
    # Atomic Slash's row, on the Damage rows of group 666.
    assert absorb(@absorb, [{231_845, 2}]) == absorb(@absorb, [])
  end

  test "the row reaches no effect of another type" do
    {:ok, row} = Store.get(:spell4_effects, 117_263)
    as_heal = %{row | effectType: 10}
    assert SpellModification.effect(as_heal, engineer([{@row, 3}])) == as_heal
  end

  test "the buff lands on the Engineer for 4 s and stacks to 3" do
    auras =
      Enum.reduce(1..4, %{}, fn n, auras ->
        assert [aura] = own_auras(@buff, engineer([]))
        assert aura.duration == 4_000
        {auras, _events} = Auras.add(auras, %{aura | cast_id: n}, n)
        assert SpellModification.auras(Map.values(auras)) == [{@row, min(n, 3)}]
        auras
      end)

    {left, _events} = Auras.expire(auras, 4 + 4_000)
    assert left == %{}
  end

  defp absorb(spell4_id, mods) do
    assert [%{absorb: amount}] = own_auras(spell4_id, engineer(mods))
    amount
  end

  # The auras a cast of the spell puts on its caster.
  defp own_auras(spell4_id, unit) do
    request = %{spell4_id: spell4_id, user_initiated: false, target_id: @me}
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    {:schedule, delay, id} = List.keyfind(actions, :schedule, 0)
    {_caster, actions} = Caster.execute(caster, id, unit, delay, world(unit))
    for {:apply_aura, @me, aura} <- actions, do: aura
  end

  defp world(unit) do
    %{
      units_near: fn _position, _radius -> [unit] end,
      unit: fn guid -> if guid == @me, do: unit end,
      random: fn _low, _high -> 100 end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  defp engineer(spell_mods) do
    %{
      guid: @me,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(2, 50),
      alive?: true,
      class: 2,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: [],
      spell_mods: spell_mods
    }
  end
end

defmodule BezgelorWorld.Spell.ShockPulseAbsorbZoneTest do
  @moduledoc "Shock Pulse's tier 8 in a zone: its beams, the buff's stacks, the absorb they raise, and their end."
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.DamageCalculator
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @shock_pulse_t7 55_773
  @shock_pulse_t8 55_774
  @buff 70_449
  @row 178_836
  @absorb 49_506
  @absorb_row 117_263

  setup do
    {zone, world_id} = start_zone()
    player = enter_player(zone, 2_912, position: @pos, health: 1_000_000, class: 2, level: 50)
    {:ok, zone: zone, player: player, mob: still_target(zone, world_id)}
  end

  test "three beams bring three stacks, an absorb is 30% larger, and 4 s later it is not", ctx do
    fire(ctx, @shock_pulse_t8)

    # The buff lasts 4 s from the last beam, so the absorb is cast as soon as the third stack is on.
    eventually(
      fn -> unit(ctx).spell_mods == [{@row, 3}] end,
      15_000,
      "three beams did not bring three stacks of #{@buff}"
    )

    assert_scaled(ctx, 1.3)

    eventually(fn -> @buff not in aura_spells(ctx) end, 6_000, "the buff never ran out")
    assert unit(ctx).spell_mods == []
    assert_scaled(ctx, 1.0)
  end

  test "the rank below brings no buff", ctx do
    before = health(ctx)
    fire(ctx, @shock_pulse_t7)
    eventually(fn -> health(ctx) < before end, 15_000, "Shock Pulse hit nothing")
    settle(ctx, health(ctx))
    refute @buff in aura_spells(ctx)
    assert_scaled(ctx, 1.0)
  end

  # The absorb is `scale` times the formula's value, within its variance (95 to 103%).
  defp assert_scaled(ctx, scale) do
    {:ok, row} = Store.get(:spell4_effects, @absorb_row)
    base = DamageCalculator.base_damage(unit(ctx), unit(ctx), row)
    last = Enum.max([0 | for(a <- absorbs(ctx), do: a.effect_unique_id)])
    cast(ctx.zone, ctx.player, {:spell4, @absorb}, ctx.player, System.unique_integer([:positive]))

    new = fn -> Enum.filter(absorbs(ctx), &(&1.effect_unique_id > last)) end
    eventually(fn -> new.() != [] end, 5_000, "the absorb never landed")
    [%{absorb: amount}] = new.()

    assert amount >= trunc(base * 0.95 * scale) - 1 and amount <= base * 1.03 * scale + 1,
           "an absorb of #{amount}, not #{scale} times #{base}"
  end

  defp absorbs(ctx), do: Enum.filter(auras(ctx), &(&1.spell4_id == @absorb))
  defp aura_spells(ctx), do: Enum.map(auras(ctx), & &1.spell4_id)

  defp auras(ctx),
    do: Map.values(Map.get(zone_state(ctx.zone).player_info[ctx.player], :auras) || %{})

  defp unit(%{zone: {world_id, instance}, player: player}),
    do: Instance.spell_world(:sys.get_state(Instance.via_tuple(world_id, instance))).unit.(player)

  defp fire(ctx, rank),
    do: cast(ctx.zone, ctx.player, {:spell4, rank}, ctx.mob, System.unique_integer([:positive]))

  # Until no beam has landed for 800 ms.
  defp settle(ctx, health) do
    Process.sleep(800)

    case health(ctx) do
      ^health -> :ok
      lower -> settle(ctx, lower)
    end
  end

  defp health(ctx), do: creature(ctx.zone, ctx.mob).entity.health

  # A target 4 m ahead that neither moves nor fights back (as in `Spell.ShockPulseT4Test`).
  defp still_target(zone, world_id) do
    spot = ahead(@pos, 0.0, 4.0)
    mob = spawn_creature(world_id, spot, health: 50_000_000, level: 50)

    :ok =
      Instance.update_creature(zone, mob, fn creature ->
        creature
        |> put_in([:entity, Access.key!(:position)], spot)
        |> Map.merge(%{move: nil, auto_attack: false})
      end)

    mob
  end
end
