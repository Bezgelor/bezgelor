defmodule BezgelorWorld.Zone.FallDamage do
  @moduledoc """
  Fall damage in a zone instance (`BezgelorCore.Fall`).

  `config :bezgelor_world, :fall_damage` is `:off`, `:log` (each fall is logged
  with what it would cost, and nothing is taken) or `:on` (the default).

  The damage is scaled by the player's FallingDamageMultiplier auras, as the
  client data has it: the Explorer's Safe Fall (x0.7, x0.55, x0.4) and the crafted
  boots' Featherfall reduce a fall. An aura on it with no value (Safefall, the
  PvP and quest immunities) exempts.

  Exempt, for the fall under way and `@grace_ms` after: a taxi or vehicle;
  a platform (lifts; a platform whose spawn names `fall_grace_ms` forgives a fall for
  that long after a player steps off it, and one naming `leave_spell` gives that spell
  (`leave_spell/3`): the Hycrest Insurrection's drop ship, which the group jumps out of,
  100 m above the barn, with a rocket pack); a ghost; an immunity as above; any aura on JumpHeight,
  or SlowFallMultiplier, whatever its value (slow falls, jump boosts, speed pads and bounces),
  or gravity below normal after combining all GravityMultiplier auras (`light?/1`); a cast of the player's own (leaps and dashes
  move the player); a move of the server's (Gate, knockbacks). A player whom a spell's
  move throws (a vent, a trampoline, a jet boost: `thrown/5`) lands free once. Only a landing on
  terrain counts, so a world without terrain files, a building's floor, a bridge
  or water takes nothing. A fall that takes all the health kills, through the
  zone's damage pipeline (`landed/5`), with the cause `:falling`.

  A mount does not exempt: retail's riders took falls. The client data gives them
  immunities of their own, which an exempt rider would not need: the hoverboard
  zTrack's launches (Spell4 82933, 82934) and 88-Proof Boardwax (82341) carry a
  FallingDamageMultiplier with no value, and the mount summon, Riding License and
  Mount Sprint carry none (#1835).
  """

  require Logger

  alias BezgelorCore.{Entity, Fall}
  alias BezgelorData.Terrain
  alias BezgelorWorld.Spell.PropertyModifiers

  alias BezgelorProtocol.Packets.World.{
    ServerCombatLog,
    ServerEntityHealthUpdate,
    ServerPlayerHealthUpdate
  }

  # UnitProperty2: JumpHeight, SlowFallMultiplier (any aura on them exempts), GravityMultiplier
  # (exempts while it is below normal) and FallingDamageMultiplier (scales the damage; with no
  # value, exempts).
  @exempt_properties [129, 180]
  @gravity_multiplier 130
  @falling_damage_multiplier 134
  # UpdateHealthMask FallDamage.
  @mask 0x40
  @grace_ms 5_000

  @doc "The configured mode."
  @spec mode() :: :off | :log | :on
  def mode, do: Application.get_env(:bezgelor_world, :fall_damage, :on)

  @doc "No fall costs player `guid` anything for a while from `now`."
  @spec exempt(map(), non_neg_integer(), integer()) :: map()
  def exempt(state, guid, now \\ System.monotonic_time(:millisecond)),
    do: exempt_for(state, guid, @grace_ms, now)

  @doc "No fall costs player `guid` anything for `ms` from `now`."
  @spec exempt_for(map(), non_neg_integer(), non_neg_integer(), integer()) :: map()
  def exempt_for(state, guid, ms, now) do
    case state.player_info do
      %{^guid => info} ->
        info = info |> Map.put(:fall_exempt_until, now + ms) |> Map.delete(:fall)
        put_in(state.player_info[guid], info)

      _ ->
        state
    end
  end

  # A vertical move of more than this between two steps is mid-air (a drop, a jump's rise); a
  # walk up or down a slope or stairs is less, per step (BezgelorWorld.Zone.FallDamage.note_step/3).
  @air_step_m 1.0

  @doc """
  Remember the height of the player's step and whether the step moved it vertically by more than
  `#{@air_step_m}` m (the last step's height is kept in the player's info). Called for every step,
  whatever the fall mode, so `airborne?/2` is right on a server with falls off too.
  """
  @spec note_step(map(), non_neg_integer(), tuple()) :: map()
  def note_step(state, guid, {_x, y, _z}) do
    case state.player_info do
      %{^guid => info} ->
        vertical = is_number(info[:last_y]) and abs(y - info[:last_y]) > @air_step_m
        info = info |> Map.put(:last_y, y) |> Map.put(:vertical, vertical)
        put_in(state.player_info[guid], info)

      _ ->
        state
    end
  end

  # A thrown player has left the place it was thrown from this far above or below it.
  @left_m 2.0
  # A throw's flight as the server sees it ends this long after its arc: the client starts it when the cast's answer
  # reaches it, and its steps come back as late.
  @flight_lag_ms 1_000

  @doc """
  Is player `guid` in mid-air: a fall under way (a fast descent of `Fall.min_steps/0` or more
  steps, not yet landed), a vertical move of more than `#{@air_step_m}` m in its last step, or the flight of a spell's
  throw (`thrown/5`), whose steps are small at the top of its arc. A
  player the zone does not know is taken as airborne, so no place is stored for it.
  """
  @spec airborne?(map(), non_neg_integer()) :: boolean()
  def airborne?(state, guid) do
    case state.player_info do
      %{^guid => info} ->
        info[:vertical] == true or info[:in_flight] == true or
          match?(%{steps: s} when s > 0, info[:fall])

      _ ->
        true
    end
  end

  @doc """
  What the zone knows of player `guid`'s feet: `:carried` by a lift, a taxi or a vehicle, `:swimming`
  (`Zone.Breath.mode/4`), in the `:air` (`airborne?/2`), else `:ground`. The small steps at the top of a jump read as
  `:ground`.
  """
  @spec footing(map(), non_neg_integer()) :: :ground | :air | :carried | :swimming
  def footing(state, guid) do
    info = state.player_info[guid] || %{}

    cond do
      carried?(info) -> :carried
      Map.has_key?(info, :swim) -> :swimming
      airborne?(state, guid) -> :air
      true -> :ground
    end
  end

  # A place this much above the terrain or less is on the ground, however its step looked: a steep slope, at a mount's
  # speed above all.
  @ground_m 2.0
  # A place under the terrain is a cave's or a cellar's, not the terrain's: only this much under it is still on it (the
  # heights are stored in steps of 1/8 m, 2 m apart, and are straight between).
  @under_ground_m 0.5

  @typedoc "A place a player stood at `at` ms; `world_zone_id` nil: the zone does not know the WorldZone."
  @type place :: %{
          position: tuple(),
          rotation: tuple() | nil,
          world_zone_id: non_neg_integer() | nil,
          at: integer()
        }

  @doc """
  After each step of a player, from `from` (after `note_step/3` and `moved/6`): is it in the flight of a throw, and if
  not in mid-air, does it stand here for certain (`place/3`)? It does after a step along a floor at the very same height,
  which neither a slope's nor a fall's keeps. A place on a lift, in a taxi or a vehicle, or a ghost's, is not the
  player's own.
  """
  @spec note_ground(map(), non_neg_integer(), tuple(), integer()) :: map()
  def note_ground(state, guid, from, now \\ System.monotonic_time(:millisecond)) do
    with %{^guid => info} <- state.player_info,
         %{position: {_, y, _}} = entity <- state.entities[guid] do
      state = put_in(state.player_info[guid], Map.put(info, :in_flight, in_flight?(info, y, now)))

      if level?(from, entity.position) and not airborne?(state, guid) and not carried?(info) do
        stood = %{
          position: entity.position,
          rotation: Map.get(entity, :rotation),
          world_zone_id: known_zone(info[:world_zone_id]),
          at: now
        }

        put_in(state.player_info[guid][:stood], stood)
      else
        state
      end
    else
      _ -> state
    end
  end

  # (Before a delayed throw starts, one already under way counts.)
  defp in_flight?(%{fall_thrown: %{starts: starts, before: before}}, y, now) when now < starts,
    do: in_flight?(%{fall_thrown: before}, y, now)

  defp in_flight?(%{fall_thrown: %{} = throw}, y, now),
    do: abs(y - throw.from) > @left_m and now < throw.until - @grace_ms + @flight_lag_ms

  defp in_flight?(_info, _y, _now), do: false

  @doc """
  Where to store player `guid` when it leaves: `:here`, its own place, unless its last steps show it in mid-air
  (`airborne?/2`) and it is not on the terrain, or the zone has it on a moving platform of `Zone.Platforms` (which is elsewhere when it comes
  back). Then it is the last place it stood for certain (`note_ground/4`), or nil
  when the zone knows of none: what is stored already stays. The pilot of a remote-controlled probe
  (`BezgelorWorld.Quest.RemoteProbes`) is stored where they took it over.
  """
  @spec place(map(), non_neg_integer(), (number(), number() -> number() | nil) | nil) ::
          :here | place() | nil
  def place(state, guid, ground \\ nil) do
    case {state.player_info[guid], state.entities[guid]} do
      {%{mount: %{return_to: {position, rotation}}}, %{}} ->
        %{position: position, rotation: rotation, world_zone_id: nil, at: System.monotonic_time(:millisecond)}

      {%{} = info, %{position: position}} ->
        cond do
          BezgelorWorld.Zone.Platforms.moving?(state, info[:platform_unit]) -> info[:stood]
          not airborne?(state, guid) or on_ground?(state, position, ground) -> :here
          true -> info[:stood]
        end

      _ ->
        nil
    end
  end

  @doc "The server moved player `guid` elsewhere (a teleport): the last place it stood is not where it is now."
  @spec forget_ground(map(), non_neg_integer()) :: map()
  def forget_ground(state, guid) do
    case state.player_info do
      %{^guid => info} -> put_in(state.player_info[guid], Map.delete(info, :stood))
      _ -> state
    end
  end

  @doc """
  The player's WorldZone is `world_zone_id` from its last step on. The step comes first (the connection sends it before
  the zone it led to), so a place kept from that step has the zone the player came from until now.
  """
  @spec zone_entered(map(), non_neg_integer(), non_neg_integer()) :: map()
  def zone_entered(state, guid, world_zone_id) do
    case {state.player_info[guid], state.entities[guid]} do
      {%{stood: %{position: position}}, %{position: position}} ->
        put_in(state.player_info[guid][:stood][:world_zone_id], known_zone(world_zone_id))

      _ ->
        state
    end
  end

  # (0: the client had no zone to report)
  defp known_zone(world_zone_id), do: if(world_zone_id != 0, do: world_zone_id)

  defp on_ground?(state, {x, y, z}, ground) do
    height = (ground || fn x, z -> Terrain.height_at(state.zone_id, x, z) end).(x, z)
    is_number(height) and y - height <= @ground_m and height - y <= @under_ground_m
  end

  # Moved by something that is not its feet or its mount. (A rider's client names its own mount as its platform.)
  defp carried?(info) do
    mount = Map.get(info[:mount] || %{}, :guid)

    Enum.any?([:taxi, :vehicle, :ghost], &(Map.get(info, &1) != nil)) or
      Map.get(info, :platform_unit, 0) not in [0, mount]
  end

  @doc """
  Player `guid` was set down on the ground by the server (a taxi's landing): the move that put
  it there is not a step in the air, no fall or flight is under way, it is on no platform, and the place it stood before
  is not where it is now. The next step the client sends is judged as usual.
  """
  @spec grounded(map(), non_neg_integer()) :: map()
  def grounded(state, guid) do
    case state.player_info do
      %{^guid => info} ->
        info =
          info
          |> Map.put(:vertical, false)
          |> Map.replace(:platform_unit, 0)
          |> Map.drop([:fall, :fall_thrown, :in_flight, :stood])

        put_in(state.player_info[guid], info)

      _ ->
        state
    end
  end

  @doc """
  Player `guid` is thrown by a move its own client flies for `flight_ms`, `delay_ms` from now
  (`Spell.SupportEffects.thrown/2`). Until the delay is over the player still walks or falls as anybody does: the place
  it is thrown from is where it then is, and an earlier throw goes on until then. The first landing costs nothing,
  wherever it is; it ends the protection, and so does the time: the flight and `@grace_ms` more. A second throw in the
  air starts anew. The landing is the first the steps show once the player has left the place it was thrown from: along
  a floor at one height, or two steps in a row on the terrain.
  """
  @spec thrown(map(), non_neg_integer(), non_neg_integer(), non_neg_integer(), integer()) :: map()
  def thrown(state, guid, delay_ms, flight_ms, now \\ System.monotonic_time(:millisecond)) do
    case state do
      %{player_info: %{^guid => info}, entities: %{^guid => %{position: {_x, y, _z} = position}}} ->
        throw = %{
          starts: now + delay_ms,
          until: now + delay_ms + flight_ms + @grace_ms,
          from: y,
          at: position,
          left?: false,
          near?: false,
          before: if(delay_ms > 0, do: info[:fall_thrown])
        }

        info = Map.put(info, :fall_thrown, throw)
        info = if delay_ms > 0, do: info, else: Map.delete(info, :fall)
        put_in(state.player_info[guid], info)

      _ ->
        state
    end
  end

  # A step of a thrown player: its info, and whether the step still belongs to the throw (the landing does). Before the
  # throw starts, a step only moves the place it starts from, and belongs to the throw before it, if there is one.
  defp throw_step(
         %{fall_thrown: %{starts: starts} = throw} = info,
         {_, y, _} = position,
         now,
         ground
       )
       when now < starts do
    {info, thrown?} = throw_step(Map.put(info, :fall_thrown, throw.before), position, now, ground)
    throw = %{throw | from: y, at: position, before: info[:fall_thrown]}
    {Map.put(info, :fall_thrown, throw), thrown?}
  end

  # The first step of a delayed throw: a fall begun on the way there is over, and so is the throw before it.
  defp throw_step(%{fall_thrown: %{before: before} = throw} = info, position, now, ground)
       when before != nil or is_map_key(info, :fall),
       do:
         info
         |> Map.delete(:fall)
         |> Map.put(:fall_thrown, %{throw | before: nil})
         |> throw_step(position, now, ground)

  defp throw_step(%{fall_thrown: %{} = throw} = info, {_x, y, _z} = position, now, ground) do
    left? = throw.left? or abs(y - throw.from) > @left_m
    near? = left? and near_ground?(throw.at, position, ground)

    cond do
      now >= throw.until ->
        {Map.delete(info, :fall_thrown), false}

      left? and (level?(throw.at, position) or (near? and throw.near?)) ->
        {Map.delete(info, :fall_thrown), true}

      true ->
        {%{info | fall_thrown: %{throw | at: position, left?: left?, near?: near?}}, true}
    end
  end

  defp throw_step(info, _position, _now, _ground), do: {info, false}

  # Landed on a floor: a step along it at the very same height, which no arc has.
  defp level?({x, y, z}, {to_x, to_y, to_z}), do: y == to_y and {x, z} != {to_x, to_z}

  # On the terrain, or as good as, and not on the way up: two such steps in a row are a landing (one may only pass over a
  # hilltop).
  defp near_ground?({_, last_y, _}, {x, y, z}, ground) do
    y - last_y <= @air_step_m and
      case ground.(x, z) do
        height when is_number(height) -> abs(y - height) <= @left_m
        _ -> false
      end
  end

  @doc """
  The player says it stands on platform `unit_id` (0: on none). Getting on or off one
  starts the grace; a report that changes nothing does not. The client repeats its
  whole movement state, SetPlatform(0) included, in its first packet after a teleport:
  read as a step off a platform, that report covered the drop the teleport began.
  """
  @spec platform(map(), non_neg_integer(), non_neg_integer(), integer()) :: map()
  def platform(state, guid, unit_id, now \\ System.monotonic_time(:millisecond)) do
    case state.player_info do
      %{^guid => info} ->
        on? = unit_id != 0
        # (stepping off, the grace is the one of the platform the player stood on)
        grace = if on?, do: @grace_ms, else: platform_grace(state, Map.get(info, :fall_platform_unit))
        # (`platform_unit` is what it stands on now, 0 on none; `fall_platform_unit` stays the last platform once it is off)
        after_ = Map.merge(info, %{fall_platform: on?, platform_unit: unit_id})
        after_ = if on?, do: Map.put(after_, :fall_platform_unit, unit_id), else: after_
        state = put_in(state.player_info[guid], after_)

        if on? != Map.get(info, :fall_platform, false) do
          Logger.info(
            "[Fall] player #{guid} world #{state.zone_id} #{if on?, do: "on", else: "off"} platform #{unit_id}: no fall counts for #{grace} ms"
          )

          exempt_for(state, guid, grace, now)
        else
          state
        end

      _ ->
        state
    end
  end

  @doc """
  The player moved to `position`. `ground` is `fn x, z -> height | nil end`; `hit`
  takes a fall's damage (`landed/5`).
  """
  @spec moved(
          map(),
          non_neg_integer(),
          tuple(),
          integer(),
          (number(), number() -> number() | nil) | nil,
          (map(), non_neg_integer(), pos_integer() -> map()) | nil
        ) :: map()
  def moved(
        state,
        guid,
        position,
        now \\ System.monotonic_time(:millisecond),
        ground \\ nil,
        hit \\ nil
      ) do
    with mode when mode != :off <- mode(),
         %{^guid => info} <- state.player_info do
      ground = ground || fn x, z -> Terrain.height_at(state.zone_id, x, z) end
      {info, thrown?} = throw_step(info, position, now, ground)
      state = put_in(state.player_info[guid], info)

      cond do
        exempt_now?(info) ->
          exempt(state, guid, now)

        thrown? or now < Map.get(info, :fall_exempt_until, now) ->
          state

        true ->
          before = Map.get(info, :fall)
          {tracker, drop} = Fall.step(before, position, now, ground)
          state = put_in(state.player_info[guid], Map.put(info, :fall, tracker))

          cond do
            drop -> landed(state, guid, drop, position, hit)
            ended?(before, tracker) -> not_counted(state, guid, before, position, ground)
            true -> state
          end
      end
    else
      _ -> state
    end
  end

  # A run of fast steps long enough to be a fall ended without one: logged, so a test
  # server's log shows the falls the rule passes over as well as those it counts.
  defp ended?(%{steps: steps}, %{steps: 0}), do: steps >= Fall.min_steps()
  defp ended?(_before, _tracker), do: false

  defp not_counted(state, guid, before, {x, y, z} = position, ground) do
    height = ground.(x, z)

    why =
      cond do
        height == nil ->
          "no terrain under it"

        not before.clear? ->
          "never #{Fall.clearance()} m clear of the terrain"

        true ->
          "ended #{Float.round((y - height) / 1, 1)} m from the terrain (a floor, water or a stop in mid-air)"
      end

    Logger.info(
      "[Fall] player #{guid} world #{state.zone_id} came down #{Float.round((before.top - y) / 1, 1)} m " <>
        "in #{before.steps} fast steps to #{inspect(position)}, not counted: #{why}"
    )

    state
  end

  @doc """
  The spell a player who steps off a platform gets, before `platform/4` notes the step: the
  `leave_spell` of the platform's spawn and the delay to cast it after (`leave_spell_delay_ms`, 0 by
  default) (the Hycrest Insurrection's drop ship gives its rocket pack, a slow fall, a second into
  the fall), or nil (still on it, never on one, or a platform without one).
  """
  @spec leave_spell(map(), non_neg_integer(), non_neg_integer()) ::
          {pos_integer(), non_neg_integer()} | nil
  def leave_spell(state, guid, 0) do
    with %{fall_platform: true, fall_platform_unit: unit} <- get_in(state, [:player_info, guid]),
         %BezgelorWorld.Zone.Creatures{} = creatures <- Map.get(state, :zone_creatures),
         %{spawn_def: %{leave_spell: spell} = spawn_def} when is_integer(spell) <-
           BezgelorWorld.Zone.Creatures.get(creatures, unit, System.monotonic_time(:millisecond)) do
      {spell, Map.get(spawn_def, :leave_spell_delay_ms, 0)}
    else
      _ -> nil
    end
  end

  def leave_spell(_state, _guid, _unit_id), do: nil

  # The grace after stepping off platform `unit` (its spawn's `fall_grace_ms`, else `@grace_ms`).
  defp platform_grace(%{zone_creatures: %BezgelorWorld.Zone.Creatures{} = creatures}, unit)
       when is_integer(unit) and unit > 0 do
    case BezgelorWorld.Zone.Creatures.get(creatures, unit, System.monotonic_time(:millisecond)) do
      %{spawn_def: %{fall_grace_ms: ms}} when is_integer(ms) and ms > 0 -> max(ms, @grace_ms)
      _ -> @grace_ms
    end
  end

  defp platform_grace(_state, _unit), do: @grace_ms

  defp exempt_now?(info) do
    Enum.any?([:taxi, :vehicle, :ghost], &(Map.get(info, &1) != nil)) or
      Map.get(info, :fall_platform, false) or
      info |> Map.get(:auras, %{}) |> Enum.any?(&exempting_aura?/1) or
      light?(info)
  end

  # Is the player's gravity below normal? A place whose low gravity another aura takes back (the
  # Halon Ring's Augmentation Control Room 68: a quarter times four) has normal gravity, and a pull
  # to the ground a higher one: falls cost what they do anywhere. Auras that are no plain multiplier
  # (no value, or an amount as the anti-gravity stimpacks 32032 have) exempt, whatever they come to.
  defp light?(info) do
    auras =
      for {_key, %{modifier: %{property: @gravity_multiplier}} = aura} <-
            Map.get(info, :auras, %{}),
          do: aura

    Enum.any?(auras, &(not multiplier?(&1.modifier))) or
      PropertyModifiers.apply(%{@gravity_multiplier => 1.0}, auras, 1)[@gravity_multiplier] < 1.0
  end

  defp multiplier?(modifier) do
    Map.get(modifier, :percentage, 0.0) != 0.0 and
      Enum.all?([:flat, :per_level], &(Map.get(modifier, &1, 0.0) == 0.0))
  end

  defp exempting_aura?({_key, %{modifier: %{property: property}}})
       when property in @exempt_properties,
       do: true

  defp exempting_aura?({_key, %{modifier: %{property: @falling_damage_multiplier} = modifier}}),
    do: not valued?(modifier)

  defp exempting_aura?(_), do: false

  # A modifier with a percentage, flat or per-level value; one with none is a switch (an
  # immunity), as `Zone.Mobility.regen_blocked/1` reads a regeneration modifier with none.
  defp valued?(modifier) do
    Enum.any?([:percentage, :flat, :per_level], &(Map.get(modifier, &1, 0.0) != 0.0))
  end

  @doc """
  The FallingDamageMultiplier of player `info` at `level`: 1.0 (its UnitProperty2
  default) with the valued modifiers of its auras applied (`Spell.PropertyModifiers`),
  never below 0.
  """
  @spec multiplier(map(), pos_integer()) :: float()
  def multiplier(info, level \\ 1) do
    modifiers =
      for {_key, %{modifier: %{property: @falling_damage_multiplier} = modifier} = aura} <-
            Map.get(info, :auras, %{}),
          valued?(modifier),
          do: aura

    case modifiers do
      [] ->
        1.0

      _ ->
        %{@falling_damage_multiplier => value} =
          PropertyModifiers.apply(%{@falling_damage_multiplier => 1.0}, modifiers, level)

        max(value, 0.0)
    end
  end

  @doc """
  Player `guid` landed from a fall of `drop` metres at `position`. Every fall is
  logged with its cost, a fall under the safe drop too (cost 0), so a test
  server's log can set the curve against real falls. In `:on` mode the combat log
  entry goes to the player and `hit` takes the health: the zone's damage pipeline
  (`Zone.Instance`: DelayDeath, the death, its dialog, its cause `:falling`).
  Without one (tests of the rule) only the health is set. A dead player (no
  health) or one in `:off` mode takes nothing.
  """
  @spec landed(
          map(),
          non_neg_integer(),
          number(),
          tuple(),
          (map(), non_neg_integer(), pos_integer() -> map()) | nil
        ) ::
          map()
  def landed(state, guid, drop, position, hit \\ nil) do
    with mode when mode != :off <- mode(),
         %Entity{health: health, max_health: max_health} = entity
         when is_integer(health) and health > 0 and is_integer(max_health) and max_health > 0 <-
           state.entities[guid],
         %{} = info <- state.player_info[guid],
         false <- exempt_now?(info) do
      multiplier = multiplier(info, level(entity))
      # (a fall in a vehicle that fights as a unit of its own costs that vehicle, a share of its own health)
      {health, max_health} = BezgelorWorld.Zone.Mounts.health(info[:mount], {health, max_health})
      amount = Fall.damage(drop, health, max_health, multiplier)

      Logger.info(
        log_line(
          state.zone_id,
          guid,
          drop,
          position,
          amount,
          health,
          max_health,
          mode,
          multiplier
        )
      )

      if mode == :on and amount > 0 do
        send_combat_log(state, guid, amount)
        (hit || (&set_health/3)).(state, guid, amount)
      else
        state
      end
    else
      _ -> state
    end
  end

  defp level(%Entity{level: level}) when is_integer(level) and level > 0, do: level
  defp level(_entity), do: 1

  @doc false
  # "[Fall] player 7 world 51 fell 40.0 m at {..}: would take 625 of 1000 health (62.5 % of
  # 1000 max; 25.0 m past the 15 m safe drop) (log)"; a scaled fall adds "; x0.4
  # FallingDamageMultiplier" inside the brackets.
  def log_line(
        world_id,
        guid,
        drop,
        position,
        amount,
        health,
        max_health,
        mode,
        multiplier \\ 1.0
      ) do
    verb = if mode == :on, do: "took", else: "would take"
    past = max(drop - Fall.safe_drop(), 0.0)

    scaled =
      if multiplier == 1.0,
        do: "",
        else: "; x#{Float.round(multiplier / 1, 3)} FallingDamageMultiplier"

    lethal = if amount > 0 and amount >= health, do: ": lethal", else: ""

    "[Fall] player #{guid} world #{world_id} fell #{Float.round(drop / 1, 1)} m at #{inspect(position)}: " <>
      "#{verb} #{amount} of #{health} health (#{Float.round(amount * 100 / max_health, 1)} % of #{max_health} max; " <>
      "#{Float.round(past / 1, 1)} m past the #{Fall.safe_drop()} m safe drop#{scaled})#{lethal} (#{mode})"
  end

  @doc "The UpdateHealthMask of a fall's health update (FallDamage)."
  @spec health_mask() :: non_neg_integer()
  def health_mask, do: @mask

  # CombatLogFallingDamage: "<unit> suffers <n> falling damage" in the player's combat log.
  defp send_combat_log(state, guid, amount) do
    with %{connection: connection} when is_pid(connection) <- state.player_info[guid] do
      send_packet(connection, %ServerCombatLog{
        entry: {:falling_damage, %{caster_id: guid, damage: amount}}
      })
    end
  end

  # Only the health and its packets, for a state with no zone behind it (tests of the rule).
  defp set_health(state, guid, amount) do
    entity = state.entities[guid]
    health = max(entity.health - amount, 0)

    for {other, %{connection: connection}} <- state.player_info, is_pid(connection) do
      if other == guid,
        do:
          send_packet(connection, %ServerPlayerHealthUpdate{
            unit_id: guid,
            health: health,
            mask: @mask
          }),
        else: send_packet(connection, %ServerEntityHealthUpdate{unit_id: guid, health: health})
    end

    put_in(state.entities[guid], %{entity | health: health})
  end

  defp send_packet(connection, %module{} = packet) do
    {:ok, writer} = module.write(packet, BezgelorProtocol.PacketWriter.new())

    BezgelorProtocol.Connection.send_packet(
      connection,
      module.opcode(),
      writer
      |> BezgelorProtocol.PacketWriter.flush_bits()
      |> BezgelorProtocol.PacketWriter.to_binary()
    )
  end
end
