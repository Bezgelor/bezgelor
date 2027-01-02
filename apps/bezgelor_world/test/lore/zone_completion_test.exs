defmodule BezgelorWorld.Lore.ZoneCompletionTest do
  @moduledoc "Zone completion: the server's view of the numbers the client computes itself."
  use ExUnit.Case, async: true

  alias BezgelorWorld.Lore.{Datacubes, Tutorials, ZoneCompletion, ZoneMap}

  defp lore(datacubes \\ %{}, zone_map \\ %{}), do: %{datacubes: datacubes, zone_map: zone_map}

  defp northern_wilds(rows), do: Enum.find(rows, &(&1.map_zone_id == 1))

  test "an Exile character sees the zones for Exile and for both factions" do
    rows = ZoneCompletion.all(lore(), 1)
    assert Enum.all?(rows, &(&1.faction_enum in [0, 1]))
    assert northern_wilds(rows)
    # 28 rows, 14 for each faction in the table (some zones have one row per faction)
    assert length(ZoneCompletion.all(lore(), 0)) == 28
  end

  test "nothing collected is 0 percent with the table's goals" do
    row = lore() |> ZoneCompletion.all(1) |> northern_wilds()

    assert row.goals == %{quests: 18, challenges: 3, datacubes: 5, tales: 1, journals: 8}
    assert row.done == %{quests: 0, challenges: 0, datacubes: 0, tales: 0, journals: 0, exploration: 0}
    assert row.percent == 0
  end

  test "datacubes, a tale and a journal count; each goal is capped at its total" do
    {:ok, dc, _} = Datacubes.grant(%{}, :datacube, 5)
    {:ok, dc, _} = Datacubes.grant(dc, :datacube, 828)
    {:ok, dc, _} = Datacubes.grant(dc, :volume, 39)
    row = lore(dc) |> ZoneCompletion.all(1) |> northern_wilds()

    assert %{datacubes: 1, tales: 1, journals: 1} = row.done
    assert row.percent > 0

    # every datacube of the zone cannot count more than the goal
    all =
      Enum.reduce([4, 5, 6, 52, 825, 999_999], dc, fn id, acc ->
        case Datacubes.grant(acc, :datacube, id) do
          {:ok, acc, _} -> acc
          _ -> acc
        end
      end)
    row = lore(all) |> ZoneCompletion.all(1) |> northern_wilds()
    assert row.done.datacubes == 5
    assert row.done.datacubes <= row.goals.datacubes
  end

  test "exploration is the revealed share of the zone map" do
    {zone_map, _} = ZoneMap.reveal_all(%{}, 1)
    row = lore(%{}, zone_map) |> ZoneCompletion.all(1) |> northern_wilds()
    assert row.done.exploration == 100
    assert row.percent > 0
  end

  test "completed quests count by the zone of the quest" do
    # Reporting for Duty (3480) is a Northern Wilds quest for Exile
    done = ZoneCompletion.quests_done([3480, 1], 1, 1)
    assert done == 1
    assert ZoneCompletion.quests_done([3480], 17, 1) == 0
    # a Dominion-only quest does not count for an Exile zone row
    assert ZoneCompletion.quests_done([], 1, 1) == 0
  end

  test "completed challenges count by the zone of the challenge, up to the goal" do
    # 103, 105 and 107 are Northern Wilds challenges (Challenge worldZoneId 35), 1017 and 1067 lie in
    # sub-zones of it; 1 belongs to another map.
    count = fn ids ->
      row = lore() |> ZoneCompletion.all(1, %{completed_challenges: ids}) |> northern_wilds()
      {row.done.challenges, row.percent > 0}
    end

    assert count.([103, 105, 1]) == {2, true}
    assert count.([103, 105, 107, 1017, 1067]) == {3, true}
    assert count.([]) == {0, false}
    assert ZoneCompletion.challenges_done([103, 105], 17) == 0
  end

  describe "tutorials" do
    test "zone_due: the zone and its parents, once, at the required level" do
      assert Tutorials.zone_due([593, 35], 167, 1, MapSet.new()) == [233, 332]
      assert Tutorials.zone_due([593, 35], 167, 1, MapSet.new([233])) == [332]
      assert Tutorials.zone_due([35], 167, 1, MapSet.new([332])) == []
    end

    test "faction-specific welcomes" do
      assert 303 in Tutorials.zone_due([2227], 167, 1, MapSet.new())
      refute 302 in Tutorials.zone_due([2227], 167, 1, MapSet.new())
      assert 302 in Tutorials.zone_due([2227], 166, 1, MapSet.new())
    end

    test "known? and packet" do
      assert Tutorials.known?(332)
      refute Tutorials.known?(999_999)
      assert %{tutorial_id: 332} = Tutorials.packet(332)
    end
  end
end
