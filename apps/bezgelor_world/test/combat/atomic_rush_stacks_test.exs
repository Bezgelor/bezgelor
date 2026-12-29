defmodule BezgelorWorld.Combat.AtomicRushStacksTest do
  @moduledoc """
  Atomic Slash (Warrior, 63026) gives its caster a stack of Atomic Rush: "Your cooldowns are reduced by
  $(eff=231832.data03pctAbs) per stack." (text 767687; 769796 and 769797 with the Tremor damage). The row
  takes 0.04 off CooldownReductionModifier (property 136). Stack group 2478 holds two stacks, and group
  2479, the last tier's, holds four ("now stacks $(spell=88550.sc) times", text 767690).

  Atomic Slash is cast in a real zone instance, then Tremor, whose cooldown is 7.5 s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @kinetic_energy 6

  @tremor 21_806
  @tremor_ms 7_500

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 3.0), level: 50, health: 50_000_000)
    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    {:ok, zone: zone, foe: foe}
  end

  # The Atomic Slash Spell4 of a tier, the Atomic Rush it gives and the most stacks of it.
  for {name, id, slash, rush, cap} <- [
        {"tier 0", 1801, 87_965, 88_294, 2},
        {"tier 4", 1802, 88_090, 88_549, 2},
        {"tier 8", 1803, 88_094, 88_550, 4}
      ] do
    test "#{name}: each Atomic Rush takes 4% off Tremor's cooldown, up to #{cap} stacks", ctx do
      {slash, rush, cap} = {unquote(slash), unquote(rush), unquote(cap)}

      warrior =
        enter_player(ctx.zone, unquote(id),
          class: 1,
          level: 50,
          position: @pos,
          health: 1_000_000
        )

      assert_tremor_cooldown(ctx, warrior, @tremor_ms)

      # The last cast refreshes the full stack.
      for expected <- Enum.to_list(1..cap) ++ [cap] do
        ready(ctx, warrior)
        cast(ctx.zone, warrior, {:spell4, slash}, ctx.foe)

        eventually(
          fn -> stacks(ctx, warrior) == %{rush => expected} end,
          2_000,
          "expected #{expected} stacks of #{rush}, got #{inspect(stacks(ctx, warrior))}"
        )

        assert_tremor_cooldown(ctx, warrior, round(@tremor_ms * (1 - 0.04 * expected)))
      end

      eventually(fn -> stacks(ctx, warrior) == %{} end, 7_000, "Atomic Rush did not end")
      assert_tremor_cooldown(ctx, warrior, @tremor_ms)
    end
  end

  defp stacks(ctx, player),
    do:
      ctx
      |> info(player)
      |> Map.get(:auras, %{})
      |> Auras.stack_counts()
      |> Map.take([88_294, 88_549, 88_550])

  defp assert_tremor_cooldown(ctx, player, ms) do
    {:ok, %{id: tremor}} = Store.get_spell4_for_tier(@tremor, 1)
    ready(ctx, player)

    before = now()
    cast(ctx.zone, player, @tremor, ctx.foe)

    until =
      eventually(
        fn -> info(ctx, player).caster.cooldowns[tremor] end,
        2_000,
        "Tremor started no cooldown"
      )

    after_cast = now()

    assert until in (before + ms)..(after_cast + ms),
           "Tremor's cooldown is not #{ms} ms: it ends #{until - after_cast} to #{until - before} ms after the cast"
  end

  # No cooldown runs and Tremor's Kinetic Energy is there.
  defp ready(ctx, player) do
    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(
        state.player_info[player].caster,
        &%{&1 | cooldowns: %{}, shared_cooldowns: %{}, global_cooldowns: %{}}
      )
    end)

    Instance.change_vital(ctx.zone, player, @kinetic_energy, 1_000)
  end

  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]
  defp via({world_id, instance}), do: Instance.via_tuple(world_id, instance)
  defp now, do: System.monotonic_time(:millisecond)
end
