defmodule BezgelorWorld.ChallengeQuestCreditTest do
  @moduledoc """
  Which quest steps a completed challenge does (`Challenge.QuestCredit`), checked against the steps' own
  texts (docs/design/designed-values.md, "Quest steps a challenge does").
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Challenge.QuestCredit

  # "Complete 5 Challenges", and the two "Complete Challenges".
  @any [18_882, 21_212, 21_367]

  defp steps(challenge_id, tiers \\ 1),
    do: Enum.sort(QuestCredit.objectives(challenge_id, tiers) -- @any)

  test "every challenge counts for the steps that ask for any" do
    for id <- [40, 1079, 1134], do: assert(@any -- QuestCredit.objectives(id, 1) == [])
  end

  test "a race does the step that names it, and no other race's" do
    assert steps(1079) == [19_024]
    assert steps(1134) == [21_134, 21_138]
    assert steps(1094) == [18_174]
    assert steps(40) == []
  end

  test "gold medals in Arcterra, and challenges on housing plots" do
    # Poaching Pumera, in WorldZone 4762 (Arcterra).
    assert steps(1127, 2) == []
    assert steps(1127, 3) == [21_139, 21_140]
    assert steps(1134, 3) == [21_134, 21_138, 21_139, 21_140]
    # A gold medal elsewhere.
    assert steps(40, 3) == []
    # Super Brawl!, in WorldZone 1630 (Housing).
    assert steps(1132) == [21_525, 21_526]
  end

  test "a later medal of a run does the steps that ask for it, and no step of the first again" do
    # Poaching Pumera and Spirited Snowdrift Sprint's race, both in Arcterra.
    for id <- [1127, 1134] do
      assert QuestCredit.medal_objectives(id, 1, true) == QuestCredit.objectives(id, 1)
      assert QuestCredit.medal_objectives(id, 2, false) == []
      assert Enum.sort(QuestCredit.medal_objectives(id, 3, false)) == [21_139, 21_140]
    end

    # A time-tiered run that ends with gold: its one medal does them all.
    assert QuestCredit.medal_objectives(1134, 3, true) == QuestCredit.objectives(1134, 3)
  end

  test "each step exists, as ActivateEntity (5) or CompleteChallenge (47)" do
    for id <- [1079, 1094, 1134, 1127, 1132], step <- QuestCredit.objectives(id, 3) do
      assert {:ok, %{type: type}} = Store.get(:quest_objectives, step)
      assert type in [5, 47]
    end
  end
end
