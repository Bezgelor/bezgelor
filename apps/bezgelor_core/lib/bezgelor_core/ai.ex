defmodule BezgelorCore.AI do
  @moduledoc """
  AI state machine for creature behavior.

  ## States

  - `:idle` - Standing at spawn, not in combat
  - `:wandering` - Random wandering within leash radius
  - `:patrol` - Following patrol path (future)
  - `:combat` - Engaged with target
  - `:evade` - Returning to spawn (leashed)
  - `:dead` - Waiting for respawn

  ## Transitions

  - idle -> wandering (random chance each tick)
  - wandering + path_complete -> idle
  - idle/wandering + player_in_range -> combat (if aggressive)
  - combat + target_dead -> idle
  - combat + target_out_of_leash -> evade
  - evade + at_spawn -> idle
  - any + health=0 -> dead
  - dead + respawn_timer -> idle
  """

  @type state :: :idle | :wandering | :patrol | :combat | :evade | :dead

  @type t :: %__MODULE__{
          state: state(),
          target_guid: non_neg_integer() | nil,
          spawn_position: {float(), float(), float()},
          last_attack_time: integer() | nil,
          combat_start_time: integer() | nil,
          threat_table: %{non_neg_integer() => non_neg_integer()},
          combat_participants: MapSet.t(non_neg_integer()),
          # Wandering fields
          wander_enabled: boolean(),
          wander_range: float(),
          wander_speed: float(),
          last_wander_time: integer() | nil,
          wander_cooldown: non_neg_integer(),
          # Movement fields (shared by wander and patrol)
          movement_path: [{float(), float(), float()}],
          movement_start_time: integer() | nil,
          movement_duration: non_neg_integer(),
          # `movement_path` and its length (`with_length/1`)
          movement_length: {[{float(), float(), float()}], float()} | nil,
          # Patrol fields
          patrol_enabled: boolean(),
          patrol_waypoints: [map()],
          patrol_current_index: non_neg_integer(),
          patrol_speed: float(),
          patrol_mode:
            :cyclic
            | :cyclic_reverse
            | :one_shot
            | :one_shot_reverse
            | :back_and_forth
            | :back_and_forth_reverse,
          patrol_direction: :forward | :backward,
          patrol_pause_until: integer() | nil,
          # The waypoints of the leg under way, in order: {index, direction, distance along the path}. The first
          # is the one the leg started from (`stop_patrol_leg/2`).
          patrol_leg: [{non_neg_integer(), :forward | :backward, float()}],
          # Table spline patrol (client-driven SetPositionSpline); see BezgelorCore.Spline
          patrol_spline: BezgelorCore.Spline.t() | nil,
          patrol_spline_elapsed: float(),
          patrol_spline_done: boolean(),
          # fn x, z -> y: the height of the ground a patrol walks on (nil: the legs run between
          # the waypoints' own heights)
          patrol_ground: (float(), float() -> float()) | nil,
          # the floors and stairs of its place, over which the legs run (nil: straight, or on the ground)
          patrol_floors: [BezgelorCore.FloorPlan.floor()] | nil
        }

  defstruct state: :idle,
            target_guid: nil,
            spawn_position: {0.0, 0.0, 0.0},
            last_attack_time: nil,
            combat_start_time: nil,
            threat_table: %{},
            combat_participants: MapSet.new(),
            # Wandering defaults
            wander_enabled: true,
            wander_range: 15.0,
            wander_speed: 2.5,
            last_wander_time: nil,
            wander_cooldown: 3000,
            # Movement (shared)
            movement_path: [],
            movement_start_time: nil,
            movement_duration: 0,
            movement_length: nil,
            # Patrol defaults
            patrol_enabled: false,
            patrol_waypoints: [],
            patrol_current_index: 0,
            patrol_speed: 2.0,
            patrol_mode: :cyclic,
            patrol_always: false,
            patrol_direction: :forward,
            patrol_pause_until: nil,
            patrol_leg: [],
            patrol_spline: nil,
            patrol_spline_elapsed: 0.0,
            patrol_spline_done: false,
            patrol_ground: nil,
            patrol_floors: nil

  @doc """
  Create new AI state for a creature.

  ## Options

  - `:wander_enabled` - Enable random wandering (default: true)
  - `:wander_range` - Maximum wander distance from spawn (default: 10.0)
  - `:wander_speed` - Movement speed while wandering (default: 2.0)
  - `:wander_cooldown` - Minimum ms between wanders (default: 5000)
  - `:patrol_waypoints` - List of waypoint maps with :position and :pause_ms keys
  - `:patrol_speed` - Movement speed while patrolling (default: 2.0)
  - `:patrol_mode` - :cyclic or :back_and_forth (default: :cyclic)
  - `:patrol_spline` - a `BezgelorCore.Spline` the client follows by itself
    (takes precedence over waypoints)
  - `:patrol_spline_elapsed` - where on the spline to start, in ms from its start
  - `:patrol_started_at` - the monotonic time at which it set out along `:patrol_spline`: it is under way from the
    start, whether or not anybody ticks it (default: it sets out on its first tick)
  - `:patrol_ground` - `fn x, z -> y end`, the ground height a waypoint patrol follows: each point of
    a leg takes its height from it (default: legs run between the waypoints' own heights)
  - `:patrol_floors` - a `BezgelorCore.FloorPlan`: a leg between two of its floors goes by the stairs (default: straight)
  """
  @spec new(position :: {float(), float(), float()}, opts :: keyword()) :: t()
  def new(spawn_position, opts \\ []) do
    patrol_waypoints = Keyword.get(opts, :patrol_waypoints, [])
    patrol_spline = Keyword.get(opts, :patrol_spline)
    patrol_enabled = patrol_spline != nil or length(patrol_waypoints) > 1

    %__MODULE__{
      spawn_position: spawn_position,
      # Wandering - disabled if patrol is enabled
      wander_enabled: Keyword.get(opts, :wander_enabled, true) and not patrol_enabled,
      wander_range: Keyword.get(opts, :wander_range, 10.0),
      wander_speed: Keyword.get(opts, :wander_speed, 2.0),
      wander_cooldown: Keyword.get(opts, :wander_cooldown, 5000),
      # Patrol
      patrol_enabled: patrol_enabled,
      patrol_waypoints: patrol_waypoints,
      patrol_speed: Keyword.get(opts, :patrol_speed, 2.0),
      patrol_mode: Keyword.get(opts, :patrol_mode, :cyclic),
      # (one that set out without a tick does so again at its respawn)
      patrol_always: is_integer(Keyword.get(opts, :patrol_started_at)),
      patrol_spline: patrol_spline,
      patrol_spline_elapsed: Keyword.get(opts, :patrol_spline_elapsed, 0.0) / 1,
      patrol_ground: Keyword.get(opts, :patrol_ground),
      patrol_floors: Keyword.get(opts, :patrol_floors)
    }
    |> under_way(Keyword.get(opts, :patrol_started_at))
  end

  @doc "A creature set out along its `:patrol_spline` at `at` (monotonic ms), without a tick; one without a spline, or without a time, stays as it is."
  @spec under_way(t(), integer() | nil) :: t()
  def under_way(%__MODULE__{patrol_spline: %BezgelorCore.Spline{}} = ai, at) when is_integer(at),
    do: %{ai | state: :patrol, movement_start_time: at - trunc(ai.patrol_spline_elapsed)}

  def under_way(%__MODULE__{} = ai, _at), do: ai

  @doc """
  Get current AI state.
  """
  @spec get_state(t()) :: state()
  def get_state(%__MODULE__{state: state}), do: state

  @doc """
  Check if creature is in combat.
  """
  @spec in_combat?(t()) :: boolean()
  def in_combat?(%__MODULE__{state: :combat}), do: true
  def in_combat?(_), do: false

  @doc """
  Check if creature is dead.
  """
  @spec dead?(t()) :: boolean()
  def dead?(%__MODULE__{state: :dead}), do: true
  def dead?(_), do: false

  @doc """
  Check if creature can be targeted.
  """
  @spec targetable?(t()) :: boolean()
  def targetable?(%__MODULE__{state: :dead}), do: false
  def targetable?(_), do: true

  # Threat the unit that starts a fight has at least (an aggro with no blow struck yet).
  @opening_threat 100

  @doc "The threat of a target that did nothing yet but be there (`enter_combat/2`)."
  @spec opening_threat() :: pos_integer()
  def opening_threat, do: @opening_threat

  @doc """
  Enter combat with a target. The target has at least #{@opening_threat} threat;
  threat it already has (the hit that pulled the creature, added just before)
  is kept. Before, the pull's threat was replaced by #{@opening_threat}, so a
  300 damage opener counted as 100.
  """
  @spec enter_combat(t(), non_neg_integer()) :: t()
  def enter_combat(%__MODULE__{state: :dead} = ai, _target_guid), do: ai

  def enter_combat(%__MODULE__{} = ai, target_guid) do
    now = clock()
    ai = pause_spline_patrol(ai, now)

    %{
      ai
      | state: :combat,
        target_guid: target_guid,
        # One already fighting is still in the same fight: a follow-up it has on its way belongs to that.
        combat_start_time: (ai.state == :combat && ai.combat_start_time) || now,
        threat_table:
          Map.update(ai.threat_table, target_guid, @opening_threat, &max(&1, @opening_threat)),
        combat_participants: MapSet.put(ai.combat_participants, target_guid)
    }
  end

  @doc """
  Exit combat, return to idle.
  Clears threat and participants since combat ended without death.
  """
  @spec exit_combat(t()) :: t()
  def exit_combat(%__MODULE__{} = ai) do
    %{
      ai
      | state: :idle,
        target_guid: nil,
        combat_start_time: nil,
        threat_table: %{},
        combat_participants: MapSet.new()
    }
  end

  @doc """
  Start evading (returning to spawn).
  """
  @spec start_evade(t()) :: t()
  def start_evade(%__MODULE__{} = ai) do
    %{ai | state: :evade, target_guid: nil}
  end

  @doc """
  Complete evade, return to idle at spawn.
  Clears threat and participants since combat ended without death.
  """
  @spec complete_evade(t()) :: t()
  def complete_evade(%__MODULE__{} = ai) do
    %{
      ai
      | state: :idle,
        threat_table: %{},
        combat_participants: MapSet.new()
    }
  end

  @doc """
  Set creature as dead.
  Note: combat_participants is preserved for quest credit purposes.
  """
  @spec set_dead(t()) :: t()
  def set_dead(%__MODULE__{} = ai) do
    %{
      ai
      | state: :dead,
        target_guid: nil,
        combat_start_time: nil,
        threat_table: %{}
        # combat_participants preserved intentionally for quest credit
    }
  end

  @doc """
  Respawn creature: it is idle again, or under way at once if it had set out without a tick (`:patrol_started_at`).
  Clears combat participants for fresh combat tracking.
  """
  @spec respawn(t()) :: t()
  def respawn(%__MODULE__{} = ai) do
    %{
      ai
      | state: :idle,
        combat_participants: MapSet.new(),
        # Back at the spawn point: pick the patrol up from there again
        patrol_spline_elapsed:
          if(ai.patrol_spline,
            do: BezgelorCore.Spline.elapsed_nearest(ai.patrol_spline, ai.spawn_position),
            else: 0.0
          ),
        patrol_spline_done: false,
        movement_start_time: nil
    }
    # (`Map.get`: a unit that a running zone made before a hot deploy does not have the field)
    |> under_way(if Map.get(ai, :patrol_always), do: clock())
  end

  @doc """
  Add threat for a target. Also tracks them as a combat participant.
  """
  @spec add_threat(t(), non_neg_integer(), non_neg_integer()) :: t()
  def add_threat(%__MODULE__{} = ai, target_guid, amount) do
    new_threat = Map.get(ai.threat_table, target_guid, 0) + amount

    %{
      ai
      | threat_table: Map.put(ai.threat_table, target_guid, new_threat),
        combat_participants: MapSet.put(ai.combat_participants, target_guid)
    }
  end

  @doc """
  Get all combat participants (entity GUIDs that dealt damage).
  This is preserved even after death for quest credit purposes.
  """
  @spec get_combat_participants(t()) :: [non_neg_integer()]
  def get_combat_participants(%__MODULE__{combat_participants: participants}) do
    MapSet.to_list(participants)
  end

  @doc """
  Get the highest threat target. Of several with the same threat, the one it is fighting (a tank whose
  Intimidate matched the top keeps it), else the lowest guid.
  """
  @spec highest_threat_target(t()) :: non_neg_integer() | nil
  def highest_threat_target(%__MODULE__{threat_table: table}) when map_size(table) == 0, do: nil

  def highest_threat_target(%__MODULE__{threat_table: table, target_guid: current}) do
    table
    |> Enum.max_by(fn {guid, threat} -> {threat, guid == current, -guid} end)
    |> elem(0)
  end

  @doc """
  Remove a target from threat table (e.g., when they die).
  """
  @spec remove_threat_target(t(), non_neg_integer()) :: t()
  def remove_threat_target(%__MODULE__{} = ai, target_guid) do
    new_table = Map.delete(ai.threat_table, target_guid)
    # If current target was removed, switch to highest threat
    new_target =
      if ai.target_guid == target_guid do
        highest_threat_target(%{ai | threat_table: new_table})
      else
        ai.target_guid
      end

    # If no targets left, exit combat
    if map_size(new_table) == 0 do
      exit_combat(ai)
    else
      %{ai | threat_table: new_table, target_guid: new_target}
    end
  end

  @doc """
  Check if creature can attack (attack speed cooldown).
  """
  @spec can_attack?(t(), non_neg_integer()) :: boolean()
  def can_attack?(%__MODULE__{last_attack_time: nil}, _attack_speed), do: true

  def can_attack?(%__MODULE__{last_attack_time: last}, attack_speed) do
    now = clock()
    now - last >= attack_speed
  end

  @doc """
  Record an attack.
  """
  @spec record_attack(t()) :: t()
  def record_attack(%__MODULE__{} = ai) do
    %{ai | last_attack_time: clock()}
  end

  @doc """
  Calculate distance between two positions.
  """
  @spec distance({float(), float(), float()}, {float(), float(), float()}) :: float()
  def distance({x1, y1, z1}, {x2, y2, z2}) do
    dx = x2 - x1
    dy = y2 - y1
    dz = z2 - z1
    :math.sqrt(dx * dx + dy * dy + dz * dz)
  end

  @doc """
  Check if position is within leash range of spawn.
  """
  @spec within_leash?(t(), {float(), float(), float()}, float()) :: boolean()
  def within_leash?(%__MODULE__{spawn_position: spawn}, current_position, leash_range) do
    distance(spawn, current_position) <= leash_range
  end

  @doc """
  Check if a target is within aggro range.
  """
  @spec in_aggro_range?({float(), float(), float()}, {float(), float(), float()}, float()) ::
          boolean()
  def in_aggro_range?(creature_pos, target_pos, aggro_range) do
    distance(creature_pos, target_pos) <= aggro_range
  end

  # Wandering functions

  @doc """
  Check if creature can start wandering.

  Returns true if:
  - Wandering is enabled
  - Creature is idle
  - Cooldown has elapsed since last wander
  """
  @spec can_wander?(t(), integer()) :: boolean()
  def can_wander?(%__MODULE__{wander_enabled: false}, _now), do: false
  def can_wander?(%__MODULE__{state: state}, _now) when state != :idle, do: false
  def can_wander?(%__MODULE__{last_wander_time: nil}, _now), do: true

  def can_wander?(%__MODULE__{last_wander_time: last, wander_cooldown: cooldown}, now) do
    now - last >= cooldown
  end

  @doc """
  Start wandering along a path.

  ## Parameters
    - `ai` - AI state
    - `path` - List of waypoint positions
    - `duration` - Time to complete path in milliseconds
    - `now` - Current timestamp
  """
  @spec start_wander(t(), [{float(), float(), float()}], non_neg_integer(), integer()) :: t()
  def start_wander(%__MODULE__{} = ai, path, duration, now) do
    %{
      ai
      | state: :wandering,
        movement_path: path,
        movement_start_time: now,
        movement_duration: duration,
        last_wander_time: now
    }
    |> with_length()
  end

  # A creature's position is asked for many times on one path (each view, each spell that looks for targets), and a
  # patrol's path can have hundreds of points: its length is added up once, when the creature sets off. It is kept
  # with the path it belongs to, so it never counts for another one. `Map.put`: a creature made before this field
  # existed (code loaded into a running server) has no such key.
  defp with_length(%__MODULE__{movement_path: path} = ai),
    do: Map.put(ai, :movement_length, {path, BezgelorCore.Movement.path_length(path)})

  @doc "`ai` with no path under way: the creature stands where it has got to."
  @spec without_path(t()) :: t()
  def without_path(%__MODULE__{} = ai) do
    %{ai | movement_path: [], movement_start_time: nil, movement_duration: 0}
    |> Map.put(:movement_length, nil)
  end

  @doc """
  Complete wandering, return to idle.
  """
  @spec complete_wander(t()) :: t()
  def complete_wander(%__MODULE__{} = ai) do
    without_path(%{ai | state: :idle})
  end

  @doc """
  Check if wandering movement is complete.
  """
  @spec wander_complete?(t(), integer()) :: boolean()
  def wander_complete?(%__MODULE__{state: :wandering, movement_start_time: start, movement_duration: duration}, now) do
    now - start >= duration
  end

  def wander_complete?(_, _), do: false

  @doc """
  Get current position along movement path based on progress.
  """
  @spec get_movement_position(t(), integer()) :: {float(), float(), float()} | nil
  def get_movement_position(%__MODULE__{movement_path: []}, _now), do: nil
  def get_movement_position(%__MODULE__{movement_path: [single]}, _now), do: single

  def get_movement_position(
        %__MODULE__{movement_path: path, movement_start_time: start, movement_duration: duration} =
          ai,
        now
      ) do
    elapsed = now - start
    progress = min(1.0, elapsed / max(1, duration))

    # Use Movement module for interpolation
    case Map.get(ai, :movement_length) do
      {^path, length} -> BezgelorCore.Movement.interpolate_path(path, progress, length)
      _ -> BezgelorCore.Movement.interpolate_path(path, progress)
    end
  end

  @doc """
  Process AI tick - returns action to take.

  Actions:
  - {:attack, target_guid} - Attack the target
  - {:move_to, position} - Move towards position
  - {:start_wander, ai} - Start wandering (returns updated AI with path)
  - {:wander_complete, ai} - Wandering finished (returns updated AI)
  - {:start_patrol, ai} - Start patrol movement (returns updated AI with path)
  - {:patrol_segment_complete, ai} - Patrol segment done, may pause or continue
  - {:start_spline_patrol, ai, position} - Launch the table spline (client moves the unit)
  - {:spline_patrol_moved, ai, position} - Server-side position along the spline
  - {:spline_patrol_complete, ai, position} - A one-shot spline reached its end
  - :none - No action needed
  """
  @spec tick(t(), map()) ::
          {:attack, non_neg_integer()}
          | {:move_to, {float(), float(), float()}}
          | {:start_wander, t()}
          | {:wander_complete, t()}
          | {:start_patrol, t()}
          | {:patrol_segment_complete, t()}
          | {:start_spline_patrol, t(), {float(), float(), float()}}
          | {:spline_patrol_moved, t(), {float(), float(), float()}}
          | {:spline_patrol_complete, t(), {float(), float(), float()}}
          | :none
  def tick(%__MODULE__{state: :dead}, _context), do: :none

  # Table spline patrol: the client animates the whole spline from one command,
  # so the server only launches it and tracks the position.
  def tick(
        %__MODULE__{state: :idle, patrol_enabled: true, patrol_spline: %BezgelorCore.Spline{}} =
          ai,
        _context
      ) do
    now = clock()

    if ai.patrol_spline_done or (ai.patrol_pause_until != nil and now < ai.patrol_pause_until) do
      :none
    else
      new_ai = %{
        ai
        | state: :patrol,
          patrol_pause_until: nil,
          movement_start_time: now - trunc(ai.patrol_spline_elapsed)
      }

      {:start_spline_patrol, new_ai, spline_position(new_ai, now)}
    end
  end

  def tick(
        %__MODULE__{state: :patrol, patrol_spline: %BezgelorCore.Spline{} = spline} = ai,
        _context
      ) do
    now = clock()
    elapsed = now - ai.movement_start_time
    position = BezgelorCore.Spline.position_at(spline, elapsed)

    if BezgelorCore.Spline.finished?(spline, elapsed) do
      {:spline_patrol_complete,
       %{ai | state: :idle, patrol_spline_done: true, movement_start_time: nil}, position}
    else
      {:spline_patrol_moved, ai, position}
    end
  end

  def tick(%__MODULE__{state: :idle, patrol_enabled: true} = ai, context) do
    # Patrol takes priority over wandering
    now = clock()
    current_position = Map.get(context, :position, ai.spawn_position)
    start_next_patrol_segment(ai, current_position, now)
  end

  def tick(%__MODULE__{state: :idle} = ai, context) do
    now = clock()
    current_position = Map.get(context, :position, ai.spawn_position)

    # Check if creature should start wandering
    if can_wander?(ai, now) and should_wander?(ai, now) do
      # Generate random path
      path =
        BezgelorCore.Movement.random_path(
          current_position,
          ai.spawn_position,
          ai.wander_range
        )

      if length(path) > 1 do
        duration = BezgelorCore.Movement.path_duration(path, ai.wander_speed)
        new_ai = start_wander(ai, path, duration, now)
        {:start_wander, new_ai}
      else
        :none
      end
    else
      :none
    end
  end

  def tick(%__MODULE__{state: :wandering} = ai, _context) do
    now = clock()

    if wander_complete?(ai, now) do
      {:wander_complete, complete_wander(ai)}
    else
      :none
    end
  end

  def tick(%__MODULE__{state: :patrol} = ai, context) do
    now = clock()

    cond do
      # Still paused at waypoint
      ai.patrol_pause_until != nil and now < ai.patrol_pause_until ->
        :none

      # Pause ended, start next segment
      ai.patrol_pause_until != nil ->
        current_position = Map.get(context, :position, ai.spawn_position)
        new_ai = %{ai | patrol_pause_until: nil}
        start_next_patrol_segment(new_ai, current_position, now)

      # Movement complete: arrive, and without a pause carry straight on (no
      # standing until the next tick).
      patrol_segment_complete?(ai, now) ->
        case handle_patrol_waypoint_arrival(ai, now) do
          {:patrol_segment_complete, %{patrol_pause_until: nil} = arrived} ->
            current_position = Map.get(context, :position, ai.spawn_position)

            case start_next_patrol_segment(arrived, current_position, now) do
              :none -> {:patrol_segment_complete, arrived}
              started -> started
            end

          arrived ->
            arrived
        end

      # No active movement and not paused - start next segment
      # This handles the case after patrol_segment_complete when no pause was set
      ai.movement_start_time == nil ->
        current_position = Map.get(context, :position, ai.spawn_position)
        start_next_patrol_segment(ai, current_position, now)

      # Still moving
      true ->
        :none
    end
  end

  def tick(%__MODULE__{state: :evade, spawn_position: spawn}, _context) do
    {:move_to, spawn}
  end

  def tick(%__MODULE__{state: :combat, target_guid: nil}, _context), do: :none

  def tick(%__MODULE__{state: :combat, target_guid: target_guid} = ai, context) do
    attack_speed = Map.get(context, :attack_speed, 2000)

    if can_attack?(ai, attack_speed) do
      {:attack, target_guid}
    else
      :none
    end
  end

  # Random chance to start wandering (50% per tick when cooldown elapsed)
  # Higher chance makes creatures more active for testing
  defp should_wander?(_ai, _now) do
    :rand.uniform() < 0.50
  end

  @doc """
  Stand still for `ms` from `now` where the patrol has got to, then go on from there: along the spline, or to the
  waypoint it was walking to. A longer pause under way is not cut short. A creature that is not on its patrol (in a fight, without one) is left as it is.
  """
  @spec pause_patrol(t(), integer(), non_neg_integer()) :: t()
  def pause_patrol(%__MODULE__{patrol_enabled: true, state: state} = ai, now, ms)
      when state in [:idle, :patrol] do
    until = max(ai.patrol_pause_until || now + ms, now + ms)

    if ai.patrol_spline,
      do: %{pause_spline_patrol(ai, now) | state: :idle, patrol_pause_until: until},
      else: %{stop_patrol_leg(ai, now) | state: :patrol, patrol_pause_until: until}
  end

  def pause_patrol(%__MODULE__{} = ai, _now, _ms), do: ai

  @doc """
  End the patrol leg under way where the creature has got to at `now` (crowd control). A leg runs through every
  waypoint up to the next pause, so the patrol goes back to the last waypoint it has passed: its next leg starts
  from where the creature stands to the waypoint after that one, and none is left out.
  """
  @spec stop_patrol_leg(t(), integer()) :: t()
  def stop_patrol_leg(%__MODULE__{} = ai, now) do
    {index, direction} = last_waypoint_passed(ai, now)

    %{
      without_path(ai)
      | patrol_pause_until: nil,
        patrol_leg: [],
        patrol_current_index: index,
        patrol_direction: direction
    }
  end

  defp last_waypoint_passed(%__MODULE__{patrol_leg: [_ | _] = leg, movement_start_time: start} = ai, now)
       when is_integer(start) do
    progress = min(1.0, max(0, now - start) / max(1, ai.movement_duration))
    travelled = BezgelorCore.Movement.path_length(ai.movement_path) * progress

    # The two sums round differently: hence the tolerance.
    {index, direction, _} = leg |> Enum.take_while(fn {_, _, at} -> at <= travelled + 0.01 end) |> List.last()
    {index, direction}
  end

  defp last_waypoint_passed(ai, _now), do: {ai.patrol_current_index, ai.patrol_direction}

  # Patrol helper functions

  defp patrol_segment_complete?(%__MODULE__{movement_start_time: nil}, _now), do: false

  defp patrol_segment_complete?(
         %__MODULE__{movement_start_time: start, movement_duration: duration},
         now
       ) do
    now - start >= duration
  end

  defp start_next_patrol_segment(%__MODULE__{patrol_waypoints: []} = _ai, _current_pos, _now) do
    # No waypoints, can't patrol
    :none
  end

  defp start_next_patrol_segment(%__MODULE__{} = ai, current_position, now) do
    {next_index, new_direction} = get_next_patrol_state(ai)

    if Enum.at(ai.patrol_waypoints, next_index) do
      # One path through every waypoint up to the next pause (or the end of a
      # one-shot route), so the client walks through them without stopping.
      # One leg per waypoint, each started on a later tick, made patrols stop
      # at every waypoint (2026-10-11 client test).
      run = waypoint_run(ai, next_index, new_direction)
      targets = Enum.map(run, fn {index, _} -> waypoint_position(Enum.at(ai.patrol_waypoints, index)) end)

      start = on_ground(current_position, ai.patrol_ground)

      path =
        targets
        |> Enum.reduce([start], fn target, [last | _] = acc ->
          case patrol_way(ai, last, target) do
            [_ | rest] -> Enum.reverse(rest) ++ acc
            _ -> acc
          end
        end)
        |> Enum.reverse()
        |> Enum.dedup()

      {last_index, direction} = List.last(run)

      if length(path) > 1 do
        duration = BezgelorCore.Movement.path_duration(path, ai.patrol_speed)

        new_ai = %{
          ai
          | state: :patrol,
            movement_path: path,
            movement_start_time: now,
            movement_duration: duration,
            patrol_current_index: last_index,
            patrol_direction: direction,
            patrol_leg: patrol_leg(ai, start, run, targets)
        }

        {:start_patrol, with_length(new_ai)}
      else
        # Already at the waypoint, handle arrival
        handle_patrol_waypoint_arrival(
          %{ai | patrol_current_index: last_index, patrol_direction: direction},
          now
        )
      end
    else
      :none
    end
  end

  # The points from one waypoint to the next: by the stairs between two floors of its `patrol_floors`, else the straight
  # line, on the ground if it follows that. (`Map.get`: a creature from before this code was loaded has no such field.)
  defp patrol_way(ai, from, to) do
    floors = Map.get(ai, :patrol_floors)

    (floors && BezgelorCore.FloorPlan.path(floors, from, to)) ||
      BezgelorCore.Movement.direct_path(from, to, ai.patrol_ground)
  end

  # A patrol that follows the ground starts its leg on it.
  defp on_ground(position, nil), do: position
  defp on_ground({x, _y, z}, ground), do: {x, ground.(x, z), z}

  # The waypoints from `index` onwards, each `{index, direction}`, that a creature
  # walks through without stopping: up to and including the next waypoint with a pause, the
  # end of a one-shot route, or one full lap.
  defp waypoint_run(ai, index, direction) do
    max_run = length(ai.patrol_waypoints)

    Stream.unfold({index, direction, 0}, fn
      nil ->
        nil

      {i, d, n} ->
        waypoint = Enum.at(ai.patrol_waypoints, i)
        {next_i, next_d} = get_next_patrol_state(%{ai | patrol_current_index: i, patrol_direction: d})

        stop? =
          Map.get(waypoint, :pause_ms, 0) > 0 or next_i == i or n + 1 >= max_run

        {{i, d}, if(stop?, do: nil, else: {next_i, next_d, n + 1})}
    end)
    |> Enum.to_list()
  end

  # `run` with how far along the path each waypoint is, after the waypoint the leg starts from.
  defp patrol_leg(ai, start, run, targets) do
    {distances, _} =
      Enum.map_reduce(targets, {start, 0.0}, fn target, {from, travelled} ->
        path = patrol_way(ai, from, target)
        travelled = travelled + BezgelorCore.Movement.path_length(path)
        {travelled, {List.last(path) || target, travelled}}
      end)

    [
      {ai.patrol_current_index, ai.patrol_direction, 0.0}
      | Enum.zip_with(run, distances, fn {index, direction}, distance -> {index, direction, distance} end)
    ]
  end

  defp handle_patrol_waypoint_arrival(%__MODULE__{} = ai, now) do
    current_waypoint = Enum.at(ai.patrol_waypoints, ai.patrol_current_index)
    pause_ms = if current_waypoint, do: Map.get(current_waypoint, :pause_ms, 0), else: 0

    new_ai =
      if pause_ms > 0 do
        # Pause at this waypoint
        %{without_path(ai) | state: :patrol, patrol_pause_until: now + pause_ms}
      else
        # Continue immediately - advance index for next tick
        without_path(ai)
      end

    {:patrol_segment_complete, new_ai}
  end

  # Returns {next_index, new_direction}
  defp get_next_patrol_state(%__MODULE__{
         patrol_waypoints: waypoints,
         patrol_current_index: current,
         patrol_mode: mode,
         patrol_direction: direction
       }) do
    max_index = length(waypoints) - 1

    case {mode, direction} do
      # Cyclic modes - loop forever in one direction
      {:cyclic, :forward} ->
        {rem(current + 1, length(waypoints)), :forward}

      {:cyclic, :backward} ->
        index = if current <= 0, do: max_index, else: current - 1
        {index, :backward}

      {:cyclic_reverse, :forward} ->
        {rem(current + 1, length(waypoints)), :forward}

      {:cyclic_reverse, :backward} ->
        index = if current <= 0, do: max_index, else: current - 1
        {index, :backward}

      # One-shot modes - play through once then stop
      {:one_shot, :forward} when current >= max_index ->
        # Reached end, stay at end (patrol complete)
        {max_index, :forward}

      {:one_shot, :forward} ->
        {current + 1, :forward}

      {:one_shot, :backward} when current <= 0 ->
        # Reached start, stay at start
        {0, :backward}

      {:one_shot, :backward} ->
        {current - 1, :backward}

      {:one_shot_reverse, :forward} when current >= max_index ->
        {max_index, :forward}

      {:one_shot_reverse, :forward} ->
        {current + 1, :forward}

      {:one_shot_reverse, :backward} when current <= 0 ->
        {0, :backward}

      {:one_shot_reverse, :backward} ->
        {current - 1, :backward}

      # Back-and-forth modes - bounce between ends, changing direction
      {:back_and_forth, :forward} when current >= max_index ->
        # At end, reverse direction
        {max(0, current - 1), :backward}

      {:back_and_forth, :forward} ->
        {current + 1, :forward}

      {:back_and_forth, :backward} when current <= 0 ->
        # At start, go forward
        {min(max_index, current + 1), :forward}

      {:back_and_forth, :backward} ->
        {current - 1, :backward}

      {:back_and_forth_reverse, :forward} when current >= max_index ->
        {max(0, current - 1), :backward}

      {:back_and_forth_reverse, :forward} ->
        {current + 1, :forward}

      {:back_and_forth_reverse, :backward} when current <= 0 ->
        {min(max_index, current + 1), :forward}

      {:back_and_forth_reverse, :backward} ->
        {current - 1, :backward}

      # Default fallback - treat as cyclic forward
      _ ->
        {rem(current + 1, length(waypoints)), direction}
    end
  end

  @doc """
  Elapsed milliseconds along the patrol spline, and the client time parameter
  (`SetPositionSpline` position) for it. `nil` unless following a spline.
  """
  @spec spline_progress(t(), integer()) :: {float(), float()} | nil
  def spline_progress(
        %__MODULE__{state: :patrol, patrol_spline: %BezgelorCore.Spline{} = spline} = ai,
        now
      )
      when is_integer(ai.movement_start_time) do
    elapsed = (now - ai.movement_start_time) / 1
    {elapsed, BezgelorCore.Spline.t_at(spline, elapsed)}
  end

  def spline_progress(_ai, _now), do: nil

  @doc "Server-side position along the patrol spline (`nil` unless following one)."
  @spec spline_position(t(), integer()) :: {float(), float(), float()} | nil
  def spline_position(%__MODULE__{patrol_spline: spline} = ai, now) do
    case spline_progress(ai, now) do
      {elapsed, _t} -> BezgelorCore.Spline.position_at(spline, elapsed)
      nil -> nil
    end
  end

  @doc """
  Where a moving creature is now: along its patrol spline, or along the path of
  the wander or patrol leg in progress (the client animates the whole leg from
  one command). `nil` when it isn't moving.
  """
  @spec current_position(t(), integer()) :: {float(), float(), float()} | nil
  def current_position(%__MODULE__{} = ai, now) do
    case spline_position(ai, now) do
      nil ->
        if ai.state in [:wandering, :patrol] and is_integer(ai.movement_start_time) and
             ai.movement_path != [],
           do: get_movement_position(ai, now)

      position ->
        position
    end
  end

  # Remember how far along the spline the creature got so it resumes there.
  defp pause_spline_patrol(%__MODULE__{} = ai, now) do
    case spline_progress(ai, now) do
      {elapsed, _t} -> %{ai | patrol_spline_elapsed: elapsed, movement_start_time: nil}
      nil -> ai
    end
  end

  defp waypoint_position(%{position: [x, y, z]}), do: {x, y, z}
  defp waypoint_position(%{position: {_, _, _} = pos}), do: pos
  defp waypoint_position(_), do: {0.0, 0.0, 0.0}

  @doc """
  Check if creature is currently patrolling.
  """
  @spec patrolling?(t()) :: boolean()
  def patrolling?(%__MODULE__{state: :patrol}), do: true
  def patrolling?(_), do: false

  @doc """
  Resume patrol after combat/evade ends.
  """
  @spec resume_patrol(t()) :: t()
  def resume_patrol(%__MODULE__{patrol_enabled: true} = ai) do
    %{ai | state: :idle, patrol_pause_until: nil}
  end

  def resume_patrol(%__MODULE__{} = ai), do: %{ai | state: :idle}

  # The clock the AI reads: the monotonic millisecond, or the one a test seam put in the process
  # (`:ai_clock`, set by `Zone.Creatures.tick/4` with `seed: true`, so the equality test can tick two ways on one clock).
  defp clock, do: Process.get(:ai_clock) || System.monotonic_time(:millisecond)
end
