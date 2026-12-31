defmodule BezgelorWorld.Combat.AmpVolatilityProcsTest do
  @moduledoc """
  The Engineer's "While between ? and ? Volatility" AMPs (Proc trigger 87, `Spell.Procs` `@volatility_rows`):

    * Cruisin' for a Bruisin': "While between ? and ? Volatility, gain an Empower" (row 98635 casts 43313).
    * Extra Hurtin': "While between ? and ? Volatility gain an Empower" (row 98755 casts 43217).
    * Razor's Edge: "While between ? and ? Volatility, gain an Empower and a Defense" (row 136686 casts 57315).
    * Volatility Rising: "While between ? and ? Volatility gain 5 Volatility every ?s" (row 137100 casts 57404).

  Each row's holder condition and the buff's effect persistence are prerequisite 38897: Volatility above 29 and
  below 71 (the patch notes of 2015-05-05 and 2015-09-29 give the range as 30 to 70). The AMP's proc aura
  comes from a real zone instance; Volatility changes as a spell's VitalModifier changes it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Spell.{Procs, Vital}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @engineer 2
  @volatility 6

  @cruisin 433
  @cruisin_buff 43_313
  @razors_edge 603
  @razors_edge_buff 57_315

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp holder(ctx, id, amp) do
    player = enter_player(ctx.zone, id, class: @engineer, level: 50, position: @pos)
    {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
    send(via(ctx.zone), {:spec_auras, player, [], [augment]})

    eventually(
      fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == augment and is_map(&1[:proc]))) end,
      5_000,
      "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
    )

    player
  end

  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]
  defp auras(ctx, player), do: Map.get(info(ctx, player), :auras) || %{}
  defp count(ctx, player, spell4), do: Enum.count(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))
  defp has?(ctx, player, spell4), do: count(ctx, player, spell4) > 0
  defp ids(ctx, player), do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  # Bring the Engineer's Volatility to `value`, as a spell's VitalModifier changes it.
  defp set_volatility(ctx, player, value) do
    current = Vital.value(info(ctx, player), @volatility)
    GenServer.cast(via(ctx.zone), {:change_vital, player, @volatility, value - current})

    eventually(
      fn -> abs(Vital.value(info(ctx, player), @volatility) - value) < 3 end,
      3_000,
      "Volatility never reached #{value}"
    )
  end

  test "the four Volatility AMP rows listen on trigger 87" do
    for {spell4, row} <- [{43_160, 98_635}, {43_216, 98_755}, {57_314, 136_686}, {57_403, 137_100}] do
      assert Procs.listens?(%{spell4_id: spell4, effect_id: row, proc: %{trigger: 87}}), "row #{row}"
    end
  end

  test "Cruisin' for a Bruisin': the Empower between 30 and 70 Volatility, gone above, back again", ctx do
    engineer = holder(ctx, 1041, @cruisin)

    set_volatility(ctx, engineer, 50)

    eventually(
      fn -> has?(ctx, engineer, @cruisin_buff) end,
      3_000,
      "no Cruisin' Empower (#{@cruisin_buff}) at 50 Volatility; auras: #{inspect(ids(ctx, engineer))}"
    )

    # Further changes inside the range do not stack or recast it.
    set_volatility(ctx, engineer, 55)
    Process.sleep(300)
    assert count(ctx, engineer, @cruisin_buff) == 1

    set_volatility(ctx, engineer, 90)

    eventually(
      fn -> not has?(ctx, engineer, @cruisin_buff) end,
      3_000,
      "the Cruisin' Empower stayed at 90 Volatility; auras: #{inspect(ids(ctx, engineer))}"
    )

    set_volatility(ctx, engineer, 40)

    eventually(
      fn -> has?(ctx, engineer, @cruisin_buff) end,
      3_000,
      "the Cruisin' Empower did not come back at 40 Volatility; auras: #{inspect(ids(ctx, engineer))}"
    )
  end

  test "Razor's Edge: nothing below 30 Volatility, the buff inside the range", ctx do
    engineer = holder(ctx, 1042, @razors_edge)

    set_volatility(ctx, engineer, 10)
    Process.sleep(300)
    refute has?(ctx, engineer, @razors_edge_buff), "Razor's Edge at 10 Volatility"

    set_volatility(ctx, engineer, 60)

    eventually(
      fn -> has?(ctx, engineer, @razors_edge_buff) end,
      3_000,
      "no Razor's Edge buff (#{@razors_edge_buff}) at 60 Volatility; auras: #{inspect(ids(ctx, engineer))}"
    )
  end

  # Retail (WildStar Logs, the 7 deaths with these on after which the log goes on): each off at the same moment.
  for {name, amp, buff, id} <- [
        {"Volatility Rising", 408, 57_404, 1043},
        {"Razor's Edge", @razors_edge, @razors_edge_buff, 1044},
        {"Extra Hurtin'", 617, 43_217, 1045},
        {"Cruisin' for a Bruisin'", @cruisin, @cruisin_buff, 1046}
      ] do
    test "#{name}: death takes the buff and its icon, and nothing puts it on the dead", ctx do
      [id, buff] = [unquote(id), unquote(buff)]
      engineer = holder(ctx, id, unquote(amp))
      set_volatility(ctx, engineer, 50)
      eventually(fn -> has?(ctx, engineer, buff) end, 3_000, "no #{buff} at 50 Volatility")
      cast_id = Enum.find_value(Map.values(auras(ctx, engineer)), &(&1.spell4_id == buff && &1.cast_id))

      flush_sent()
      {:ok, :killed} = Instance.death_admin(ctx.zone, engineer, :kill)
      refute has?(ctx, engineer, buff), "the buff outlived its holder"

      assert Enum.any?(collect(200, id), fn {op, bin} ->
               op in [:server_spell_buff_remove, :server_spell_buff_remove_single] and
                 match?(<<^cast_id::little-32, _::binary>>, bin)
             end),
             "the client was not told"

      # Volatility still in the range, and changing.
      for step <- [2, -3, 2] do
        GenServer.cast(via(ctx.zone), {:change_vital, engineer, @volatility, step})
        Process.sleep(200)
        refute has?(ctx, engineer, buff), "put on a dead Engineer"
      end
    end
  end
end
