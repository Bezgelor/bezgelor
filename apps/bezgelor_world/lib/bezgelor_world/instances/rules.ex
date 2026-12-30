defmodule BezgelorWorld.Instances.Rules do
  @moduledoc """
  Instanced maps' rules (F4), pure: which worlds are instanced and what kind
  they are, group size, lockout periods and reset times, the settings the
  client is sent (ServerInstanceSettings, ServerShowInstanceGameModeDialog),
  level checks, and the timers.

  Sources, in order: the instance data (`BezgelorData.Instances`, labelled
  research), the client's World table (`type`, prime level columns,
  InstancePortal level ranges), NexusForever (`MapFactory` kinds, the unload
  timer, the instance creation limit), and designed values
  (docs/design/designed-values.md, "Instanced maps (F4)").
  """

  import Bitwise, only: [|||: 2]

  alias BezgelorData.{Instances, Store}

  @type kind ::
          :open
          | :expedition
          | :adventure
          | :dungeon
          | :raid
          | :micro
          | :pvp
          | :residence
          | :community
          | :warplot
          | :tutorial

  # World.tbl `type` -> kind. NexusForever MapFactory makes MiniDungeon (1),
  # Adventure (6) and Dungeon (11) content instances, Pvp (3) PvP instances and
  # Residence (5) / Community (2) residence instances. The client's World table
  # also has 9 (the raids: Genetic Archives, Datascape, Red Moon Terror, ...),
  # 10 (quest micro-instances: "...MicroInstance") and 7/8 (warplots), which NF
  # leaves as plain maps; here they are instanced too.
  @world_types %{
    1 => :expedition,
    2 => :community,
    3 => :pvp,
    5 => :residence,
    6 => :adventure,
    7 => :warplot,
    8 => :warplot,
    9 => :raid,
    10 => :micro,
    11 => :dungeon
  }

  # Prerequisite.tbl: type 1 is the character's level, comparison 4 is >=.
  @level_prerequisite 1
  @at_least 4

  # Designed group sizes when the instance data has none (docs/design/designed-values.md).
  @max_players %{
    expedition: 5,
    adventure: 5,
    dungeon: 5,
    micro: 5,
    raid: 20,
    pvp: 40,
    warplot: 40,
    residence: 50,
    community: 50,
    tutorial: 1
  }

  # WorldDifficulty (GroupLib.Difficulty): Normal 0, Veteran 1; Count (2) as
  # ExistingDifficulty means "no existing instance".
  @normal 0
  @veteran 1
  @no_existing 2

  # ServerInstanceSettings flags (client handler 0x3b67e0): WorldForcesLevelScaling.
  @forces_level_scaling 0x01

  # ServerShowInstanceGameModeDialog: Difficulty is a bitmask (the client's Lua
  # table builder: bDifficultyNormal = & 1, bDifficultyVeteran = & 2);
  # Parameters: Scaling 0x001, HasPrimeLevels 0x200.
  @mask_normal 1
  @mask_veteran 2
  @param_scaling 0x001
  @param_has_prime 0x200

  # GameFormula 1123 dataint0: the pending-removal countdown (ms), the client's
  # own countdown too (GameLib.GetPendingRemovalWarningRemaining).
  @pending_removal_formula 1123
  @pending_removal_default_ms 30_000

  @doc "The world's kind (`:open` for the open world)."
  @spec kind(non_neg_integer() | nil) :: kind()
  def kind(nil), do: :open

  def kind(world_id) do
    case Instances.kind(Instances.for_world(world_id)) do
      kind when kind in [:dungeon, :adventure, :expedition, :raid, :micro, :tutorial, :pvp] -> kind
      _ -> world_type_kind(world_id)
    end
  end

  defp world_type_kind(world_id) do
    case Store.get_world(world_id) do
      {:ok, %{type: type}} -> Map.get(@world_types, type, :open)
      _ -> :open
    end
  rescue
    _ -> :open
  end

  @doc """
  Is `world_id` a tutorial (the New Player Experience, the arkships): one
  instance per player whatever their group, made again at login when the
  player's has gone (docs/research/2026-10-11-npe.md).
  """
  @spec tutorial?(non_neg_integer() | nil) :: boolean()
  def tutorial?(world_id), do: kind(world_id) == :tutorial

  @doc """
  Is `world_id` entered alone, whatever the player's group: a tutorial, or an instance of one
  player at most (`max_players/1` 1: the arkships, the Wurm Tunnels, "Entering a Wurm Tunnel will
  now take players to a solo instance", patch notes 2014-07-31).
  """
  @spec solo?(non_neg_integer() | nil) :: boolean()
  def solo?(world_id), do: instanced?(world_id) and (tutorial?(world_id) or max_players(world_id) == 1)

  @doc "Is `world_id` an instanced world (one zone instance per group or player)?"
  @spec instanced?(non_neg_integer() | nil) :: boolean()
  def instanced?(world_id), do: kind(world_id) != :open

  @doc """
  May a player walk out of an instance of `world_id` on their own (`/c leave`, and `/c stuck` at
  the instance's start)? Every instanced kind but the battlegrounds and warplots (a match has its
  own way out) and the tutorials (the way out is the end of the tutorial). Designed
  (docs/design/designed-values.md, "Player commands").
  """
  @spec leavable?(non_neg_integer() | nil) :: boolean()
  def leavable?(world_id), do: kind(world_id) not in [:open, :pvp, :warplot, :tutorial]

  @doc "Maximum players in one instance of `world_id`."
  @spec max_players(non_neg_integer()) :: pos_integer()
  def max_players(world_id) do
    Instances.max_players(Instances.for_world(world_id)) || Map.get(@max_players, kind(world_id), 5)
  end

  @doc """
  The lockout period of `world_id`: the instance data's, else weekly for raids
  and none otherwise.
  """
  @spec lockout_period(non_neg_integer()) :: :none | :daily | :weekly
  def lockout_period(world_id) do
    case Instances.for_world(world_id) do
      nil -> if kind(world_id) == :raid, do: :weekly, else: :none
      instance -> Instances.lockout_period(instance)
    end
  end

  @doc """
  When a lockout made at `now` expires: the next daily or weekly reset
  (`config :bezgelor_world, :instance_reset, weekday: 3, hour: 10`, UTC:
  Wednesday 10:00 UTC, the raid reset "Wednesday 2am PST" of the research).
  nil for no lockout.
  """
  @spec reset_at(:none | :daily | :weekly, DateTime.t()) :: DateTime.t() | nil
  def reset_at(:none, _now), do: nil

  def reset_at(period, now) do
    config = Application.get_env(:bezgelor_world, :instance_reset, [])
    hour = Keyword.get(config, :hour, 10)
    weekday = Keyword.get(config, :weekday, 3)
    today = %{DateTime.truncate(now, :second) | hour: hour, minute: 0, second: 0}

    next_daily = if DateTime.compare(today, now) == :gt, do: today, else: DateTime.add(today, 86_400)

    case period do
      :daily ->
        next_daily

      :weekly ->
        days = Integer.mod(weekday - Date.day_of_week(next_daily), 7)
        DateTime.add(next_daily, days * 86_400)
    end
  end

  @doc "Days (float) from `now` until `expires_at` (ServerRaidInfoResponse DaysUntilExpire)."
  @spec days_until(DateTime.t(), DateTime.t()) :: float()
  def days_until(expires_at, now), do: max(DateTime.diff(expires_at, now), 0) / 86_400

  @doc "The world's prime level cap (World.primeLevelMax; 0 without prime levels)."
  @spec max_prime_level(non_neg_integer()) :: non_neg_integer()
  def max_prime_level(world_id) do
    case Store.get_world(world_id) do
      {:ok, world} -> Map.get(world, :primeLevelMax) || 0
      _ -> 0
    end
  rescue
    _ -> 0
  end

  @doc """
  ServerInstanceSettings' fields for an instance: difficulty, prime level and
  WorldForcesLevelScaling when the instance scales players (veteran, or a
  rallied normal run). The open world: zeros.
  """
  @spec settings(map() | nil) :: %{difficulty: 0..1, prime_level: non_neg_integer(), flags: non_neg_integer()}
  def settings(nil), do: %{difficulty: @normal, prime_level: 0, flags: 0}

  def settings(instance) do
    difficulty = Map.get(instance, :difficulty, @normal)
    scales? = difficulty == @veteran or Map.get(instance, :rally, false)

    %{
      difficulty: difficulty,
      prime_level: Map.get(instance, :prime_level, 0),
      flags: if(scales?, do: @forces_level_scaling, else: 0)
    }
  end

  @doc """
  ServerShowInstanceGameModeDialog's fields for a portal into `world_id`:
  `existing` is the instance the player's group (or the player) already has
  there (`%{difficulty, prime_level, rally}`), or nil.
  """
  @spec game_mode_dialog(non_neg_integer(), non_neg_integer(), map() | nil, non_neg_integer()) :: map()
  def game_mode_dialog(portal_unit_id, world_id, existing, scaling_level) do
    raid? = kind(world_id) == :raid
    max_prime = max_prime_level(world_id)

    %{
      instance_portal_unit_id: portal_unit_id,
      # Raids are veteran only (the client disables Normal when IsRaid is set).
      difficulty: if(raid?, do: @mask_veteran, else: @mask_normal ||| @mask_veteran),
      parameters: @param_scaling ||| if(max_prime > 0, do: @param_has_prime, else: 0),
      existing_difficulty: if(existing, do: existing.difficulty, else: @no_existing),
      max_prime_level_world: max_prime,
      # Prime level unlocks aren't tracked yet: the whole range is open.
      max_prime_level_group: max_prime,
      scaling_level: scaling_level,
      existing_scaling: (existing && Map.get(existing, :rally, false)) || false,
      existing_prime_level: (existing && Map.get(existing, :prime_level, 0)) || 0,
      is_raid: raid?,
      prime_allowed: max_prime > 0
    }
  end

  @doc """
  The level range of InstancePortal `portal_id` (`{min, max}`, 0 = none), or nil.
  """
  @spec portal_levels(non_neg_integer() | nil) :: {non_neg_integer(), non_neg_integer()} | nil
  def portal_levels(nil), do: nil

  def portal_levels(portal_id) do
    case Store.get_instance_portal(portal_id) do
      {:ok, row} -> {row.minLevel || 0, row.maxLevel || 0}
      _ -> nil
    end
  rescue
    _ -> nil
  end

  @doc """
  The level range of an entrance: its InstancePortal's (`portal_levels/1`), with the lower minimum
  its unit (Creature2 `creature_id`) names. The unit's `prerequisiteIdAnimState` is the condition the
  client lights the entrance by; "Level >= n" there (PrerequisiteType 1, comparison 4) is below the
  portal's minimum on the Transport to the Positron (32244: 25, portal 24: 26), the Steady Traveler
  (10 and 12), the Gauntlet (39 and 40) and Space Madness (29 and 30), and the quest that sends the
  player there is offered from the unit's level. "Level >= 1" is no minimum. nil: no portal row.
  """
  @spec entrance_levels(non_neg_integer() | nil, non_neg_integer()) ::
          {non_neg_integer(), non_neg_integer()} | nil
  def entrance_levels(portal_id, creature_id) do
    case {portal_levels(portal_id), unit_level(creature_id)} do
      {{min, max}, level} when is_integer(level) and level > 1 and level < min -> {level, max}
      {levels, _level} -> levels
    end
  end

  @doc """
  The level range of a travel portal (a housing Biome plug's): its entrance's (`entrance_levels/2`), or, for a
  unit without a portal row (the Everstar Grove Portal 56515), from the level its unit is lit at. nil: neither.
  """
  @spec travel_levels(non_neg_integer() | nil, non_neg_integer()) ::
          {non_neg_integer(), non_neg_integer()} | nil
  def travel_levels(portal_id, creature_id) do
    with nil <- entrance_levels(portal_id, creature_id),
         level when is_integer(level) <- unit_level(creature_id),
         do: {level, 0}
  end

  # The level of a unit's "Level >= n" condition, or nil.
  defp unit_level(creature_id) do
    with {:ok, %{prerequisiteIdAnimState: id}} when is_integer(id) and id > 0 <-
           Store.get_creature_full(creature_id),
         {:ok, row} <- Store.get_prerequisite(id) do
      Enum.find_value(0..2, fn i ->
        if Map.get(row, :"prerequisiteTypeId#{i}") == @level_prerequisite and
             Map.get(row, :"prerequisiteComparisonId#{i}") == @at_least,
           do: Map.get(row, :"value#{i}")
      end)
    else
      _ -> nil
    end
  end

  @doc """
  May a character of `level` use a portal with level range `range`? Below the
  minimum is refused (InstanceWrongLevel); above the maximum is allowed (the
  rally option scales the player down).
  """
  @spec level_ok?({non_neg_integer(), non_neg_integer()} | nil, non_neg_integer()) :: boolean()
  def level_ok?(nil, _level), do: true
  def level_ok?({min, _max}, level), do: min == 0 or level >= min

  @doc "The level a rallied normal run scales players to (the instance's level)."
  @spec scaling_level(non_neg_integer()) :: non_neg_integer()
  def scaling_level(world_id) do
    case Instances.for_world(world_id) do
      %{"level" => %{"normal_creature_level" => level}} when is_integer(level) -> level
      _ -> 0
    end
  end

  @doc """
  The levels a run of `world_id` can have when it is made at its players' level: `{min, max}` of the instance
  document's `level.party`, or nil for a world with a level of its own.
  """
  @spec party_levels(non_neg_integer()) :: {pos_integer(), pos_integer()} | nil
  def party_levels(world_id) do
    case Instances.for_world(world_id) do
      %{"level" => %{"party" => %{"min" => min, "max" => max}}} when is_integer(min) and is_integer(max) -> {min, max}
      _ -> nil
    end
  end

  @doc "The difficulty a client value names (0 normal, 1 veteran)."
  @spec difficulty(non_neg_integer()) :: 0 | 1
  def difficulty(@veteran), do: @veteran
  def difficulty(_), do: @normal

  @doc "`:normal` or `:veteran` for the spawn data."
  @spec difficulty_name(0 | 1) :: :normal | :veteran
  def difficulty_name(@veteran), do: :veteran
  def difficulty_name(_), do: :normal

  @doc "GameFormula 1123: the pending-removal countdown in ms (30 s)."
  @spec pending_removal_ms() :: pos_integer()
  def pending_removal_ms do
    case Store.get_game_formula(@pending_removal_formula) do
      {:ok, %{dataint0: ms}} when is_integer(ms) and ms > 0 -> ms
      _ -> @pending_removal_default_ms
    end
  rescue
    _ -> @pending_removal_default_ms
  end

  @doc """
  How long an empty instance stays before it unloads (NexusForever
  MapConfig.GridUnloadTimer, 600 s; `config :bezgelor_world, :instance_empty_unload_ms`).
  """
  @spec empty_unload_ms() :: pos_integer()
  def empty_unload_ms, do: Application.get_env(:bezgelor_world, :instance_empty_unload_ms, 600_000)

  @doc """
  Instances a character may create per hour (NexusForever MapConfig.MaxInstances,
  10, counted per 60 minutes; `config :bezgelor_world, :instance_creation_limit`).
  """
  @spec creation_limit() :: {pos_integer(), pos_integer()}
  def creation_limit,
    do: Application.get_env(:bezgelor_world, :instance_creation_limit, {10, 3_600_000})

  @doc """
  How long after logging out inside an instance a relog still puts the player
  back in it (designed: 30 min; `config :bezgelor_world, :instance_relog_grace_ms`).
  Later, or when the instance is gone, the player logs in at its return location.
  """
  @spec relog_grace_ms() :: pos_integer()
  def relog_grace_ms, do: Application.get_env(:bezgelor_world, :instance_relog_grace_ms, 1_800_000)

  @doc "How long an entry reservation (a player loading into an instance) holds (designed: 120 s)."
  @spec reservation_ms() :: pos_integer()
  def reservation_ms, do: Application.get_env(:bezgelor_world, :instance_reservation_ms, 120_000)
end
