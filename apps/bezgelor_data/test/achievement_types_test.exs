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

  test "the survey covers every type in Achievement.tbl" do
    survey = AchievementTypes.survey(Store.list(:achievements))
    assert length(survey) == 83
    assert Enum.sum(Enum.map(survey, & &1.count)) == 4943
    refute Enum.any?(survey, &(&1.status == :unknown)), "unclassified: #{inspect(Enum.filter(survey, &(&1.status == :unknown)))}"
  end
end
