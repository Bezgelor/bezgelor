defmodule BezgelorWorld.Combat.PhantasmalArmorChargesTest do
  @moduledoc """
  The interrupt armor of the Esper's Phantasmal Armor (Spell4Base 19033) in a real zone.

  Every tier casts "Interrupt Armor - 5 Seconds" (76766, one point) by a Proxy row; from tier 4 (Spell4
  52341) there is a second such row (Spell4Effects 203802), which is the tier's "Grant an additional
  Interrupt Armor" (text 508465). Each point blocks one interrupting crowd control.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  @esper 3
  @tier0 32_823
  @tier3 52_340
  @tier4 52_341
  @tier8 54_806
  @kick 38_017
  @knockdown 8

  setup do
    packet_log(false)
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp info(ctx, guid), do: zone_state(ctx.zone).player_info[guid]
  defp armor(ctx, guid), do: PlayerAuras.interrupt_armor(info(ctx, guid))
  defp auras(ctx, guid), do: ctx |> info(guid) |> Map.get(:auras, %{}) |> Map.values()
  defp knocked_down?(ctx, guid), do: Enum.any?(auras(ctx, guid), &(&1.cc_state == @knockdown))

  # An Esper who has just cast this tier of Phantasmal Armor on themselves.
  defp armored(ctx, id, spell4_id) do
    esper =
      enter_player(ctx.zone, id, class: @esper, level: 50, position: @pos, health: 1_000_000)

    Instance.change_vital(ctx.zone, esper, 15, 1_000)
    cast(ctx.zone, esper, {:spell4, spell4_id}, esper)
    eventually(fn -> Enum.any?(auras(ctx, esper), &(&1.spell4_id == 76_766)) end)
    # Time for a second Proxy row to land, so that a tier with one point is seen to stay at one.
    Process.sleep(200)
    esper
  end

  # A new creature right behind the player, facing them, kicks them (a Knockdown).
  defp kicked(ctx, esper) do
    foe = spawn_creature(ctx.world_id, ahead(@pos, 0.0, -2.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :auto_attack, false))
    {world_id, instance} = ctx.zone
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance))
    before = armor(ctx, esper)

    send(
      pid,
      {:creature_delayed_cast, foe,
       %{spell4_base_id: @kick, target_id: esper, user_initiated: false}}
    )

    eventually(
      fn -> armor(ctx, esper) != before or knocked_down?(ctx, esper) end,
      2_000,
      "the kick did nothing"
    )
  end

  test "tier 4 blocks two knockdowns in a row; the third lands", ctx do
    esper = armored(ctx, 1, @tier4)
    assert armor(ctx, esper) == 2

    kicked(ctx, esper)
    assert armor(ctx, esper) == 1
    refute knocked_down?(ctx, esper)

    kicked(ctx, esper)
    assert armor(ctx, esper) == 0
    refute knocked_down?(ctx, esper)

    kicked(ctx, esper)
    assert knocked_down?(ctx, esper)
  end

  test "below tier 4 one knockdown is blocked and the second lands", ctx do
    esper = armored(ctx, 2, @tier0)
    assert armor(ctx, esper) == 1

    kicked(ctx, esper)
    assert armor(ctx, esper) == 0
    refute knocked_down?(ctx, esper)

    kicked(ctx, esper)
    assert knocked_down?(ctx, esper)
  end

  test "the additional point comes with tier 4 and stays at tier 8", ctx do
    assert armor(ctx, armored(ctx, 3, @tier3)) == 1
    assert armor(ctx, armored(ctx, 4, @tier8)) == 2
  end

  test "both points run out with the 5 s armor", ctx do
    esper = armored(ctx, 5, @tier4)
    assert armor(ctx, esper) == 2
    eventually(fn -> armor(ctx, esper) == 0 end, 7_000, "the armor outlasted its 5 s")
  end
end
