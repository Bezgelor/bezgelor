defmodule BezgelorWorld.Progress.Owed do
  @moduledoc """
  The reputation a quest hand-in gave, as it is stored with the hand-in until the character's progress tracker has
  added it (`BezgelorDb.WriteBehind.Receipts`).
  """

  @type gain ::
          {:reputation_gain, non_neg_integer(), number(), :quest}
          | {:reputation_owed, non_neg_integer(), number()}

  @doc "The stored form of the gains of one hand-in."
  @spec entry([gain()]) :: map()
  def entry(gains) do
    %{
      "gains" =>
        for gain <- gains do
          case gain do
            {:reputation_gain, faction, amount, :quest} -> ["gain", faction, amount]
            {:reputation_owed, faction, amount} -> ["unlisted", faction, amount]
          end
        end
    }
  end

  @doc "The gains of a stored entry."
  @spec gains(map()) :: [gain()]
  def gains(%{"gains" => gains}) do
    for gain <- gains do
      case gain do
        ["gain", faction, amount] -> {:reputation_gain, faction, amount, :quest}
        ["unlisted", faction, amount] -> {:reputation_owed, faction, amount}
      end
    end
  end

  def gains(_entry), do: []
end
