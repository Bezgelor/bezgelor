defmodule BezgelorWorld.Challenge.QuestCredit do
  @moduledoc """
  The quest steps a completed challenge does.

  The client's tables do not name the challenge of such a step. A step "Complete the Resonance Runner
  challenge" (QuestObjective 19024) is an ActivateEntity step (type 5) whose `data` is 63568, the same
  for another race, or 0, and "Complete Challenges" (21212) is type 47, CompleteChallenge, with `data` 0.
  What each asks for is read from its text, so the pairs are listed here
  (docs/design/designed-values.md, "Quest steps a challenge does").
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Challenge

  # The steps that name one challenge.
  @named %{
    # "Complete the Resonance Runner challenge" (Running for Research, 9968)
    1079 => [19_024],
    # "Complete the Gourd Bobbing Challenge" (Bobbing for Bob, 9516)
    1094 => [18_174],
    # "Complete the challenge Diabolic Drift Dash" (Spirited Snowdrift Sprint, 10446 and 10449)
    1134 => [21_134, 21_138]
  }

  # "Complete 5 Challenges" (Five by Five, 9890); "Complete Challenges anywhere across Nexus"
  # (Challenge Accepted, 10503 and 10536).
  @any [18_882, 21_212, 21_367]

  # "Complete Challenges on housing plots" (B-Roll Footage, 10636 and 10637): WorldZone 1630, Housing.
  @housing 1630
  @on_housing_plots [21_525, 21_526]

  # "Earn Gold medals in challenges throughout Arcterra" (A Chilling Challenge, 10450 and 10451).
  @arcterra 4762
  @arcterra_gold [21_139, 21_140]
  @gold 3

  @doc "The QuestObjective ids that completing challenge `challenge_id` with `tiers` medals (1 to 3) advances by one."
  @spec objectives(non_neg_integer(), non_neg_integer()) :: [non_neg_integer()]
  def objectives(challenge_id, tiers) do
    zones = challenge_id |> zone_id() |> with_parents(8)

    Map.get(@named, challenge_id, []) ++
      @any ++
      if(@housing in zones, do: @on_housing_plots, else: []) ++
      if(@arcterra in zones and tiers >= @gold, do: @arcterra_gold, else: [])
  end

  @doc """
  The QuestObjective ids that medal `tier` of a run advances by one, each once in the run: with the run's first medal
  (`first?`) all it reaches, with a later one those that ask for it.
  """
  @spec medal_objectives(non_neg_integer(), pos_integer(), boolean()) :: [non_neg_integer()]
  def medal_objectives(challenge_id, tier, true), do: objectives(challenge_id, tier)

  def medal_objectives(challenge_id, tier, false),
    do: objectives(challenge_id, tier) -- objectives(challenge_id, tier - 1)

  @doc "Is QuestObjective `objective_id` one that a completed challenge does?"
  @spec step?(non_neg_integer()) :: boolean()
  def step?(objective_id) do
    objective_id in @any or objective_id in @on_housing_plots or objective_id in @arcterra_gold or
      Enum.any?(@named, fn {_challenge, steps} -> objective_id in steps end)
  end

  defp zone_id(challenge_id) do
    case Challenge.info(challenge_id) do
      %{zone_id: zone_id} -> zone_id
      _ -> 0
    end
  end

  # The zone and the zones it lies in.
  defp with_parents(id, depth) when is_integer(id) and id > 0 and depth > 0 do
    case Store.get(:zones, id) do
      {:ok, zone} -> [id | with_parents(Map.get(zone, :parent_zone_id), depth - 1)]
      _ -> [id]
    end
  end

  defp with_parents(_id, _depth), do: []
end
