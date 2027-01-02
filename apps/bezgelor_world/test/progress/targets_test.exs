defmodule BezgelorWorld.Progress.TargetsTest do
  @moduledoc "Which achievement TargetGroups a creature belongs to (types 1/9, 12, 3, 10/11)."
  use ExUnit.Case, async: true

  alias BezgelorData.{AchievementIndex, Store}
  alias BezgelorWorld.Progress.Targets

  # The first creature (in id order) satisfying `fun`.
  defp creature(fun) do
    Store.list(:creatures_full)
    |> Enum.sort_by(&Map.get(&1, :ID))
    |> Enum.find(fun)
    |> Map.fetch!(:ID)
  end

  test "a creature id group (type 9: the air-dropped creatures)" do
    assert 3564 in Targets.groups(28_048)
    assert 3564 in Targets.groups(23_214)
    refute 3564 in Targets.groups(1)
  end

  test "a race group (type 12): every creature of the races listed" do
    {:ok, group} = Store.get_target_group(7806)
    assert group.type == 12
    races = for i <- 0..6, id = Map.get(group, :"data#{i}"), id != 0, do: id
    id = creature(&(Map.get(&1, :unitRaceId) in races))
    assert 7806 in Targets.groups(id)
  end

  test "a faction group (type 3) includes the faction's descendants" do
    # 1430 ARCHIVE - Exiles article: TargetGroup of Faction2 171 (Exile)
    {:ok, a} = Store.get_achievement(1430)
    {:ok, group} = Store.get_target_group(a.objectId)
    assert group.type == 3 and group.data0 == 171

    child = creature(fn c -> Map.get(c, :factionId) != 171 and parent?(Map.get(c, :factionId), 171) end)
    assert a.objectId in Targets.groups(child)
  end

  test "a group of groups (type 10) holds the members of its groups" do
    # 1391's group (type 10) lists TargetGroups 2802 and 2804
    {:ok, a} = Store.get_achievement(1391)
    {:ok, group} = Store.get_target_group(a.objectId)
    assert group.type == 10
    {:ok, inner} = Store.get_target_group(group.data0)
    member = Enum.find(for(i <- 0..6, do: Map.get(inner, :"data#{i}")), &(&1 not in [0, nil]))

    if inner.type in [1, 9] do
      assert a.objectId in Targets.groups(member)
    end
  end

  # The Dominion (26), the Exiles (7916) and the Torine (7917) are counted by guild achievements only.
  test "every group of creatures a guild achievement counts has creatures" do
    counted =
      for %{kind: :kill_group} = a <- AchievementIndex.guild_all(), uniq: true, do: a.object_id

    assert Enum.all?([26, 7916, 7917], &(&1 in counted))

    # One creature of each race and faction
    found =
      Store.list(:creatures_full)
      |> Enum.uniq_by(&{Map.get(&1, :unitRaceId), Map.get(&1, :factionId)})
      |> Enum.flat_map(&Targets.groups(Map.get(&1, :ID)))

    assert counted -- found == []
  end

  test "an unknown creature belongs to nothing" do
    assert Targets.groups(999_999_999) == []
  end

  defp parent?(faction, ancestor) when faction in [0, nil], do: ancestor == 0

  defp parent?(faction, ancestor) do
    case Store.get_faction2(faction) do
      {:ok, f} -> f.faction2IdParent == ancestor or (f.faction2IdParent != 0 and parent?(f.faction2IdParent, ancestor))
      :error -> false
    end
  end
end
