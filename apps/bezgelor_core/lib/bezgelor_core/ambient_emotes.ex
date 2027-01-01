defmodule BezgelorCore.AmbientEmotes do
  @moduledoc """
  When a creature plays an ambient emote, and which (pure).

  The first comes at a random point of the first gap, so creatures of a kind do not play at
  once; later ones come every `gap_ms`, 75-125 % of it. A time overdue by more than a gap
  (the creature slept, fought or was dead) is drawn again instead of played, so a camp does
  not emote in unison when a player returns. Designed (docs/design/designed-values.md).
  `rand` returns a float in [0, 1).

  An emote that changes the stand state is held by the client until the stand state changes again, so a played
  emote is followed by the creature's return to its idle stand state after `hold_ms/1`. Not a drink or a meal: these are
  made sitting, and who has one stays seated until its next emote (`stays_seated?/2`).
  """

  @type entry :: %{gap_ms: pos_integer(), emotes: [{pos_integer(), pos_integer()}]}

  @doc "`{:wait, next_at}` or `{:play, next_at}` for a creature whose next emote is at `next_at` (nil: none yet)."
  @spec step(integer() | nil, pos_integer(), integer(), (-> float())) :: {:wait | :play, integer()}
  def step(next_at, gap, now, rand \\ &:rand.uniform/0)

  def step(nil, gap, now, rand), do: {:wait, first(gap, now, rand)}
  def step(next_at, gap, now, rand) when now - next_at > gap, do: {:wait, first(gap, now, rand)}
  def step(next_at, gap, now, rand) when now >= next_at, do: {:play, now + round(gap * (0.75 + rand.() / 2))}
  def step(next_at, _gap, _now, _rand), do: {:wait, next_at}

  defp first(gap, now, rand), do: now + 1 + trunc(rand.() * gap)

  @hold_cap_ms 3_000

  @doc """
  How long a played emote is held before the creature is put back to its idle stand state: 3 s, or half the gap when
  that is shorter, so it is over before the next one is due. Designed (docs/design/designed-values.md).
  """
  @spec hold_ms(pos_integer()) :: pos_integer()
  def hold_ms(gap), do: min(@hold_cap_ms, max(div(gap, 2), 1))

  # Emotes that play Default_Emote_Drink_Loop or Default_Emote_Eat_Loop: in the models of people both are made sitting, as
  # Default_Sit is, not standing.
  @meals [5, 6, 93, 114, 179, 243, 380, 381]
  # Default_Sit, which animals play too.
  @sit 37

  @doc """
  Does somebody with this entry stay seated after `emote`? After a drink or a meal, and when sitting is what they do between
  these. An animal that only sits down now and then gets up again.
  """
  @spec stays_seated?(entry(), pos_integer()) :: boolean()
  def stays_seated?(%{emotes: emotes}, @sit),
    do: Enum.any?(emotes, fn {emote, _} -> emote in @meals end)

  def stays_seated?(_entry, emote), do: emote in @meals

  @doc "What of `entry` is done standing, without the drinks and the meals; nil when nothing is left."
  @spec standing(entry()) :: entry() | nil
  def standing(%{emotes: emotes} = entry) do
    case Enum.reject(emotes, fn {emote, _weight} -> emote in @meals end) do
      [] -> nil
      kept -> %{entry | emotes: kept}
    end
  end

  # Emotes: Talk, Point and Wave open an exchange, No, Shrug and Yes answer; the rest (a laugh, a raised cup) does either.
  @opening [75, 122, 124]
  @answering [116, 117, 118]
  @either [113, 381]

  @doc "Does this entry consist mostly of what people do while they talk?"
  @spec talks?(entry()) :: boolean()
  def talks?(%{emotes: emotes}) do
    all = emotes |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    said =
      for {emote, weight} <- emotes, emote in (@opening ++ @answering ++ @either), do: weight

    2 * Enum.sum(said) > all
  end

  @doc "The part of `entry` that opens an exchange, or answers in one: all of it when nothing in it does."
  @spec part(entry(), :opens | :answers) :: entry()
  def part(%{emotes: emotes} = entry, turn) do
    other = if turn == :opens, do: @answering, else: @opening

    case Enum.reject(emotes, fn {emote, _weight} -> emote in other end) do
      [] -> entry
      kept -> %{entry | emotes: kept}
    end
  end

  @doc """
  Somebody opens an exchange at `now` in a pair with the common gap `gap`: `{answer_at, mine, theirs}`. The other answers as the
  first gesture ends (`hold_ms/1`); the next exchange begins 75-125 % of the gap after this one, and either may open it: `mine`
  and `theirs` are their next times, the one who does not open it due an answer's time later, should the other be busy by then.
  """
  @spec exchange(pos_integer(), integer(), (-> float())) :: {integer(), integer(), integer()}
  def exchange(gap, now, rand \\ &:rand.uniform/0) do
    next = now + round(gap * (0.75 + rand.() / 2))
    later = next + hold_ms(gap)
    {mine, theirs} = if rand.() < 0.5, do: {next, later}, else: {later, next}
    {now + hold_ms(gap), mine, theirs}
  end

  @doc "An emote of `entry`, picked by weight."
  @spec pick(entry(), (-> float())) :: pos_integer()
  def pick(%{emotes: [{first, _} | _] = emotes}, rand \\ &:rand.uniform/0) do
    roll = rand.() * (emotes |> Enum.map(&elem(&1, 1)) |> Enum.sum())

    Enum.reduce_while(emotes, roll, fn {emote, weight}, left ->
      if left < weight, do: {:halt, {:picked, emote}}, else: {:cont, left - weight}
    end)
    |> case do
      {:picked, emote} -> emote
      _rounding -> first
    end
  end
end
