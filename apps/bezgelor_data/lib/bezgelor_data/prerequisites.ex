defmodule BezgelorData.Prerequisites do
  @moduledoc """
  What a Prerequisite row says by itself, without a unit: how its comparisons read, how its
  conditions join, and whether a character of a level passes it (`at_level/2`).

  `BezgelorWorld.Spell.Prerequisite` evaluates whole rows for units and takes the comparisons and the joining
  from here. Code below the world app asks `at_level/2`: when a slot of the Limited Action Set opens
  (`BezgelorData.Abilities.slot_unlocks/0`).
  """

  import Bitwise

  alias BezgelorData.Store

  # PrerequisiteType: Level, TrueLevel (the level without scaling, the same here) and OtherPrerequisite.
  @level [1, 177]
  @other 11
  @not_equal 2

  @type verdict :: boolean() | :unknown

  @doc """
  PrerequisiteComparison as the client's evaluator reads it (WildStar64.exe 1.7.8.16042, FUN_1404a2090 and its
  float twin FUN_1404a2010, called as compare(comparison, actual, value)): 3 is "greater than" and 4 "greater than
  or equal", 5 "less than" and 6 "less than or equal". NexusForever's enum names 3 and 4 the other way
  round, and 5 and 6 likewise; the data agrees with the client (116 level conditions "4, 50" would be
  unreachable at the level cap read as "> 50"). `:unhandled` for any other. See
  apps/bezgelor_data/priv/semantics/prerequisites.json.
  """
  @spec compare(non_neg_integer(), term(), term()) :: boolean() | :unhandled
  def compare(1, actual, value), do: actual == value
  def compare(2, actual, value), do: actual != value
  def compare(3, actual, value), do: actual > value
  def compare(4, actual, value), do: actual >= value
  def compare(5, actual, value), do: actual < value
  def compare(6, actual, value), do: actual <= value
  def compare(_comparison, _actual, _value), do: :unhandled

  @doc """
  The verdicts of a row's conditions as one. The client reads only bit 0 of `flags` (FUN_1404a1ca0): clear AND, set
  OR. One false settles an AND and one true an OR; else one `:unknown` leaves the whole unknown.
  """
  @spec join([verdict()], non_neg_integer()) :: verdict()
  def join(verdicts, flags) do
    settles = band(flags, 1) == 1

    cond do
      settles in verdicts -> settles
      :unknown in verdicts -> :unknown
      true -> not settles
    end
  end

  @doc """
  Does a character of `level` pass prerequisite `id`, as far as the level tells? A condition on anything else (an
  item, a path) is `:unknown`, and so is the whole unless a level condition settles it. 0 always passes, a
  row that is not there never does.
  """
  @spec at_level(non_neg_integer() | nil, integer()) :: verdict()
  def at_level(id, level), do: at_level(id, level, 0)

  defp at_level(id, _level, _depth) when id in [0, nil], do: true

  # Nesting is shallow in the data; the depth guard only stops a cycle.
  defp at_level(_id, _level, depth) when depth >= 8, do: :unknown

  defp at_level(id, level, depth) do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        for(
          i <- 0..2,
          type = column(row, :prerequisiteTypeId, i),
          type != 0,
          do: condition(type, row, i, level, depth)
        )
        |> join(Map.get(row, :flags, 0))

      :error ->
        false
    end
  end

  defp condition(type, row, i, level, _depth) when type in @level do
    case compare(column(row, :prerequisiteComparisonId, i), level, column(row, :value, i)) do
      :unhandled -> :unknown
      passes? -> passes?
    end
  end

  # (a nested id of 0 names no row, so it is not met, as the client has it)
  defp condition(@other, row, i, level, depth) do
    id = column(row, :objectId, i)
    nested = id != 0 and at_level(id, level, depth + 1)

    if column(row, :prerequisiteComparisonId, i) == @not_equal and is_boolean(nested),
      do: not nested,
      else: nested
  end

  defp condition(_type, _row, _i, _level, _depth), do: :unknown

  defp column(row, name, i), do: Map.get(row, :"#{name}#{i}", 0)
end
