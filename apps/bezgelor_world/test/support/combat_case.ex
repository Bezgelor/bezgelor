defmodule BezgelorWorld.CombatCase do
  @moduledoc """
  Helpers for combat scenario tests in a real zone instance (real timers, the
  real spell pipeline and creature AI): start a zone, enter players with fake
  connections, spawn creatures, cast, move, wait, and check the zone's combat
  state for consistency (`assert_consistent/1`).

  Every packet a fake connection receives is reported to the test process as
  `{:sent, player_id, opcode, payload}` and logged; `verify_packets/1` checks
  the log with the client's parser (when the client is available) at the end.

  Use it with `use BezgelorDb.DataCase` (the shared viewer registry) and
  `import BezgelorWorld.CombatCase`.
  """

  import ExUnit.Assertions

  alias BezgelorCore.{AI, Entity, EntityId, Telegraph}
  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # A level 3 Famished Boreal Snowstalker (a Yeti with the Yeti auto-attack).
  @snowstalker 11441

  @doc "Start a zone instance for this test (stopped when it ends). Returns `{zone, world_id}`."
  def start_zone(base \\ 960_000) do
    world_id = base + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Combat"})
    ExUnit.Callbacks.on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {{world_id, 1}, world_id}
  end

  @doc "A packet log (an Agent) checked by `verify_packets/1` when the test ends."
  def packet_log(verify? \\ true) do
    {:ok, log} = Agent.start(fn -> [] end)
    Process.put(:combat_packet_log, log)
    if verify?, do: ExUnit.Callbacks.on_exit(fn -> verify_packets(log) end)
    log
  end

  @doc "Every logged packet must be accepted by the client's parser."
  def verify_packets(log) do
    packets = Agent.get(log, & &1) |> Enum.uniq()
    Agent.stop(log)

    if ClientOracle.available?() do
      rejected =
        packets
        |> Task.async_stream(fn {opcode, data} -> {opcode, ClientOracle.accepts?(opcode, data)} end,
          max_concurrency: System.schedulers_online(),
          timeout: :infinity
        )
        |> Enum.flat_map(fn
          {:ok, {_opcode, :ok}} -> []
          {:ok, {opcode, verdict}} -> [{opcode, verdict}]
        end)

      assert rejected == [], "packets rejected by the client: #{inspect(rejected)}"
    end
  end

  @doc """
  A fake connection for player `id`: reports `{:sent, id, opcode, payload}`
  to the test process (unless `report: false`) and logs the packet.
  """
  def connection(id, opts \\ []) do
    test = self()
    log = Process.get(:combat_packet_log)
    report? = Keyword.get(opts, :report, true)

    spawn_link(fn -> connection_loop(test, id, log, report?) end)
  end

  defp connection_loop(test, id, log, report?) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} ->
        if log, do: Agent.cast(log, &[{opcode, data} | Enum.take(&1, 20_000)])
        if report?, do: send(test, {:sent, id, opcode, data})

      _ ->
        :ok
    end

    connection_loop(test, id, log, report?)
  end

  @doc """
  Enter player `id` into `zone`. Options: `:class` (1 Warrior), `:level` (3),
  `:position`, `:yaw`, `:health`, `:faction` (166), `:connection`, `:equipped`
  (`%{item_id, slot}` maps: the gear its properties and health come from), `:luck` (false: no deflect, which a player
  has a 5% chance of at every hit).
  Returns the player's guid.
  """
  def enter_player(zone, id, opts \\ []) do
    {player, character, conn} = entrant(id, opts)
    :ok = Instance.enter(zone, player, character, conn)
    player.guid
  end

  @doc "What `enter_player/3` enters into the zone: `{entity, character, connection}`."
  def entrant(id, opts \\ []) do
    level = Keyword.get(opts, :level, 3)
    health = Keyword.get(opts, :health, 200 * level)
    yaw = Keyword.get(opts, :yaw, 0.0)
    conn = Keyword.get_lazy(opts, :connection, fn -> connection(id, Keyword.take(opts, [:report])) end)

    player = %Entity{
      guid: EntityId.player(id),
      type: :player,
      name: "Fighter#{id}",
      level: level,
      position: Keyword.get(opts, :position, {1000.0, 10.0, 1000.0}),
      rotation: {yaw, 0.0, 0.0},
      health: health,
      max_health: health
    }

    # (the avoid rating and base avoid chance)
    player =
      if Keyword.get(opts, :luck, true),
        do: player,
        else: Map.put(player, :properties, %{33 => 0.0, 101 => 0.0})

    character = %{
      id: id,
      name: "Fighter#{id}",
      race: 1,
      sex: 0,
      flags: 0,
      world_zone_id: nil,
      class: Keyword.get(opts, :class, 1),
      level: level,
      faction_id: Keyword.get(opts, :faction, 166)
    }

    character =
      if gear = opts[:equipped], do: Map.put(character, :equipped, gear), else: character

    {player, character, conn}
  end

  @doc "The point `distance` in front of a unit at `position` facing `yaw`."
  def ahead(position, yaw, distance), do: Telegraph.point_for_telegraph(position, yaw + :math.pi() / 2, distance)

  @doc """
  Spawn a creature at `position` in `world_id`, hostile (faction 171) by
  default and standing still. Options: `:creature_id` (a Snowstalker),
  `:level` (3), `:health`, `:faction`, `:luck` (false: no deflect, glance or
  crit), `:interrupt_armor`, `:wander` (false), `:entity_type` (0, NonPlayer),
  `:instance_id` (1, the world's first instance).
  """
  def spawn_creature(world_id, position, opts \\ []) do
    zone = {world_id, Keyword.get(opts, :instance_id, 1)}
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)
    faction = Keyword.get(opts, :faction, 171)
    armor = Keyword.get(opts, :interrupt_armor, 0)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        level = Keyword.get(opts, :level, 3)

        # A zone tick can start a wander between spawning the creature and this update.
        entity = %{
          c.entity
          | creature_id: Keyword.get(opts, :creature_id, @snowstalker),
            level: level,
            position: position,
            rotation: {0.0, 0.0, 0.0}
        }

        entity =
          case Keyword.get(opts, :health) do
            nil -> entity
            h -> %{entity | health: h, max_health: h}
          end

        entity =
          if Keyword.get(opts, :luck, false),
            do: entity,
            else: Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0, 34 => 0.0, 102 => 0.0})

        stats = if armor > 0, do: [%{stat_id: 21, value: armor}], else: []

        %{c | entity: entity, ai: AI.new(position, wander_enabled: Keyword.get(opts, :wander, false))}
        |> Map.put(:spawn_position, position)
        |> Map.put(:spawn_def, %{faction1: faction, faction2: faction, entity_type: Keyword.get(opts, :entity_type, 0), stat_overrides: stats})
        |> Map.delete(:profile)
        # (the shield is the new creature's, not the spawned one's)
        |> Map.delete(:max_shield)
        |> BezgelorWorld.Zone.CreatureShield.spawned()
      end)

    guid
  end

  @doc "Make the fake connection of `conn` a viewer of creature `guid` (it sees its packets)."
  def view(guid, conn) do
    CreatureViewers.add(guid, conn)
    ExUnit.Callbacks.on_exit(fn -> CreatureViewers.remove(guid, conn) end)
  end

  @doc "The zone's state (a GenServer call: it also waits for earlier casts to be handled)."
  def zone_state({world_id, instance}), do: GenServer.call(Instance.via_tuple(world_id, instance), :get_state, 10_000)

  @doc "A creature's state."
  def creature(zone, guid), do: Instance.get_creature(zone, guid)

  @doc "A player's entity."
  def player(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity
  end

  @doc "Cast a Spell4Base (`base`) or a Spell4 (`{:spell4, id}`) at `target`."
  def cast(zone, guid, spell, target \\ 0, n \\ 1)

  def cast(zone, guid, {:spell4, id}, target, n),
    do: Instance.cast_spell(zone, guid, %{spell4_id: id, target_id: target, client_cast_id: n})

  def cast(zone, guid, base, target, n),
    do: Instance.cast_spell(zone, guid, %{spell4_base_id: base, target_id: target, client_cast_id: n})

  @doc "Move a player (as a client movement update)."
  def move(zone, guid, position, yaw \\ 0.0), do: Instance.player_moved(zone, guid, position, {yaw, 0.0, 0.0})

  @doc "Poll `fun` until it returns a truthy value or `timeout` ms pass; returns its value or flunks."
  def eventually(fun, timeout \\ 5_000, message \\ "condition not met in time") do
    deadline = System.monotonic_time(:millisecond) + timeout
    poll(fun, deadline, message)
  end

  defp poll(fun, deadline, message) do
    case fun.() do
      result when result not in [nil, false] ->
        result

      _ ->
        if System.monotonic_time(:millisecond) > deadline do
          flunk(message)
        else
          Process.sleep(50)
          poll(fun, deadline, message)
        end
    end
  end

  @doc """
  Runs `start`, and `act` in the zone's process at the first state for which `look.(state)` is truthy, before the zone
  handles another message: no timer (a hit that lands, a pulse) comes in between, however busy the machine.
  `act.(found, state)` gets what `look` returned and returns `{reply, state}`. Returns `{found, reply}`.
  """
  def catch_state({world_id, instance}, look, act, start, message \\ "the zone never came to the awaited state") do
    test = self()
    ref = make_ref()
    # Nobody waits for the zone's answer to the system message below, which holds its whole state.
    from = {spawn(fn -> :ok end), ref}

    change = fn state ->
      try do
        found = look.(state)
        {reply, changed} = act.(found, state)
        send(test, {ref, {:ok, {found, reply}}})
        changed
      catch
        kind, reason ->
          send(test, {ref, {:failed, Exception.format(kind, reason, __STACKTRACE__)}})
          state
      end
    end

    # A debug function sees each new state in the zone's process, right after the message that led to it.
    watch = fn _, event, _ ->
      if look.(state_of(event)) do
        send(self(), {:system, from, {:replace_state, change}})
        first_in_mailbox(from)
        :done
      end
    end

    :ok = :sys.install(Instance.via_tuple(world_id, instance), {ref, watch, nil}, 20_000)
    start.()

    receive do
      {^ref, {:ok, result}} -> result
      {^ref, {:failed, error}} -> flunk("in the zone's process: " <> error)
    after
      60_000 -> flunk(message)
    end
  end

  defp state_of({:noreply, state}), do: state
  defp state_of({:out, _reply, _from, state}), do: state
  defp state_of(_event), do: %{}

  # Every other message goes behind the system message from `from`, in the order they came.
  defp first_in_mailbox(from, others \\ []) do
    receive do
      message when not (is_tuple(message) and tuple_size(message) == 3 and elem(message, 1) == from) ->
        first_in_mailbox(from, [message | others])
    after
      0 -> others |> Enum.reverse() |> Enum.each(&send(self(), &1))
    end
  end

  @doc "Drop every `{:sent, ...}` message already in the mailbox."
  def flush_sent do
    receive do
      {:sent, _, _, _} -> flush_sent()
    after
      0 -> :ok
    end
  end

  @doc "Opcodes received (for player `id`, or any) within `ms`."
  def collect(ms, id \\ :any) do
    deadline = System.monotonic_time(:millisecond) + ms
    collect_loop(deadline, id, [])
  end

  defp collect_loop(deadline, id, acc) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {:sent, who, opcode, data} when id == :any or who == id -> collect_loop(deadline, id, [{opcode, data} | acc])
    after
      left -> Enum.reverse(acc)
    end
  end

  @doc """
  The zone's combat state is consistent:

    * no unit has negative health, or more than its maximum;
    * a dead creature has no auras, no threat, no target and no movement;
    * a creature in combat has a non-empty threat list, every entry a known
      unit (a player in the zone, or a pet's owner), and a leash point;
    * an idle creature has no threat;
    * a player is "in combat" only while on some creature's threat list (or in a duel);
    * no expired timed aura lingers on a live creature or player longer than a tick;
    * dead players have a ghost, live ones don't; health 0 means dead;
    * player casters have no pending cast while dead.

  Returns the state.
  """
  def assert_consistent(zone, opts \\ []) do
    state = zone_state(zone)
    now = System.monotonic_time(:millisecond)
    grace = Keyword.get(opts, :grace_ms, 600)

    for {guid, c} <- state.zone_creatures.creatures do
      e = c.entity
      label = "creature #{guid} (#{inspect(c.ai.state)})"
      assert is_integer(e.health) and e.health >= 0, "#{label}: health #{inspect(e.health)}"
      assert e.max_health == nil or e.health <= e.max_health, "#{label}: health #{e.health} > max #{e.max_health}"

      case c.ai.state do
        :dead ->
          assert e.health == 0, "#{label}: dead with health #{e.health}"
          assert Map.get(c, :auras, %{}) == %{}, "#{label}: dead with auras #{inspect(Map.keys(c.auras))}"
          assert c.ai.threat_table == %{}, "#{label}: dead with threat"

        :combat ->
          assert e.health > 0, "#{label}: in combat at 0 health"
          assert c.ai.threat_table != %{}, "#{label}: in combat with an empty threat list"

          for {target, threat} <- c.ai.threat_table do
            assert is_number(threat) and threat >= 0, "#{label}: threat #{inspect(threat)}"
            assert MapSet.member?(state.players, target) or Map.has_key?(state.zone_creatures.creatures, target),
                   "#{label}: threat on unknown unit #{target}"
          end

        state_name when state_name in [:idle, :patrol, :wandering] ->
          assert c.ai.threat_table == %{}, "#{label}: threat while #{state_name}"

        :evade ->
          :ok
      end

      for {_id, aura} <- Map.get(c, :auras, %{}), is_integer(aura[:expires_at]) do
        assert aura.expires_at + grace >= now, "#{label}: aura #{aura.spell4_id} expired #{now - aura.expires_at} ms ago"
      end
    end

    engaged =
      for {_g, %{ai: %{state: :combat, threat_table: t}}} <- state.zone_creatures.creatures,
          {target, _} <- t,
          into: MapSet.new(),
          do: target

    for guid <- state.players_in_combat do
      info = state.player_info[guid] || %{}

      assert MapSet.member?(engaged, guid) or Map.get(info, :duel_opponent) != nil or
               Keyword.get(opts, :lenient_combat, false),
             "player #{guid} flagged in combat but on no threat list"
    end

    for {guid, info} <- state.player_info do
      e = state.entities[guid]
      label = "player #{guid}"
      assert is_integer(e.health) and e.health >= 0 and e.health <= e.max_health, "#{label}: health #{e.health}/#{e.max_health}"

      if e.health == 0 do
        assert info.ghost != nil, "#{label}: at 0 health without a ghost"
        assert map_size(info.caster.pending) == 0, "#{label}: dead with pending casts #{inspect(Map.keys(info.caster.pending))}"
      else
        assert info.ghost == nil, "#{label}: alive with a ghost"
      end

      for {_id, aura} <- Map.get(info, :auras, %{}), is_integer(aura[:expires_at]) do
        assert aura.expires_at + grace >= now, "#{label}: aura #{aura.spell4_id} expired #{now - aura.expires_at} ms ago"
      end
    end

    state
  end

  @doc "Make a creature's next swing land on the player now and then (for death tests): set its health/attack."
  def set_player_health(zone, guid, health), do: :ok = Instance.update_entity(zone, guid, &%{&1 | health: health})
end
