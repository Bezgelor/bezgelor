defmodule BezgelorWorld.Spell.PsychicFrenzyTest do
  @moduledoc """
  Every blade of Psychic Frenzy generates its Psi Point at every tier, the first of a chain too
  (GitHub #2911).

  Client data: the first blade (36009; tier 4 55377, tier 8 55381) puts the Proc "Focus Add" (36163,
  7 s, trigger 12) on the caster at once, and strikes 200 ms later; the proc answers the strike with
  69138, one Psi Point. The strike is a Damage row up to the third tier and a Transference row (type 5,
  25% of the damage as a heal) from the fourth. The server landed the Transference at the start of the
  execution, before the proc was on, so the first blade of a chain gave nothing. The second and third
  blades (55387, 55395) have no such row: the proc of the first one answers them.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @tiers [t0: 36_009, t4: 55_377, t8: 55_381]
  @psi_charge 51_964
  @psi_points 6

  setup do
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, 1, position: @pos, health: 100_000, class: 3, level: 50, report: false)

    mob = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 1_000_000, level: 50)
    {:ok, zone: zone, player: player, mob: mob}
  end

  defp psi(ctx),
    do: zone_state(ctx.zone).player_info[ctx.player].vitals |> Map.get(@psi_points, 0.0)

  defp charges(ctx) do
    zone_state(ctx.zone).player_info[ctx.player]
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.filter(&(&1.spell4_id == @psi_charge))
    |> Enum.map(& &1.stacks)
    |> Enum.max(fn -> 0 end)
  end

  defp mob_health(ctx), do: creature(ctx.zone, ctx.mob).entity.health

  # One blade: press, wait for its strike, then long enough for all that follows from it.
  # Returns the Psi Points it gave.
  defp blade(ctx, spell4, n) do
    {health, points} = {mob_health(ctx), psi(ctx)}
    cast(ctx.zone, ctx.player, {:spell4, spell4}, ctx.mob, n)

    eventually(
      fn -> mob_health(ctx) < health end,
      5_000,
      "blade #{n} of #{spell4} did not strike"
    )

    Process.sleep(500)
    psi(ctx) - points
  end

  for {tier, spell4} <- @tiers do
    test "#{tier}: each blade of a fresh chain gives one Psi Point, the first too", ctx do
      gained = for n <- 1..3, do: blade(ctx, unquote(spell4), n)
      assert gained == [1.0, 1.0, 1.0]
    end
  end

  test "t8: the third charge adds one Psi Point to its blade's own, once", ctx do
    chains =
      for chain <- 0..2 do
        Instance.change_vital(ctx.zone, ctx.player, @psi_points, -psi(ctx))
        for n <- 1..3, do: blade(ctx, @tiers[:t8], chain * 3 + n)
      end

    assert chains == [[1.0, 1.0, 1.0], [1.0, 1.0, 1.0], [2.0, 1.0, 1.0]]
    assert charges(ctx) == 0
  end
end
