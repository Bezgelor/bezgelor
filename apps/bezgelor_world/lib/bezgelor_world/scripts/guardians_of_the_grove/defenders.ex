defmodule BezgelorWorld.Scripts.GuardiansOfTheGrove.Defenders do
  @moduledoc """
  Who takes part in the battle of Guardians of the Grove. Pure: `Battle` tells it what the players do, and asks it how many a wave comes for
  (`count/3`) and who is rewarded at the end (`took_part?/2`). Retail asked for an active participant (patch 2014-08-07) and gives no measure of
  it; this one is ours (docs/design/designed-values.md, "Guardians of the Grove").

  A player takes part by

    * growing a Seed of Hope: `planted/3`;
    * fighting the Strain or its Anti-Primals, or healing somebody who does: `fought/5`. Both put threat on the enemy's list, so a player
      fights in a turn in which theirs has grown on any of the units, or in which they have struck one down, and they have cast something
      themselves a moment ago. The threat a unit gives whoever it goes for by itself, and what an effect on the player does to an attacker, are
      none of their doing.

  A reward asks for some fighting or healing, whatever was planted. To be in the event, or to be attacked, is not taking part. Players are
  named by their character id, so one who leaves the grove, dies or logs in again is the same player.
  """

  # What a seed is worth in turns (two seconds) of fighting, and how many make a player one of the battle's: half a minute's fight.
  @seed 5
  @enough 15
  # The turns of fighting or healing among them that nobody is rewarded without: ten seconds.
  @fights 5
  # For how long a cast of the player's own carries their fight: what it leaves on others (12 s of ticks) runs out in that time.
  @cast_ms 15_000
  # For how long a player counts for the size of the next wave after the last thing they did: the rest between two rounds and a minute.
  @recent_ms 180_000

  @type character :: non_neg_integer()
  @type t :: %{
          turns: %{character() => pos_integer()},
          fights: %{character() => pos_integer()},
          last: %{character() => integer()},
          threat: map()
        }

  @spec new() :: t()
  def new, do: %{turns: %{}, fights: %{}, last: %{}, threat: %{}}

  @doc "`character` has grown a seed."
  @spec planted(t(), character(), integer()) :: t()
  def planted(defenders, character, now), do: act(defenders, character, @seed, now)

  @doc """
  A turn of the fight: `threat` is what stands on the enemy's lists now, `%{{unit, character} => threat}`, `killers` who has struck down a unit
  since the last turn (its list is gone), and `casts` when each character last cast something themselves (nil or absent: never). Returns the
  characters who fought in the turn too.
  """
  @spec fought(
          t(),
          %{{term(), character()} => number()},
          [character()],
          %{character() => integer() | nil},
          integer()
        ) ::
          {t(), [character()]}
  def fought(defenders, threat, killers, casts, now) do
    grown =
      for {{_unit, character} = key, n} <- threat,
          n > max(Map.get(defenders.threat, key, 0), BezgelorCore.AI.opening_threat()),
          do: character

    fighters =
      for character <- grown ++ killers,
          at = casts[character],
          now - at <= @cast_ms,
          uniq: true,
          do: character

    defenders = %{
      defenders
      | threat: threat,
        fights: Enum.reduce(fighters, defenders.fights, &Map.update(&2, &1, 1, fn n -> n + 1 end))
    }

    {Enum.reduce(fighters, defenders, &act(&2, &1, 1, now)), fighters}
  end

  defp act(defenders, character, turns, now) do
    %{
      defenders
      | turns: Map.update(defenders.turns, character, turns, &(&1 + turns)),
        last: Map.put(defenders.last, character, now)
    }
  end

  @doc "How many of the characters `here` have taken part lately, one at least: the size the battle is scaled by."
  @spec count(t(), [character()], integer()) :: pos_integer()
  def count(defenders, here, now) do
    lately =
      for {character, last} <- defenders.last,
          now - last <= @recent_ms,
          into: MapSet.new(),
          do: character

    here |> Enum.count(&(&1 in lately)) |> max(1)
  end

  @doc "Has `character` done enough to be rewarded when the battle is won?"
  @spec took_part?(t(), character()) :: boolean()
  def took_part?(defenders, character),
    do:
      Map.get(defenders.turns, character, 0) >= @enough and
        Map.get(defenders.fights, character, 0) >= @fights
end
