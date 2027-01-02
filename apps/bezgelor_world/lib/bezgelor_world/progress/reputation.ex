defmodule BezgelorWorld.Progress.Reputation do
  @moduledoc """
  Reputation rules (pure): levels and standings, which factions the client
  tracks, and what a quest or a kill is worth.

  ## What the client does

  The server sends reputation as `Faction2 id -> float` (the list in
  ServerPlayerCreate, then ServerReputationUpdate **deltas**). The client keeps
  the totals, works the level out itself and builds the window from Faction2.
  The level function was read from the client (`0x1407a2a00`):

      value >= 32000 Beloved (10)   >= 16000 Esteemed (9)   >= 8000 Popular (8)
            >= 4000  Accepted (7)   >= 2000  Liked (6)      > -2000 Neutral (5)
            > -4000  Wary (4)       > -8000  Disliked (3)   > -16000 Shunned (2)
            > -32000 Hated (1)      otherwise Reviled (0)

  (NexusForever's `FactionNode.GetFactionLevel` has the positive half right
  but is one step off for negative values: it calls -2000 Wary where the
  client calls it Neutral.) Level names are the client's text ids 12345-12355.

  The client ignores an update for the player's own base faction, for a delta
  of 0, and for a Faction2 with flag bit 0 set or no name. `tracked?/1` is that
  rule.

  ## What the server decides

  See `docs/design/designed-values.md` (area "Reputation") for the basis of
  each: the amount a quest gives when its row has no override, whose reputations
  it gives and the main faction's share of them, kill reputation,
  and the bounds.
  """

  alias BezgelorData.Store

  @type amounts :: %{non_neg_integer() => float()}

  # FactionLevel (client ladder) with its name text id (Reviled 12345 .. Beloved 12355)
  @levels [
    {0, 12345, "Reviled"},
    {1, 12346, "Hated"},
    {2, 12347, "Shunned"},
    {3, 12348, "Disliked"},
    {4, 12349, "Wary"},
    {5, 12350, "Neutral"},
    {6, 12351, "Liked"},
    {7, 12352, "Accepted"},
    {8, 12353, "Popular"},
    {9, 12354, "Esteemed"},
    {10, 12355, "Beloved"}
  ]

  # Lower bound of each level >= Neutral and upper bound of each level below it.
  @positive_floors %{6 => 2000.0, 7 => 4000.0, 8 => 8000.0, 9 => 16000.0, 10 => 32000.0}
  @negative_ceilings %{0 => -32000.0, 1 => -16000.0, 2 => -8000.0, 3 => -4000.0, 4 => -2000.0}

  # Where a gain stops: the client's own maximum, Beloved. Its GetReputationLevels gives level 10
  # the bounds 32000 to 32000, and retail discarded what went beyond it (patch 1.0.9, 1 July 2014).
  @gain_cap 32_000.0

  # Designed bounds on the stored amount. Characters from before the gain cap hold more than
  # 32,000 and keep it; an explicit admin setting can still reach the maximum.
  @max_amount 42_000.0
  @min_amount -42_000.0

  # The players' base factions and their roots in the reputation window: The Exiles, The Dominion
  @dominion 166
  @exile 167
  @main_factions [903, 914]

  # Per cent of a quest's local reputations that the main faction gets too (see designed-values.md)
  @main_share_percent 8

  # Faction2.flags
  @flag_untracked 1
  @flag_label 2
  @flag_tab 4

  # Designed kill reputation (see designed-values.md); config :bezgelor_world, :kill_reputation
  @kill_amount 5.0
  @kill_cap 4000.0

  @doc "The client's reputation level (0 Reviled .. 10 Beloved) for an amount."
  @spec level(number()) :: 0..10
  def level(amount) when amount > 0 do
    cond do
      amount >= 32_000 -> 10
      amount >= 16_000 -> 9
      amount >= 8_000 -> 8
      amount >= 4_000 -> 7
      amount >= 2_000 -> 6
      true -> 5
    end
  end

  def level(amount) do
    cond do
      amount <= -32_000 -> 0
      amount <= -16_000 -> 1
      amount <= -8_000 -> 2
      amount <= -4_000 -> 3
      amount <= -2_000 -> 4
      true -> 5
    end
  end

  @doc "Name of a level."
  @spec level_name(0..10) :: String.t()
  def level_name(level) do
    {_, _, name} = Enum.find(@levels, fn {l, _, _} -> l == level end)
    name
  end

  @doc "All levels as `{level, name}`."
  @spec levels() :: [{0..10, String.t()}]
  def levels, do: Enum.map(@levels, fn {l, _, n} -> {l, n} end)

  @doc """
  The amounts a level spans, `{min, max}` (the bar in the window: Neutral is
  -2000 to 2000, Beloved is 32000 at both ends, as the client has it).
  """
  @spec range(0..10) :: {float(), float()}
  def range(10), do: {@gain_cap, @gain_cap}
  def range(0), do: {@min_amount, -32_000.0}
  def range(5), do: {-2000.0, 2000.0}
  def range(level) when level > 5, do: {@positive_floors[level], @positive_floors[level + 1]}
  def range(level), do: {@negative_ceilings[level - 1], @negative_ceilings[level]}

  @doc "A standing: amount, level, name and the bar's bounds."
  @spec standing(number()) :: map()
  def standing(amount) do
    level = level(amount)
    {min, max} = range(level)
    %{amount: amount * 1.0, level: level, name: level_name(level), min: min, max: max}
  end

  @doc """
  The amount a player of `player_faction` counts from with a faction it has none with.

  The client starts such an entry at the amount of the level the relationship rows give (0x140787690, the amounts at
  0x1407a2950: Reviled -32000, Hated -16000, ... Beloved 32000), and it files every row under both of its factions
  (0x140716f5f and 0x140716f74 add it twice, 0x140717365 under the second), so a creature faction's row towards the
  players counts for the player too. The Torine of Wilderrun (1240, Reviled towards 165) start at -32000, and the
  32000 of "The Deathbringer's Sword" (6424) make them Neutral, yellow, as recorded.

  Only a hostile start is kept. A faction of the reputation window starts at 0: a player's own side does by its rows,
  and for the other side's (the seven quests in designed-values.md, "A quest gives the reputations of the player's own
  side") that is our choice. So is 0 for the few friendly combat factions a quest names (Nomad Crew 1150, Thermock
  Hold 786), as before.
  """
  @spec starting_amount(non_neg_integer(), non_neg_integer() | nil) :: float()
  def starting_amount(faction_id, player_faction) do
    if player_faction == nil or tab?(faction_id) or reputation_faction?(faction_id),
      do: 0.0,
      else: faction_id |> row_level(player_faction) |> hostile_amount()
  end

  # The nearest row between the two, whichever of them it names first: the faction's ancestors outermost, as the
  # client looks (0x140787760).
  defp row_level(faction_id, player_faction) do
    own = ancestors_and_self(player_faction)

    Enum.find_value(ancestors_and_self(faction_id), 5, fn target ->
      Enum.find_value(own, &(row(&1, target) || row(target, &1)))
    end)
  end

  defp row(from, to) do
    from
    |> Store.get_faction2_relationships()
    |> Enum.find_value(&if(&1.factionId1 == to, do: Map.get(&1, :factionLevel, 0)))
  end

  defp hostile_amount(level), do: Map.get(@negative_ceilings, level, 0.0)

  @doc "Clamp an amount to the stored bounds."
  @spec clamp(number()) :: float()
  def clamp(amount), do: amount |> max(@min_amount) |> min(@max_amount) |> Kernel.*(1.0)

  @doc "The amount every gain stops at: 32,000, Beloved."
  @spec gain_cap() :: float()
  def gain_cap, do: @gain_cap

  @doc """
  Add `delta` to a faction's amount in `amounts`. Returns the new amounts and
  what changed (`nil` when nothing did - an untracked faction or no change).

  A gain stops at `gain_cap/0`, or at `cap` when that is lower (kills): it is cut,
  not refused. An amount already at or above the ceiling is left as it is, never
  lowered to it. A loss counts from the real amount, so it lowers one above the
  ceiling too. `uncapped: true` is an explicit admin setting: only the stored
  bounds apply. `from:` is what a faction without an amount counts from
  (`starting_amount/2`), 0 without it.
  """
  @spec apply_delta(amounts(), non_neg_integer(), number(), keyword()) ::
          {amounts(), map() | nil}
  def apply_delta(amounts, faction_id, delta, opts \\ []) do
    old = Map.get(amounts, faction_id) || Keyword.get(opts, :from, 0.0)
    ceiling = ceiling(opts)

    new =
      cond do
        delta <= 0 -> max(old + delta, @min_amount) * 1.0
        old >= ceiling -> old
        true -> min(old + delta, ceiling) * 1.0
      end

    applied = new - old

    if applied == 0.0 do
      {amounts, nil}
    else
      {Map.put(amounts, faction_id, new),
       %{
         faction_id: faction_id,
         old: old,
         new: new,
         delta: applied,
         old_level: level(old),
         new_level: level(new)
       }}
    end
  end

  defp ceiling(opts) do
    if opts[:uncapped], do: @max_amount, else: min(Keyword.get(opts, :cap, @gain_cap), @gain_cap)
  end

  @doc """
  Does the client track reputation with this faction? (Faction2 flag bit 0
  clear and a name text; the client drops updates for any other.)
  """
  @spec tracked?(non_neg_integer()) :: boolean()
  def tracked?(faction_id) do
    case Store.get_faction2(faction_id) do
      {:ok, f} ->
        Bitwise.band(Map.get(f, :flags, 0), @flag_untracked) == 0 and
          Map.get(f, :localizedTextIdName, 0) != 0

      :error ->
        false
    end
  end

  @doc """
  Is the faction one the reputation window lists: tracked, not a header, and
  under one of the window's tabs (an ancestor with Faction2 flag bit 2, e.g.
  The Exiles 903, The Dominion 914, Unaligned 984)? Factions outside the tabs
  (NPC groups, the Player root) are combat factions, not reputations.
  """
  @spec reputation_faction?(non_neg_integer()) :: boolean()
  def reputation_faction?(faction_id) do
    tracked?(faction_id) and not label?(faction_id) and under_tab?(faction_id, 0)
  end

  defp under_tab?(_, 16), do: false

  defp under_tab?(faction_id, depth) do
    case Store.get_faction2(faction_id) do
      {:ok, %{faction2IdParent: 0}} -> false
      {:ok, %{faction2IdParent: parent}} -> tab?(parent) or under_tab?(parent, depth + 1)
      _ -> false
    end
  end

  defp tab?(faction_id) do
    case Store.get_faction2(faction_id) do
      {:ok, f} -> Bitwise.band(Map.get(f, :flags, 0), @flag_tab) != 0
      :error -> false
    end
  end

  @doc "Is the Faction2 a header in the reputation window (flag bit 1)?"
  @spec label?(non_neg_integer()) :: boolean()
  def label?(faction_id) do
    case Store.get_faction2(faction_id) do
      {:ok, f} -> Bitwise.band(Map.get(f, :flags, 0), @flag_label) != 0
      :error -> false
    end
  end

  @doc "The faction's name from the client text table (\"Faction 123\" when unknown)."
  @spec name(non_neg_integer()) :: String.t()
  def name(faction_id) do
    with {:ok, f} <- Store.get_faction2(faction_id),
         {:ok, text} <- BezgelorData.get_text(Map.get(f, :localizedTextIdName, 0)) do
      text
    else
      _ -> "Faction #{faction_id}"
    end
  end

  @doc """
  The player's main faction in the reputation window, the root the reputations of its side
  stand under: The Dominion (914) for a Dominion character (166), The Exiles (903) for an Exile (167).
  """
  @spec main_faction(non_neg_integer() | nil) :: non_neg_integer() | nil
  def main_faction(@dominion), do: 914
  def main_faction(@exile), do: 903
  def main_faction(_), do: nil

  @doc """
  Of a quest's reputations (`Quest.Info.reward_reputations/1`), those a player of `player_faction`
  gets. A quest for both sides can name a local faction of each: the player then gets all but the other
  side's. A quest with none of the player's side gives what it names.
  """
  @spec own_side([{non_neg_integer(), integer()}], non_neg_integer() | nil) ::
          [{non_neg_integer(), integer()}]
  def own_side(rewards, player_faction) do
    main = main_faction(player_faction)

    if Enum.any?(rewards, fn {faction, _} -> main != nil and root(faction) == main end),
      do:
        Enum.reject(rewards, fn {faction, _} -> root(faction) in (@main_factions -- [main]) end),
      else: rewards
  end

  @doc """
  A quest's reputations (`own_side/2`), or a challenge medal's, with the share of the player's main faction: 8
  % of the sum of those with factions under it, cut to a whole number. It is one amount with what the quest
  gives the main faction itself, which earns no share, and follows the first local reputation. Kills, spells
  and `/c reputation` give none. The basis is in designed-values.md, "A quest's reputation also reaches the
  player's main faction".
  """
  @spec with_main_share([{non_neg_integer(), integer()}], non_neg_integer() | nil) ::
          [{non_neg_integer(), integer()}]
  def with_main_share(rewards, player_faction) do
    main = main_faction(player_faction)
    local? = fn {faction, _} -> main != nil and faction != main and root(faction) == main end
    share = div(@main_share_percent * sum(Enum.filter(rewards, local?)), 100)

    if share == 0 do
      rewards
    else
      {direct, rest} = Enum.split_with(rewards, fn {faction, _} -> faction == main end)
      {before, [first | others]} = Enum.split_while(rest, &(not local?.(&1)))
      before ++ [first, {main, share + sum(direct)} | others]
    end
  end

  defp sum(rewards), do: rewards |> Enum.map(&elem(&1, 1)) |> Enum.sum()

  defp root(faction_id), do: faction_id |> ancestors_and_self() |> List.last()

  @doc """
  The factions that a creature of `creature_faction` is an enemy of and that a
  player of `player_faction` can serve by killing it, wherever it stands:
  tracked, non-label factions that regard the creature's faction as an enemy (a Faction2Relationship
  row creature faction -> faction at level Reviled or Hated, on the creature's
  faction or one of its ancestors) and that the player's own faction is not at
  odds with.
  """
  @spec kill_factions(non_neg_integer(), non_neg_integer()) :: [non_neg_integer()]
  def kill_factions(creature_faction, player_faction) do
    enemies_of = enemy_index()

    creature_faction
    |> ancestors_and_self()
    |> Enum.flat_map(&Map.get(enemies_of, &1, []))
    |> Enum.uniq()
    |> Enum.filter(fn faction ->
      reputation_faction?(faction) and
        BezgelorWorld.Faction.disposition(faction, player_faction) != :hostile
    end)
    |> Enum.sort()
  end

  @doc """
  `[{faction_id, amount, cap}]` earned for a kill of a creature of `creature_faction`
  at a place whose kills pay `place_factions` (`BezgelorWorld.Progress.KillZones`):
  of the factions it is an enemy of, only those of the place.
  """
  @spec kill_gains(non_neg_integer(), non_neg_integer(), [non_neg_integer()]) ::
          [{non_neg_integer(), float(), float()}]
  def kill_gains(_creature_faction, _player_faction, []), do: []

  def kill_gains(creature_faction, player_faction, place_factions) do
    {amount, cap} = kill_settings()

    for faction <- kill_factions(creature_faction, player_faction),
        faction in place_factions,
        do: {faction, amount, cap}
  end

  @doc "Reputation per kill and the level kills stop at: `{amount, cap}` (config `:kill_reputation`)."
  @spec kill_settings() :: {float(), float()}
  def kill_settings do
    config = Application.get_env(:bezgelor_world, :kill_reputation, [])
    {Keyword.get(config, :amount, @kill_amount) * 1.0, Keyword.get(config, :cap, @kill_cap) * 1.0}
  end

  # {creature faction => [factions that count it an enemy]}, from Faction2Relationship.
  defp enemy_index do
    key = {__MODULE__, :enemy_index}

    case :persistent_term.get(key, nil) do
      nil ->
        # A row "factionId0 regards factionId1 at level N" with N <= Hated says
        # faction 0 treats faction 1 as an enemy: killing faction 0's creatures
        # serves faction 1.
        index =
          Store.list_faction_relationships()
          |> Enum.filter(&(Map.get(&1, :factionLevel, 5) <= 1 and &1.factionId0 != &1.factionId1))
          |> Enum.group_by(& &1.factionId0, & &1.factionId1)

        :persistent_term.put(key, index)
        index

      cached ->
        cached
    end
  end

  defp ancestors_and_self(faction_id, depth \\ 0)
  defp ancestors_and_self(0, _), do: []
  defp ancestors_and_self(_, 16), do: []

  defp ancestors_and_self(faction_id, depth) do
    case Store.get_faction2(faction_id) do
      {:ok, f} -> [faction_id | ancestors_and_self(Map.get(f, :faction2IdParent, 0), depth + 1)]
      :error -> [faction_id]
    end
  end
end
