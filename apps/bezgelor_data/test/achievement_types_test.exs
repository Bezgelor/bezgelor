defmodule BezgelorData.AchievementTypesTest do
  use ExUnit.Case, async: true

  alias BezgelorData.{AchievementTypes, Store}

  test "points follow NexusForever's AchievementPointEnum" do
    assert Enum.map(0..4, &AchievementTypes.points_for_enum/1) == [0, 10, 25, 50, 0]
  end

  test "implemented types describe the event they count" do
    assert %{kind: :kill_creature, style: :count} = AchievementTypes.info(1)
    assert %{kind: :kill_group, style: :count} = AchievementTypes.info(2)
    assert %{kind: :level, style: :reach} = AchievementTypes.info(54)
    assert %{kind: :quest, style: :checklist} = AchievementTypes.info(6)
    assert %{kind: :reputation, alt: :at_least} = AchievementTypes.info(42)
    assert %{kind: :spell_cast, style: :count} = AchievementTypes.info(26)
    assert AchievementTypes.info(12) == nil
  end

  test "every achievement of the type that counts casts names a spell and a number of casts" do
    rows = for %{achievementTypeId: 26} = a <- Store.list(:achievements), do: a
    assert length(rows) == 5

    for %{id: id, objectId: spell, value: casts} <- rows do
      assert {:ok, _} = Store.get(:spells, spell), "achievement #{id} counts #{spell}, which is no spell"
      assert casts > 0
    end

    assert %{objectId: 82_015, value: 10} = Enum.find(rows, &(&1.id == 6214))
  end

  test "the housing types: their rows and what they name" do
    rows = fn type -> for %{achievementTypeId: ^type} = a <- Store.list(:achievements), do: a end

    # Different plugs placed: 1, 4 and 8, and the 2 of the row retail withdrew.
    assert %{kind: :housing_plugs, style: :reach} = AchievementTypes.info(111)
    assert rows.(111) |> Enum.map(&{&1.id, &1.value}) |> Enum.sort() == [{4802, 2}, {4996, 1}, {4997, 4}, {4998, 8}]
    assert Enum.filter(1..7500, &AchievementTypes.retired?/1) == [4802]

    # A house by its size: the plot types the houses on sale are of.
    assert %{kind: :house_type} = AchievementTypes.info(114)
    sizes = MapSet.new(BezgelorData.Housing.plugs(), & &1.housingPlotTypeId)
    assert Enum.sort(Enum.map(rows.(114), & &1.objectId)) == [43, 44]
    assert Enum.all?(rows.(114), &(&1.objectId in sizes))

    assert %{kind: :housing_visitors, style: :reach} = AchievementTypes.info(112)
    assert %{kind: :housing_decor_bought, style: :count} = AchievementTypes.info(113)
    assert %{kind: :housing_neighbour} = AchievementTypes.info(109)

    # The premium FABkits: plugs, each with one item as its kit.
    assert %{kind: :plug_kit} = AchievementTypes.info(140)
    [%{id: id}] = rows.(140)
    plugs = for %{objectId: plug} <- Store.get_achievement_checklists(id), do: plug
    assert Enum.sort(plugs) == [535, 536, 537, 538]
    assert Enum.map([74_929, 74_932, 74_933, 74_934], &BezgelorData.Housing.kit_plugs/1) == [[535], [536], [537], [538]]
    assert BezgelorData.Housing.kit_plugs(4) == []
  end

  test "every other type has a reason" do
    assert {:script, _} = AchievementTypes.status(12)
    assert AchievementTypes.status(7) == :implemented
    assert AchievementTypes.status(80) == :implemented
    assert AchievementTypes.status(33) == :implemented
    assert AchievementTypes.status(35) == :implemented
    assert {:pvp, _} = AchievementTypes.status(87)
    assert AchievementTypes.status(1) == :implemented
    assert AchievementTypes.status(99_999) == :unknown
  end

  test "every type of a guild achievement is counted, or has a reason why not" do
    guild = for a <- Store.list(:achievements), Bitwise.band(a.flags, 4) != 0, do: a
    types = guild |> Enum.map(& &1.achievementTypeId) |> Enum.uniq() |> Enum.sort()

    assert Enum.filter(types, &(AchievementTypes.guild_status(&1) == :unknown)) == []
    # Kills, quests, salvage, crafts, medals, multi-kills, challenges, currency and influence
    counted = [1, 2, 3, 5, 33, 35, 57, 61, 72, 75, 89]
    assert Enum.filter(types, &(AchievementTypes.guild_status(&1) == :implemented)) == counted
    assert AchievementTypes.guild_implemented() == counted
  end

  test "the survey covers every type in Achievement.tbl" do
    survey = AchievementTypes.survey(Store.list(:achievements))
    assert length(survey) == 83
    assert Enum.sum(Enum.map(survey, & &1.count)) == 4943
    refute Enum.any?(survey, &(&1.status == :unknown)), "unclassified: #{inspect(Enum.filter(survey, &(&1.status == :unknown)))}"
  end
end
