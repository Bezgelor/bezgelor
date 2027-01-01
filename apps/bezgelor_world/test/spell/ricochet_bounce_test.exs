defmodule BezgelorWorld.Spell.RicochetBounceTest do
  @moduledoc """
  Ricochet deals its damage "to a single foe" and bounces "to up to $(spell=41429.lasData09) additional targets" (texts
  361760 and 486675 to 486682). Its first shot (41429, tiers 54829 to 54836) hits the telegraph's closest foe and casts
  the bounce (41811, tiers 54841 to 54848: 4 foes within 15 m) at it; the bounce's damage is for the others.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.AoeTargets
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag :capture_log

  @pos {1000.0, 10.0, 1000.0}
  @health 50_000_000

  # {first shot, the bounce}: tier 1 and tier 4.
  @tiers [{41_429, 41_811}, {54_831, 54_843}]

  setup do
    packet_log(false)
    {zone, world} = start_zone()
    engineer = enter_player(zone, 1, position: @pos, health: 1_000_000, class: 2, level: 50)
    {:ok, zone: zone, world: world, engineer: engineer}
  end

  # `count` still foes a metre apart, 6 m ahead of the Engineer; the first is straight ahead.
  defp foes(ctx, count) do
    {x, y, z} = ahead(@pos, 0.0, 6.0)

    for i <- 0..(count - 1) do
      guid = spawn_creature(ctx.world, {x + i, y, z}, health: @health, level: 50)
      :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
      guid
    end
  end

  # How often each foe was hurt by one cast of `spell4_id`.
  defp hits(ctx, spell4_id, target) do
    flush_sent()
    cast(ctx.zone, ctx.engineer, {:spell4, spell4_id}, target)

    for({:server_spell_go, bin} <- collect(2_500, 1), do: SpellPacketDecode.go(bin).targets)
    |> List.flatten()
    |> Enum.flat_map(fn t -> for %{damage: %{}} <- t.effects, do: t.unit_id end)
    |> Enum.frequencies()
  end

  for {shot, bounce} <- @tiers do
    test "#{shot} hits its foe once and four others once each", ctx do
      foes = foes(ctx, 6)

      hits = hits(ctx, unquote(shot), hd(foes))

      # The shot takes one foe of its telegraph, which need not be the one targeted.
      assert Enum.uniq(Map.values(hits)) == [1], "hits by foe: #{inspect(hits)}"
      assert map_size(hits) == 5
      assert Enum.all?(Map.keys(hits), &(&1 in foes))
    end

    test "#{shot} at a lone foe hits it once", ctx do
      [first] = foes(ctx, 1)
      assert hits(ctx, unquote(shot), first) == %{first => 1}
    end

    test "#{bounce} is a bounce of #{shot} alone" do
      cast = %{spell4: %{id: unquote(bounce)}, parent_spell4_id: unquote(shot)}
      assert AoeTargets.bounce?(cast)
      refute AoeTargets.bounce?(%{cast | parent_spell4_id: 0})
      refute AoeTargets.bounce?(%{spell4: %{id: unquote(shot)}, parent_spell4_id: 0})
    end
  end

  test "a hit whose damage names its primary target is no bounce: Esper Crush, Unstable Anomaly" do
    refute AoeTargets.bounce?(%{spell4: %{id: 42_297}, parent_spell4_id: 32_812})
    refute AoeTargets.bounce?(%{spell4: %{id: 35_272}, parent_spell4_id: 34_669})
  end
end
