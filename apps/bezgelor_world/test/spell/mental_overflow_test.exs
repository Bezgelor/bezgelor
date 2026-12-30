defmodule BezgelorWorld.Spell.MentalOverflowTest do
  @moduledoc """
  The Esper AMP Mental Overflow (report 386).

  Client data: tooltip text 364214, "When your Psi Points are full and you would gain another
  one, you gain a Mental Overflow instead. For the next 8s, casting a Finisher will consume
  Mental Overflow and grant 1 Psi Point per stack." The gain is a Proxy row on every Psi Point
  spell (condition 35913: the AMP held and five points). The use is the AMP's Proc (41594,
  effect 210264: trigger 10, spell group 236, the finishers) casting 77117, which gives a point
  and takes a stack of 77116 for each stack. The server fired no proc of trigger 10.

  Group 236 also holds the free spells the finishers cast, so only the cast that paid asks for the
  points (issue 3422).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @amp 41_594
  @overflow 77_116
  @telekinetic_strike 32_893
  @mind_burst 32_809
  @refund 77_117
  @psi_points 6
  @focus 15

  setup do
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, 1, position: @pos, health: 100_000, class: 3, level: 50)

    mob = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 1_000_000, level: 50)
    {:ok, zone: zone, player: player, mob: mob}
  end

  defp auras(ctx),
    do: zone_state(ctx.zone).player_info[ctx.player] |> Map.get(:auras, %{}) |> Map.values()

  defp stacks(ctx) do
    auras(ctx) |> Enum.filter(&(&1.spell4_id == @overflow)) |> Enum.map(& &1.stacks) |> Enum.sum()
  end

  defp psi(ctx),
    do: zone_state(ctx.zone).player_info[ctx.player].vitals |> Map.get(@psi_points, 0.0)

  defp press(ctx, spell4, n, target \\ nil) do
    cast(ctx.zone, ctx.player, {:spell4, spell4}, target || ctx.mob, n)
    Process.sleep(2_500)
  end

  defp take_amp(ctx) do
    cast(ctx.zone, ctx.player, {:spell4, @amp}, ctx.player, 90)
    eventually(fn -> Enum.any?(auras(ctx), &(&1.spell4_id == @amp)) end, 5_000, "no AMP aura")
  end

  defp overflow_once(ctx) do
    take_amp(ctx)
    Instance.change_vital(ctx.zone, ctx.player, @psi_points, 5)
    press(ctx, @telekinetic_strike, 1)
  end

  test "a point gained at five becomes a Mental Overflow", ctx do
    overflow_once(ctx)
    assert {psi(ctx), stacks(ctx)} == {5.0, 1}
  end

  # {name, the cast, free spells of its own that must run, how long it runs (ms)}. All but Telekinetic Storm's
  # paying spell are in spell group 236, and so are the free ones; the last tier of each is its Tier 8.
  @finishers [
    {"Mind Burst", 32_809, [], 1_500},
    {"Mind Burst at Tier 8", 51_373, [], 1_500},
    {"Telekinetic Storm", 32_814, [43_248, 32_834], 8_500},
    {"Telekinetic Storm at Tier 8", 61_070, [61_118, 61_110], 8_500},
    {"Blade Dance", 32_999, [33_009], 4_000},
    {"Blade Dance at Tier 8", 54_360, [54_369], 5_000},
    {"Reverie", 33_181, [33_187], 1_500},
    {"Reverie at Tier 8", 52_245, [52_290], 1_500},
    {"Mental Boon", 33_257, [36_621, 36_625], 7_500},
    {"Mending Banner", 33_345, [33_350], 2_500},
    {"Mending Banner at Tier 8", 54_425, [54_472, 54_501], 2_500},
    {"Illusionary Blades", 43_568, [83_069], 3_000},
    # Focus only, and "Generate a Psi Point" (246578), but the client lists it with the finishers.
    {"Warden", 33_392, [36_660], 2_500}
  ]

  for {name, spell, free, ms} <- @finishers do
    test "#{name} asks for the points once", ctx do
      take_amp(ctx)
      started = use_finisher(ctx, unquote(spell), unquote(ms))
      assert unquote(free) -- started == [], "its own spells did not run: #{inspect(started)}"
      assert Enum.count(started, &(&1 == @refund)) == 1
    end
  end

  # 77117 takes the second stack 10 ms after the first: another request in between finds one stack left and gives a
  # point for it, too.
  for {name, spell, _free, ms} <- @finishers, spell in [32_999, 33_181, 33_257, 54_425, 61_070] do
    test "two stacks give #{name} two points, never three", ctx do
      take_amp(ctx)
      for n <- 1..2, do: cast(ctx.zone, ctx.player, {:spell4, @overflow}, ctx.player, n)
      eventually(fn -> stacks(ctx) == 2 end)
      use_finisher(ctx, unquote(spell), unquote(ms))
      assert {psi(ctx), stacks(ctx)} == {2.0, 0}
    end
  end

  # With five Psi Points and full Focus: every spell that started within `ms`.
  defp use_finisher(ctx, spell, ms) do
    Instance.change_vital(ctx.zone, ctx.player, @psi_points, 5)
    Instance.change_vital(ctx.zone, ctx.player, @focus, 10_000)
    flush_sent()
    cast(ctx.zone, ctx.player, {:spell4, spell}, ctx.mob, 50)
    for {:server_spell_start, bin} <- collect(ms, 1), do: SpellPacketDecode.start(bin).spell4_id
  end

  test "the next finisher uses the Mental Overflow and gives its point back", ctx do
    overflow_once(ctx)
    press(ctx, @mind_burst, 2)
    assert {psi(ctx), stacks(ctx)} == {1.0, 0}
  end

  test "two stacks give two points", ctx do
    overflow_once(ctx)
    press(ctx, @telekinetic_strike, 2)
    assert stacks(ctx) == 2
    press(ctx, @mind_burst, 3)
    assert {psi(ctx), stacks(ctx)} == {2.0, 0}
  end

  test "a builder does not use it", ctx do
    overflow_once(ctx)
    press(ctx, @telekinetic_strike, 2)
    assert stacks(ctx) >= 1
    assert psi(ctx) == 5.0
  end

  test "without the AMP a full Psi Point bar gains nothing", ctx do
    Instance.change_vital(ctx.zone, ctx.player, @psi_points, 5)
    press(ctx, @telekinetic_strike, 1)
    assert {psi(ctx), stacks(ctx)} == {5.0, 0}
    press(ctx, @mind_burst, 2)
    assert psi(ctx) == 0.0
  end
end
