defmodule BezgelorMod.AccountAchievements.ClassifyTest do
  use ExUnit.Case, async: true

  alias BezgelorMod.AccountAchievements.Classify

  # Ids from Achievement.tbl: 5084 "Realm First: ..." (type 116), 3094 needs a class (prerequisite type 3) and
  # is a PvP achievement (every class-specific achievement in the table is), 1249 is in the Paths category,
  # 2475 under PvP, 1720 is a quest achievement.
  test "the categories the exclude setting names" do
    assert Classify.categories(5084) == [:realm_first]
    assert Classify.categories(3094) == [:class, :pvp]
    assert Classify.categories(1249) == [:path]
    assert Classify.categories(2475) == [:pvp]
    assert Classify.categories(1720) == []
  end

  test "an achievement the tables do not know has no category" do
    assert Classify.categories(99_999_999) == []
  end

  test "excluded?/2 reads the comma separated setting" do
    assert Classify.excluded?(5084, "realm_first,pvp")
    assert Classify.excluded?(2475, " realm_first , pvp ")
    assert Classify.excluded?(3094, "class")
    refute Classify.excluded?(3094, "realm_first,path")
    refute Classify.excluded?(1720, "realm_first,class,path,pvp")
    refute Classify.excluded?(5084, "")
    refute Classify.excluded?(5084, "nonsense")
  end
end
