defmodule BezgelorWorld.Spell.MentalOverflowTest do
  @moduledoc """
  The Esper AMP Mental Overflow (report 386).

  Client data: tooltip text 364214, "When your Psi Points are full and you would gain another
  one, you gain a Mental Overflow instead. For the next 8s, casting a Finisher will consume
  Mental Overflow and grant 1 Psi Point per stack." The gain is a Proxy row on every Psi Point
  spell (condition 35913: the AMP held and five points). The use is the AMP's Proc (41594,
  effect 210264: trigger 10, spell group 236, the finishers) casting 77117, which gives a point
  and takes a stack of 77116 for each stack. The server fired no proc of trigger 10.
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
  @psi_points 6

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

  test "Blade Dance consumes one stack once across its cast and damage pulses", ctx do
    take_amp(ctx)
    Instance.change_vital(ctx.zone, ctx.player, @psi_points, 5)
    cast(ctx.zone, ctx.player, {:spell4, @overflow}, ctx.player, 1)
    eventually(fn -> stacks(ctx) == 1 end)
    cast(ctx.zone, ctx.player, {:spell4, 32_999}, ctx.mob, 2)
    assert refunds_through_channel(nil, 0) == 1
    assert {psi(ctx), stacks(ctx)} == {1.0, 0}
  end

  # Count the AMP's requests even if the first removal beat the second request.
  defp refunds_through_channel(channel, count) do
    receive do
      {:sent, 1, :server_spell_start, bin} ->
        case SpellPacketDecode.start(bin) do
          %{spell4_id: 33_009, server_unique_id: id} -> refunds_through_channel(id, count)
          %{spell4_id: 77_117} -> refunds_through_channel(channel, count + 1)
          _ -> refunds_through_channel(channel, count)
        end

      {:sent, 1, :server_spell_finish, <<^channel::little-32>>} when channel != nil ->
        count
    after
      15_000 -> flunk("Blade Dance did not finish")
    end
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
