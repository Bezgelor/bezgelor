defmodule BezgelorWorld.Quest.Contracts do
  @moduledoc """
  Contracts: the quests of the Contract Board (Quest2 type 13, flag 0x80000; 55 rows, all for level 50 characters).

  No creature gives or receives one. The client draws the board's offers itself from PeriodicQuestGroup and shows
  Accept and Turn In only while the player is at a board (`Contracts.lua`, `ContractsLib.IsAtContractBoard`), so the
  board, the Protostar Contract Dispenser (Creature2 69721, in Thayd and Illium), stands for giver and receiver.

  Only contracts whose step the server counts are given out (`countable?/1`); the others (PvP matches,
  events that do not run here) are refused with a line that says so, since a contract that never moves would only
  take one of the player's few places.

  A PvE contract handed in gives points for the PvE reward track (`track_points/1`).

  Not checked: whether the contract is among today's offers, which the client draws by itself.

  Designed (docs/design/designed-values.md, Quests).
  """

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.Challenge.QuestCredit
  alias BezgelorWorld.Quest.{ContentSteps, Info, Relations}

  @board 69_721

  # RewardPropertyPremiumModifier, property 37 (the client's `GetMaxActiveContracts`): 3, and 4 with Signature. The
  # client holds a Basic account to its 3.
  @max_active 4

  @kill_target_groups 8
  @virtual_collect 32
  # Steps the zone counts whatever their `data`: finished quests (`Quest.FinishedQuestSteps`), kills in quick succession
  # and interrupts (type 44, a CombatReward), and kills of a rank.
  @counted_types [39, 44, 46]
  # Earned currency. Renown only: Prestige is earned in PvP.
  @earn_currency 42
  @renown 2

  # PeriodicQuestGroup => contractQualityEnum of the three PvE groups (contractTypeEnum 2): Good, Excellent, Superb.
  @pve_quality %{52 => 1, 53 => 2, 54 => 3}
  # The client's `Contract:GetRewardTrackValue` reads a contract's points from this GameFormula, by quality.
  @points_formula 1193
  @points_by_quality %{1 => :dataint0, 2 => :dataint01, 3 => :dataint02}

  @doc "The Contract Board's Creature2 id."
  @spec board() :: non_neg_integer()
  def board, do: @board

  @doc "The most contracts a player has in progress at once."
  @spec max_active() :: pos_integer()
  def max_active, do: @max_active

  @doc "Is `info` a contract, and a Contract Board among the creatures the player can see?"
  @spec at_board?(Info.t(), Enumerable.t()) :: boolean()
  def at_board?(info, visible), do: Info.contract?(info) and @board in visible

  @doc """
  The points quest `quest_id` gives on the PvE reward track when it is handed in, as the client shows them on the
  Contract Board: 50, 150 or 450 by the contract's quality. nil for a quest that is no PvE contract, and for the four
  contracts of the Halon Ring, which have no group and so no quality.
  """
  @spec track_points(non_neg_integer()) :: pos_integer() | nil
  def track_points(quest_id) do
    with {:ok, row} <- Store.get(:quests, quest_id),
         quality when quality != nil <- Map.get(@pve_quality, Map.get(row, :periodicQuestGroupId)),
         {:ok, formula} <- Store.get_game_formula(@points_formula),
         points when is_integer(points) and points > 0 <-
           Map.get(formula, @points_by_quality[quality]) do
      points
    else
      _ -> nil
    end
  end

  @doc "Can the server count every step of this contract?"
  @spec countable?(Info.t()) :: boolean()
  def countable?(%{objectives: []}), do: false
  def countable?(%{objectives: objectives}), do: Enum.all?(objectives, &counted?/1)

  defp counted?(%{type: @kill_target_groups, data: group}),
    do: Paths.target_group_creatures(group) != [] or Relations.race_group?(group)

  defp counted?(%{type: @virtual_collect} = objective) do
    group = Map.get(objective, :target_group) || 0
    Paths.target_group_creatures(group) != [] or Relations.faction_group?(group)
  end

  defp counted?(%{type: type}) when type in @counted_types, do: true
  defp counted?(%{type: @earn_currency, data: currency}), do: currency == @renown
  defp counted?(%{id: id}), do: ContentSteps.step?(id) or QuestCredit.step?(id)
end
