defmodule BezgelorWorld.Combat.VolatileInjectionT4Test do
  @moduledoc """
  Volatile Injection's fourth tier (Engineer, Spell4Base 25951): "While between ? and ? Volatility, you gain an
  Empower" (83154, 8% Multi-Hit Chance).

  From tier 4 (Spell4 55191 to 55195) the cast proxies a listener on the Engineer (84001, 84003 to 84006) that lasts as
  long as the ability's own buffs, 15 s at tier 4 to 20 s at tier 8. Its Proc row acts on trigger 87 (a vital changed)
  under prerequisite 38897, Volatility from 30 to 70. The Empower has no duration: its persistence 39109 is
  38897 and a spell of group 673 the Engineer put on themself (the ability's own buffs and its listener, which last
  equally long), so it ends with the range or with the ability.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Procs, Vital}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @engineer 2
  @volatility 6
  @multi_hit_chance 154

  @tier_0 41_756
  @tier_3 55_190
  @tier_4 55_191
  @tier_8 55_195
  @listener 84_001
  @tier_8_listener 84_006
  @empower 83_154

  # {the ability's Spell4, its listener, the listener's Proc row, how long it lasts}
  @tiers [
    {55_191, 84_001, 222_259, 15_000},
    {55_192, 84_003, 222_261, 16_250},
    {55_193, 84_004, 222_263, 17_500},
    {55_194, 84_005, 222_265, 18_750},
    {55_195, 84_006, 222_267, 20_000}
  ]

  setup do
    packet_log()
    {zone, _world_id} = start_zone()
    {:ok, zone: zone}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))
  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]
  defp auras(ctx, player), do: Map.values(Map.get(info(ctx, player), :auras) || %{})
  defp count(ctx, player, spell4), do: Enum.count(auras(ctx, player), &(&1.spell4_id == spell4))
  defp ids(ctx, player), do: ctx |> auras(player) |> Enum.map(& &1.spell4_id) |> Enum.sort()

  # Change Volatility to `value` as a spell's VitalModifier does.
  defp set_volatility(ctx, player, value) do
    current = Vital.value(info(ctx, player), @volatility)
    GenServer.cast(via(ctx.zone), {:change_vital, player, @volatility, value - current})
  end

  defp injected(ctx, id, spell4, volatility) do
    engineer = enter_player(ctx.zone, id, class: @engineer, level: 50)
    set_volatility(ctx, engineer, volatility)
    cast(ctx.zone, engineer, {:spell4, spell4})
    # Its own Empower and Defense.
    await(ctx, engineer, spell4, 2, "Volatile Injection (#{spell4}) never landed")
    engineer
  end

  defp await(ctx, player, spell4, expected, what) do
    deadline = System.monotonic_time(:millisecond) + 3_000

    fn ->
      Process.sleep(50)
      count(ctx, player, spell4) == expected or System.monotonic_time(:millisecond) > deadline
    end
    |> Stream.repeatedly()
    |> Enum.find(& &1)

    assert count(ctx, player, spell4) == expected,
           "#{what}; Volatility #{Vital.value(info(ctx, player), @volatility)}, auras #{inspect(ids(ctx, player))}"
  end

  test "every tier's listener answers a resource change, under 30 to 70 Volatility and for its tier's duration" do
    for {ability, listener, row, duration} <- @tiers do
      assert Enum.any?(
               Store.get_spell4_effects(ability),
               &(&1.effectType == 26 and &1.dataBits00 == listener)
             )

      effect = Enum.find(Store.get_spell4_effects(listener), &(&1.id == row))
      assert {effect.dataBits00, effect.dataBits01, effect.dataBits09} == {87, @empower, 38_897}
      assert effect.durationTime == duration

      assert Procs.listens?(%{spell4_id: listener, effect_id: row, proc: %{trigger: 87}}),
             "row #{row} does not listen"
    end
  end

  test "other rows on the trigger stay as they were" do
    # An Engineer item set's row, a Medic On Start row and the raid buff copy of the training grounds.
    for {spell4, row} <- [{48_074, 113_070}, {52_081, 179_431}, {83_740, 221_391}] do
      refute Procs.listens?(%{spell4_id: spell4, effect_id: row, proc: %{trigger: 87}}),
             "row #{row} listens"
    end
  end

  test "tier 4: one Empower between 30 and 70 Volatility, none above or below", ctx do
    engineer = injected(ctx, 2_911_061, @tier_4, 50)
    await(ctx, engineer, @empower, 1, "no Empower at 50 Volatility")
    assert Enum.find(Store.get_spell4_effects(@empower), &(&1.dataBits00 == @multi_hit_chance))

    # A change inside the range neither stacks it nor casts it again.
    [%{cast_id: cast_id}] = Enum.filter(auras(ctx, engineer), &(&1.spell4_id == @empower))
    set_volatility(ctx, engineer, 40)
    Process.sleep(1_300)
    assert [%{cast_id: ^cast_id}] = Enum.filter(auras(ctx, engineer), &(&1.spell4_id == @empower))

    set_volatility(ctx, engineer, 90)
    await(ctx, engineer, @empower, 0, "the Empower stayed at 90 Volatility")

    set_volatility(ctx, engineer, 50)
    await(ctx, engineer, @empower, 1, "the Empower did not come back at 50 Volatility")

    set_volatility(ctx, engineer, 5)
    await(ctx, engineer, @empower, 0, "the Empower stayed at 5 Volatility")
  end

  test "tier 4: no Empower outside the range at the cast", ctx do
    for {id, volatility} <- [{2_911_062, 0}, {2_911_063, 95}] do
      engineer = injected(ctx, id, @tier_4, volatility)
      await(ctx, engineer, @listener, 1, "no listener")
      Process.sleep(1_000)
      assert count(ctx, engineer, @empower) == 0, "an Empower at #{volatility} Volatility"
    end
  end

  test "tiers 0 and 3 give no Empower", ctx do
    for {id, spell4} <- [{2_911_064, @tier_0}, {2_911_065, @tier_3}] do
      engineer = injected(ctx, id, spell4, 50)
      Process.sleep(1_000)
      assert count(ctx, engineer, @empower) == 0, "an Empower from #{spell4}"
    end
  end

  test "tier 8: the Empower ends with the ability, inside the range", ctx do
    engineer = injected(ctx, 2_911_066, @tier_8, 45)
    await(ctx, engineer, @empower, 1, "no Empower at tier 8")

    # The 20 s of the ability's buffs and of its listener are over.
    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(state.player_info[engineer].auras, fn auras ->
        Map.new(auras, fn
          {key, %{spell4_id: id} = aura} when id in [@tier_8, @tier_8_listener] ->
            {key, %{aura | expires_at: System.monotonic_time(:millisecond) - 1}}

          other ->
            other
        end)
      end)
    end)

    await(ctx, engineer, @empower, 0, "the Empower outlived the ability")
    assert count(ctx, engineer, @tier_8_listener) == 0
    volatility = Vital.value(info(ctx, engineer), @volatility)
    assert volatility >= 30 and volatility <= 70
    Process.sleep(1_000)
    assert count(ctx, engineer, @empower) == 0, "the Empower came back without its listener"
  end
end
