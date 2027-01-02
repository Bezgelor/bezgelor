defmodule BezgelorWorld.Matching.Data do
  @moduledoc """
  The group finder's static data: the client's MatchingGameMap (99 maps),
  MatchingGameType (69 types: match type, team size, level range, flags,
  timings) and MatchingRandomReward (the random queue's bonus per match type)
  tables joined into one record per map, plus which maps the server can run.

  A map is **available** when this server can put a team into it: an
  instanced world with instance data and a start position (the F4b instance
  documents). PvP maps are available when they are unrated battlegrounds or open
  arenas whose instance data has a `pvp` block and a start for each team
  (Walatiki Temple, the Slaughterdome); rated battlegrounds, rated arenas and
  warplots are not built.
  NexusForever's `MatchingQueueValidator` refuses the same way, with
  UnableToQueue, for a world without a map entrance. The portal lists the
  unavailable ones so it is clear what is missing.

  Names come from the client's text table.
  """

  alias BezgelorData.{Instances, Store}
  alias BezgelorWorld.Matching.Rules

  @type map_info :: %{
          id: non_neg_integer(),
          game_type_id: non_neg_integer(),
          world_id: non_neg_integer(),
          name: String.t(),
          match_type: non_neg_integer(),
          team_size: pos_integer(),
          min_level: non_neg_integer(),
          max_level: non_neg_integer(),
          type_flags: non_neg_integer(),
          veteran?: boolean(),
          prerequisite_id: non_neg_integer(),
          prep_ms: non_neg_integer(),
          match_ms: non_neg_integer()
        }

  @doc "Every map with a game type (the table has a few without; they can't be queued)."
  @spec maps() :: [map_info()]
  def maps do
    case :persistent_term.get({__MODULE__, :maps}, nil) do
      nil ->
        maps = build()
        :persistent_term.put({__MODULE__, :maps}, maps)
        maps

      maps ->
        maps
    end
  end

  @doc "Forget the cache (tests, data reload)."
  def reset, do: :persistent_term.erase({__MODULE__, :maps})

  @doc "A map by MatchingGameMap id."
  @spec map(non_neg_integer()) :: map_info() | nil
  def map(id), do: Enum.find(maps(), &(&1.id == id))

  @doc "The maps of a MatchingGameType (the client queues a game type for arenas and random picks)."
  @spec maps_for_game_type(non_neg_integer()) :: [map_info()]
  def maps_for_game_type(game_type_id), do: Enum.filter(maps(), &(&1.game_type_id == game_type_id))

  @doc "The maps of a match type."
  @spec maps_for_match_type(non_neg_integer()) :: [map_info()]
  def maps_for_match_type(match_type), do: Enum.filter(maps(), &(&1.match_type == match_type))

  @doc """
  Can the server run a team in this map? Instance data with a start position;
  a PvP map also needs the `pvp` block and a start per team (unrated
  battlegrounds only).
  """
  @spec available?(map_info()) :: boolean()
  def available?(%{world_id: world_id} = map) do
    # `"group_finder": false`: the map is entered another way (the SuperMall's city teleporters, and for now
    # the Simulation Entrance of Crimelords of Whitevale in Wilderrun).
    not match?(%{"group_finder" => false}, Instances.for_world(world_id)) and runs?(map)
  end

  @doc "Where a map that the group finder does not open is entered, in words for the player (`\"way_in\"` of its instance data), or nil."
  @spec way_in(map_info()) :: String.t() | nil
  def way_in(%{world_id: world_id}) do
    case Instances.for_world(world_id) do
      %{"group_finder" => false, "way_in" => way_in} -> way_in
      _ -> nil
    end
  end

  @doc "As `available?/1`, also for a map that the server runs and the finder does not open (it has another way in)."
  @spec runs?(map_info()) :: boolean()
  def runs?(%{match_type: mt, world_id: world_id}) do
    instance = Instances.for_world(world_id)

    if Rules.pvp?(mt),
      # A battleground: its instance data has a start for each team and a PvP
      # block the map script reads; rated play, arenas and warplots are not built.
      do: Rules.pvp_built?(mt) and Instances.kind(instance) == :pvp and is_map(instance["pvp"]) and Instances.team_start(instance, 0) != nil,
      else: Instances.start(instance) != nil
  end

  @doc """
  The maps a random queue of `match_type` may pick for a team whose members
  have `levels`: available maps of the type whose game type admits every
  level; veteran types only when the request asked for veteran (QueueFlags
  Veteran), normal ones otherwise. Designed: NexusForever puts every map of
  the type in the pool, which would fail its own level check.
  """
  @spec random_pool(non_neg_integer(), [non_neg_integer()], boolean()) :: [map_info()]
  def random_pool(match_type, levels, veteran?) do
    for m <- maps_for_match_type(match_type),
        available?(m),
        m.veteran? == veteran?,
        Enum.all?(levels, &level_ok?(m, &1)),
        do: m
  end

  @doc "Does the map's game type admit a character of `level`?"
  @spec level_ok?(map_info(), non_neg_integer()) :: boolean()
  def level_ok?(m, level), do: level >= m.min_level and (m.max_level == 0 or level <= m.max_level)

  # PrerequisiteType BaseFaction, comparison Equal (`Spell.Prerequisite`).
  @base_faction 250
  @equal 1

  @doc """
  Is a map with this prerequisite (MatchingGameMap.prerequisiteId) open to a character of `faction`? Two maps ask for a
  side: The Hycrest Insurrection for an Exile (prerequisite 19), Riot in the Void for a Dominion character (18); the
  client's description of the two says the same ("Exile Only", "Dominion Only"). Any other prerequisite is not looked at
  here and lets everybody in.
  """
  @spec side_met?(non_neg_integer(), non_neg_integer()) :: boolean()
  def side_met?(prerequisite_id, faction), do: side_faction(prerequisite_id) in [nil, faction]

  @doc "The side a map with this prerequisite is for, by name; nil when it is for both."
  @spec side(non_neg_integer()) :: String.t() | nil
  def side(prerequisite_id), do: %{166 => "Dominion", 167 => "Exile"}[side_faction(prerequisite_id)]

  @doc """
  The normal map of `match_type` that opens next to all of `members` (`level`, `faction`): of those above the lowest
  level among them, the one with the lowest; nil when there is none.
  """
  @spec next_map(non_neg_integer(), [map()]) :: map_info() | nil
  def next_map(match_type, members) do
    level = members |> Enum.map(& &1.level) |> Enum.min()

    match_type
    |> maps_for_match_type()
    |> Enum.filter(fn m ->
      not m.veteran? and m.min_level > level and available?(m) and Enum.all?(members, &side_met?(m.prerequisite_id, &1.faction))
    end)
    |> Enum.min_by(& &1.min_level, fn -> nil end)
  end

  defp side_faction(prerequisite_id) do
    case Store.get_prerequisite(prerequisite_id) do
      {:ok, %{prerequisiteTypeId0: @base_faction, prerequisiteComparisonId0: @equal, value0: faction}} -> faction
      _ -> nil
    end
  end

  @doc """
  The world difficulty a map runs at: veteran (1) when its game type is a
  veteran or prime type, else normal (0).
  """
  @spec difficulty(map_info()) :: 0 | 1
  def difficulty(m), do: if(m.veteran?, do: 1, else: 0)

  # The match types whose reward the client looks up by the run's difficulty (its mask 0xE106: dungeons 1,
  # adventures 2, expeditions 8 and the scaled prime types 13 to 15); any other type is looked up at 0.
  @reward_by_difficulty [1, 2, 8, 13, 14, 15]

  @doc """
  The random-queue reward row of a match type (MatchingRandomReward), or nil when the client's
  Content Finder shows none (MatchingGame `GetReward`, client 0x14073b390 and 0x1405c2d40): the row of
  exactly this type and difficulty. The adventures' only row is for veteran runs, and those of the
  prime types 10 and 11 are for a difficulty the client never asks them at.
  """
  @spec random_reward(non_neg_integer(), 0 | 1) :: map() | nil
  def random_reward(match_type, difficulty) do
    difficulty = if match_type in @reward_by_difficulty, do: difficulty, else: 0

    Enum.find(
      Store.list(:matching_random_rewards),
      &(&1.matchTypeEnum == match_type and &1.worldDifficultyEnum == difficulty)
    )
  end

  @doc "A display name for a map (the client's text)."
  def name(%{name: name}), do: name

  # -- build ---------------------------------------------------------------------------

  defp build do
    for row <- Store.list(:matching_game_maps),
        {:ok, type} <- [Store.get_matching_game_type(Map.get(row, :matchingGameTypeId, 0))] do
      flags = Map.get(type, :matchingGameTypeEnumFlags, 0)

      %{
        id: row.id,
        game_type_id: type.id,
        world_id: Map.get(row, :worldId, 0),
        name: text(Map.get(row, :localizedTextIdName, 0)) || "Matching map #{row.id}",
        match_type: Map.get(type, :matchTypeEnum, 16),
        team_size: max(Map.get(type, :teamSize, 1), 1),
        min_level: Map.get(type, :minLevel, 0),
        max_level: Map.get(type, :maxLevel, 0),
        type_flags: flags,
        veteran?: Bitwise.band(flags, Rules.flag(:type_veteran)) != 0,
        prerequisite_id: Map.get(row, :prerequisiteId, 0),
        prep_ms: Map.get(type, :preparationTimeMS, 0),
        match_ms: Map.get(type, :matchTimeMS, 0),
        # MatchRules (1 WaveRespawn, 2 DeathmatchPool); WaveRespawn's data0 is the wave interval,
        # DeathmatchPool's data1 the respawns of each team (4, 6 or 10 for the arena sizes 2, 3 and 5)
        # and its data0 (5000) the respawn delay (a guess: the same column as the wave interval).
        rules: Map.get(type, :matchingRulesEnum, 0),
        wave_ms: if(Map.get(type, :matchingRulesEnum, 0) == 1, do: Map.get(type, :matchingRulesData00, 0), else: nil),
        pool: if(Map.get(type, :matchingRulesEnum, 0) == 2, do: Map.get(type, :matchingRulesData01, 0), else: nil),
        respawn_ms: if(Map.get(type, :matchingRulesEnum, 0) == 2, do: Map.get(type, :matchingRulesData00, 0), else: nil)
      }
    end
    |> Enum.sort_by(& &1.id)
  end

  defp text(0), do: nil

  defp text(id) do
    case BezgelorData.get_text(id) do
      {:ok, text} when is_binary(text) -> text
      _ -> nil
    end
  rescue
    _ -> nil
  end
end
