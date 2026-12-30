defmodule BezgelorWorld.Warplots.WarplotPrerequisitesTest do
  @moduledoc """
  What the client's warplot spells ask of their caster and of the building they are cast on (prerequisite types 187, 188
  and 234), and the objective a warplot battle opens again (to summon a boss, text 421056).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Spell.Prerequisite

  # Warplot Plug Upgrade (43718) asks 17652 of the building and 17653 of its caster; the repair (43715) 17654.
  @upgradable 17_652
  @may_upgrade 17_653
  @may_repair 17_654
  # The Silo (HousingWarplotPlugInfo 3): 110 Nano-Paks for tier 2, 130 for tier 3.
  @silo 3

  defp building(tier), do: %{guid: 9, plug_tier: tier, plug_info_id: @silo}

  defp caster(permissions, paks) do
    mask = Enum.reduce(permissions, 0, &Bitwise.bor(Bitwise.bsl(1, &1), &2))

    %{
      guid: 1,
      warplot_permissions: mask,
      vitals: %{23 => paks},
      public_event_objectives: %{2431 => 1}
    }
  end

  test "a building can be upgraded twice, and nothing else can" do
    assert Prerequisite.met?(@upgradable, building(0))
    assert Prerequisite.met?(@upgradable, building(1))
    refute Prerequisite.met?(@upgradable, building(2))
    refute Prerequisite.met?(@upgradable, %{guid: 9})
  end

  test "the upgrade asks for the rank's permission, a battle under way and the price of the next tier" do
    assert Prerequisite.met?(@may_upgrade, caster([18], 110.0), building(0))
    refute Prerequisite.met?(@may_upgrade, caster([18], 109.0), building(0)), "tier 2 costs 110"
    refute Prerequisite.met?(@may_upgrade, caster([18], 129.0), building(1)), "tier 3 costs 130"
    assert Prerequisite.met?(@may_upgrade, caster([18], 130.0), building(1))
    refute Prerequisite.met?(@may_upgrade, caster([18], 5_000.0), building(2))
    refute Prerequisite.met?(@may_upgrade, caster([18], 5_000.0), %{guid: 9})
    refute Prerequisite.met?(@may_upgrade, caster([20, 21], 5_000.0), building(0))

    refute Prerequisite.met?(
             @may_upgrade,
             %{caster([18], 5_000.0) | public_event_objectives: %{}},
             building(0)
           )
  end

  test "the repair in a battle is a permission of its own" do
    assert Prerequisite.met?(@may_repair, caster([21], 0.0))
    refute Prerequisite.met?(@may_repair, caster([20], 0.0))
    refute Prerequisite.met?(@may_repair, %{guid: 1})
  end

  test "an objective that was done is opened again, and counts from nothing" do
    {e, _} = PublicEvent.new(PublicEvents.template(253), Definitions.get(253), 0)
    status = fn e -> e.objectives[1577].status end
    {e, _} = PublicEvent.activate(e, 1577, 1)
    {e, _} = PublicEvent.succeed(e, 1577, 2)
    assert status.(e) == :succeeded

    # (An activation leaves one that is done alone.)
    {same, _} = PublicEvent.activate(e, 1577, 3)
    assert status.(same) == :succeeded

    {e, out} = PublicEvent.reopen(e, 1577, 3)
    assert %{status: :active, count: 0} = e.objectives[1577]
    assert out != [], "the players are told"

    # One that is open is left as it is.
    assert {^e, []} = PublicEvent.reopen(e, 1577, 4)
  end
end
