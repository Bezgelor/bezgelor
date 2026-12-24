defmodule BezgelorWorld.Spell.PrerequisiteWorldTypeTest do
  @moduledoc """
  Prerequisite type 240 (WorldType, NexusForever's Unknown240): the World.type of the unit's
  world compared with `objectId` (the moduledoc of `BezgelorWorld.Spell.Prerequisite`).

  The Settler improvement buffs (GitHub 2580) keep their aura through caster persistence 22735,
  which nests 30464: not in a dungeon, raid or adventure (30684), not in a battleground or on a
  warplot (30463), not in the PvP subzone 140 (29235). While 240 had no rule, 22735 read false
  everywhere and the buff dropped as soon as it landed.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Prerequisite

  # Algoroc (World.type 0), zone 23; Stormtalon's Lair (11, dungeon); Genetic Archives (9, raid);
  # Hycrest Insurrection (6, adventure); a battleground map (3); a warplot map (8); a housing map (2).
  @algoroc 51
  @dungeon 382
  @raid 1462
  @adventure 1149
  @battleground 796
  @warplot 1610
  @housing 466

  defp unit(world_id, zone_id \\ 23), do: %{world_id: world_id, world_zone_id: zone_id}

  defp conditions(id) do
    {:ok, _flags, conditions} = Prerequisite.trace(id, %{})
    for {condition, _} <- conditions, do: condition
  end

  test "the World.type values the conditions compare" do
    for {world, type} <- [
          {@algoroc, 0},
          {@dungeon, 11},
          {@raid, 9},
          {@adventure, 6},
          {@battleground, 3},
          {@warplot, 8},
          {@housing, 2}
        ] do
      assert {:ok, %{type: ^type}} = Store.get_world(world)
    end
  end

  test "240 has a rule, so the Settler buffs' persistence is checked as a whole" do
    assert 240 in Prerequisite.handled_types()
    assert Prerequisite.handled?(22_735)
    assert [{240, 2, 11, 0}, {240, 2, 9, 0}, {240, 2, 6, 0}] = conditions(30_684)
  end

  test "NotEqual: a dungeon, raid or adventure fails 30684, the open world meets it" do
    assert Prerequisite.met?(30_684, unit(@algoroc))
    refute Prerequisite.met?(30_684, unit(@dungeon))
    refute Prerequisite.met?(30_684, unit(@raid))
    refute Prerequisite.met?(30_684, unit(@adventure))
    assert Prerequisite.met?(30_684, unit(@battleground))
  end

  test "NotEqual: a battleground or warplot fails 30463, housing fails 33504" do
    assert Prerequisite.met?(30_463, unit(@algoroc))
    refute Prerequisite.met?(30_463, unit(@battleground))
    refute Prerequisite.met?(30_463, unit(@warplot))
    assert Prerequisite.met?(33_504, unit(@algoroc))
    refute Prerequisite.met?(33_504, unit(@housing))
  end

  test "Equal: 43394 is met only in a dungeon" do
    assert [{240, 1, 11, 0}] = conditions(43_394)
    assert Prerequisite.met?(43_394, unit(@dungeon))
    refute Prerequisite.met?(43_394, unit(@algoroc))
  end

  test "the Settler Health Pool buff (31494) keeps its aura in Algoroc, not in a dungeon" do
    row = Store.get_spell4_aura(31_494)
    assert Map.get(row, :prerequisiteIdCasterPersistence) == 22_735

    assert Prerequisite.met?(22_735, unit(@algoroc))
    refute Prerequisite.met?(22_735, unit(@dungeon))
  end

  test "/c why names the kind of place" do
    assert [%{kind: :known, text: "not in a dungeon"}] =
             BezgelorWorld.Why.Prereq.explain(30_684, unit(@dungeon))
  end

  test "a unit without a world is not evaluated" do
    assert [{_, :unhandled} | _] = elem(Prerequisite.trace(30_684, %{}), 2)
  end
end
