defmodule BezgelorWorld.Combat.AmpCcBreakProcsTest do
  @moduledoc """
  AMPs that act on "Performing a CC Break ..." (Proc trigger 153, `Spell.Procs` `@cc_break_amps`), in
  a real zone instance: the AMP's augment spell is put on the player as `Zone.SpecHooks` puts it, the
  player casts a class CC break (Spell4Group 623), and the AMP's spell lands. A cast outside the group
  sets nothing off.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @engineer 2

  # Bust and Move (Engineer AMP 536): augment 43210, row 98743 casts 43209 ("Performing a CC Break
  # grants a Swiftness for 5s").
  @bust_and_move 536
  @swiftness 43_209
  # Shatter Impairment (the Engineer's CC break, group 623) and a spell outside the group (Charged Shot's
  # Surge C2 stage).
  @shatter_impairment 42_803
  @not_a_break 34_765

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp engineer(ctx, id, amp) do
    player = enter_player(ctx.zone, id, class: @engineer, level: 50, position: @pos)

    if amp do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      {world_id, instance} = ctx.zone
      send(GenServer.whereis(Instance.via_tuple(world_id, instance)), {:spec_auras, player, [], [augment]})

      eventually(
        fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == augment and is_map(&1[:proc]))) end,
        5_000,
        "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
      )
    end

    player
  end

  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}
  defp has?(ctx, player, spell4), do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))
  defp ids(ctx, player), do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  defp cast_at_self(ctx, player, spell4) do
    Instance.cast_spell(ctx.zone, player, %{spell4_id: spell4, target_id: player, user_initiated: false})
    Process.sleep(400)
  end

  test "group 623 is the class CC breaks" do
    for spell4 <- [@shatter_impairment, 30_568, 33_081, 41_603, 58_428, 59_728] do
      assert 623 in BezgelorData.Store.get_spell4_groups(spell4), "#{spell4} is not in group 623"
    end

    refute 623 in BezgelorData.Store.get_spell4_groups(@not_a_break)
  end

  test "Bust and Move: a CC break grants the Swiftness", ctx do
    player = engineer(ctx, 961, @bust_and_move)

    cast_at_self(ctx, player, @shatter_impairment)

    eventually(
      fn -> has?(ctx, player, @swiftness) end,
      2_000,
      "no Swiftness (#{@swiftness}) after Shatter Impairment; the player's auras: #{inspect(ids(ctx, player))}"
    )
  end

  test "Bust and Move: a cast that is no CC break grants nothing", ctx do
    player = engineer(ctx, 962, @bust_and_move)

    cast_at_self(ctx, player, @not_a_break)

    refute has?(ctx, player, @swiftness)
  end

  test "without the AMP a CC break grants nothing", ctx do
    player = engineer(ctx, 963, nil)

    cast_at_self(ctx, player, @shatter_impairment)

    refute has?(ctx, player, @swiftness)
  end
end
