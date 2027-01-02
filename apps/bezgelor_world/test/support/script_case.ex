defmodule BezgelorWorld.ScriptCase do
  @moduledoc """
  A test harness for zone scripts (`BezgelorWorld.Script`): runs scripts in a
  real zone instance and asserts on what they did.

      use BezgelorWorld.ScriptCase

      test "the boss yells on aggro" do
        zone = start_zone(scripts: [{:creature, [26732], MyBoss, nil}])
        conn = connection()
        enter(zone, conn, position: {10.0, 0.0, 10.0})
        {:ok, boss} = spawn_creature(zone, 26732, {12.0, 0.0, 10.0})
        damage(zone, boss, player_guid(), 100)
        assert_action(zone, {:yell, :self, "You dare?"})
        assert_packet(:server_chat)
      end

  * `start_zone/1` - a zone instance on a fresh world id (no static spawns)
    with explicit script bindings (`scripts:` - `{type, ids, module, args}`,
    the same shape as `zone_data[:scripts]`), stopped when the test ends.
    `world_id:` picks the world (its static spawns load, its registry
    bindings don't apply unless listed; without `scripts:` the zone runs no
    script at all, and `scripts: nil` gives it the registry's, as on a live
    server); `instance:` makes it an instanced
    map's instance (`%{kind: :tutorial, ...}`: the instance data's spawns load);
    `load_timeout:` how long a big world (a city's thousands of spawns) may take
    to load before `start_zone/1` returns (10 s by default, as `Instance.info/1`).
    `shared_database: true` for a test whose database connection is shared
    (`BezgelorDb.DataCase.checkout_sandbox/1`): the zone uses that one. Without it the
    test and its zone get a connection of their own, on which the character's writer
    (`BezgelorDb.WriteBehind`) and the zone's tasks do not find a character of the test.
  * `connection/0` - a fake player connection: every packet sent to it is
    forwarded to the test as `{:sent, opcode, payload, verdict}`, where the
    verdict is the client oracle's (`:ok` when the oracle isn't available).
  * `enter/3` - a player (Exile Warrior by default) enters the zone.
  * `await_packet/2`, `collect_packets/1`, `refute_packet/2` - packets, each
    asserted to be accepted by the client's parser; `await_spell_start/2` waits
    for a spell's ServerSpellStart for as long as its own cast.
  * `actions/1`, `assert_action/3`, `script_list/1`, `script_errors/1`,
    `script_state/2`, `public_events/1` - the zone's script runtime;
    `activity/2` - its public events and challenges (`public_events:` on
    `start_zone/1` replaces the world's event definitions).
  * `trigger/4` - call a hook as if its event happened (by script name);
    `hold_timers/2` keeps a script's real timers from racing it.
  * `eventually/2` - poll a condition.
  """

  use ExUnit.CaseTemplate

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  using do
    quote do
      import BezgelorWorld.ScriptCase
      alias BezgelorWorld.Zone.Instance
    end
  end

  @player_id 7_701

  @doc "The test player's unit id."
  def player_guid(id \\ @player_id), do: EntityId.player(id)

  @doc "Start a zone instance with explicit script bindings."
  def start_zone(opts \\ []) do
    world_id = Keyword.get(opts, :world_id, 960_000 + System.unique_integer([:positive]))
    instance_id = Keyword.get(opts, :instance_id, 1)

    zone_data =
      %{id: world_id, name: "Script test", scripts: Keyword.get(opts, :scripts, [])}
      |> then(&if(pe = opts[:public_events], do: Map.put(&1, :public_events, pe), else: &1))
      |> then(&if(i = opts[:instance], do: Map.put(&1, :instance, i), else: &1))

    {:ok, pid} = InstanceSupervisor.start_instance(world_id, instance_id, zone_data)
    ExUnit.Callbacks.on_exit(fn -> InstanceSupervisor.stop_instance(world_id, instance_id) end)
    unless opts[:shared_database], do: allow_database(pid)
    # Wait for the spawns and scripts to load (handle_continue); a caller that names its own
    # `load_timeout` waits that long first (a city's load passes the default call timeout), then
    # `await_loaded/1` asks again if the machine is slow.
    if timeout = Keyword.get(opts, :load_timeout), do: :sys.get_state(pid, timeout)

    await_loaded({world_id, instance_id})
    {world_id, instance_id}
  end

  # `Instance.info/1` waits 10 s for the instance's `handle_continue`, which loads a world's spawns:
  # a capital carries 20,000 captured units, and a loaded machine reaches that limit, so ask again
  # (the instance is up; the call returns as soon as the load is done).
  defp await_loaded(key, attempts \\ 3)
  defp await_loaded(key, 1), do: Instance.info(key)

  defp await_loaded(key, attempts) do
    Instance.info(key)
  catch
    :exit, _reason -> await_loaded(key, attempts - 1)
  end

  defp allow_database(pid) do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.allow(BezgelorDb.Repo, self(), pid)
  rescue
    _ -> :ok
  catch
    _, _ -> :ok
  end

  @doc """
  A fake connection forwarding every packet to the test, with the oracle's verdict. The oracle has answered once before
  this returns: it starts at its first use, and until then no packet would reach the test, whose waits have begun.
  (One of its workers has: with `ORACLE_WORKERS` above 1 the others still start at their own first packet.)
  """
  def connection(test \\ self()) do
    if ClientOracle.available?(), do: ClientOracle.accepts?(:server_cinematic_complete, <<>>)
    spawn_link(fn -> loop(test) end)
  end

  defp loop(test) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} ->
        verdict = if ClientOracle.available?(), do: ClientOracle.accepts?(opcode, data), else: :ok
        send(test, {:sent, opcode, data, verdict})

      {tag, _} = msg
      when tag in [:forget_creature, :remember_creature, :teleport_to, :control_unit] ->
        send(test, msg)

      other ->
        send(test, {:connection_message, other})
    end

    loop(test)
  end

  @doc """
  The character `id` changes worlds, the instance's own reload at a Holo-Crypt wake too: their unit has the
  other id, which this answers. It is put back when the test ends (a test's character id may be a fixed one).
  """
  def change_unit_id(id) do
    before = EntityId.player(id)

    ExUnit.Callbacks.on_exit(fn ->
      if EntityId.player(id) != before, do: EntityId.next_player(id)
    end)

    EntityId.next_player(id)
  end

  @doc """
  A player enters: `position:`, `id:` (character id), `character:` (overrides:
  `faction_id` 167 Exile by default, `level`, `race`, ...), `health:`, `login:`,
  `luck:` (`false`: the player cannot deflect, so a hit that lands always lands; a
  player deflects 5% of hits by default, which makes a test that waits for one hit
  to hurt fail one run in twenty).
  """
  def enter(zone, conn, opts \\ []) do
    id = Keyword.get(opts, :id, @player_id)
    position = Keyword.get(opts, :position, {0.0, 0.0, 0.0})
    level = get_in(opts, [:character, :level]) || 3

    player = %Entity{
      guid: EntityId.player(id),
      type: :player,
      name: "Scripted",
      level: level,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: Keyword.get(opts, :health, 1000),
      max_health: Keyword.get(opts, :health, 1000)
    }

    # (the avoid rating and base avoid chance; `Spell.DamageCalculator` rolls a deflect first)
    player =
      if Keyword.get(opts, :luck, true),
        do: player,
        else: Map.put(player, :properties, %{33 => 0.0, 101 => 0.0})

    character =
      Map.merge(
        %{
          id: id,
          name: "Scripted#{id}",
          race: 1,
          sex: 0,
          class: 1,
          level: level,
          faction_id: 167,
          login: Keyword.get(opts, :login, true)
        },
        Map.new(Keyword.get(opts, :character, []))
      )

    :ok = Instance.enter(zone, player, character, conn)
    player.guid
  end

  @doc "Wait for a packet; every packet on the way must be accepted by the client."
  def await_packet(opcode, timeout \\ 3_000) do
    receive do
      {:sent, ^opcode, data, verdict} ->
        assert verdict == :ok, "#{opcode} rejected by the client: #{inspect(verdict)}"
        data

      {:sent, other, _data, verdict} ->
        assert verdict == :ok, "#{other} rejected by the client: #{inspect(verdict)}"
        await_packet(opcode, timeout)
    after
      timeout -> ExUnit.Assertions.flunk("no #{opcode} within #{timeout} ms")
    end
  end

  @doc """
  Wait for the ServerSpellStart of `spell4_id` (or of any of a list of ids); every packet on
  the way must be accepted by the client. The start goes out when the cast begins, so it is
  due before the cast bar ends: the wait is the spell's own cast (`CastMethod.duration/1`:
  its cast time, channel or phases; the longest of a list) plus `margin_ms`, however loaded
  the machine. Returns the payload.
  """
  def await_spell_start(spell4_ids, margin_ms \\ 1_000) do
    ids = List.wrap(spell4_ids)

    cast_ms =
      for id <- ids, reduce: 0 do
        acc ->
          {:ok, spell4} = BezgelorData.Store.get(:spells, id)
          max(acc, BezgelorWorld.Spell.CastMethod.duration(spell4))
      end

    timeout = cast_ms + margin_ms
    await_spell_start(ids, System.monotonic_time(:millisecond) + timeout, timeout)
  end

  defp await_spell_start(ids, deadline, timeout) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"

        if op == :server_spell_start and spell_start_id(data) in ids,
          do: data,
          else: await_spell_start(ids, deadline, timeout)
    after
      left ->
        ExUnit.Assertions.flunk("no ServerSpellStart of #{inspect(ids)} within #{timeout} ms")
    end
  end

  # ServerSpellStart: the cast's server unique id (32 bits), then the Spell4 id (18).
  defp spell_start_id(data) do
    {:ok, _cast, reader} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell4_id, _} = PacketReader.read_bits(reader, 18)
    spell4_id
  end

  @doc "Every packet within `ms`, as `[{opcode, payload}]`, each accepted by the client."
  def collect_packets(ms) do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        [{op, data} | collect_packets(ms)]
    after
      ms -> []
    end
  end

  @doc """
  Every packet within the next `ms`, as `[{opcode, payload}]`, each accepted by the client. Unlike `collect_packets/1`,
  which waits for `ms` of quiet, it stops at the deadline: a zone with a held cast that never ends is never quiet
  (Fragment Zero's two defence beams, Spell4 78327, send ServerSpellGo every 250 ms).
  """
  def collect_packets_for(ms), do: collect_packets_until(System.monotonic_time(:millisecond) + ms)

  defp collect_packets_until(deadline) do
    case deadline - System.monotonic_time(:millisecond) do
      left when left <= 0 ->
        []

      left ->
        receive do
          {:sent, op, data, verdict} ->
            assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
            [{op, data} | collect_packets_until(deadline)]
        after
          left -> []
        end
    end
  end

  @doc """
  Everything the zone has sent player `guid` so far and the test has not read yet, as `[{opcode, payload}]`, each accepted
  by the client. The test connection has the client's parser read every packet before it hands it over, so it can be behind
  the zone, and no fixed wait says that it has caught up. A marker sent behind the zone's packets does.
  """
  def packets_so_far(zone, guid, ms \\ 60_000), do: zone |> mark_packets(guid) |> packets_before(ms)

  @doc """
  Put a marker behind the packets the zone has sent player `guid` by now, without waiting for them; read them later
  with `packets_before/2`. For a fight that would go on while the test waits.
  """
  def mark_packets({world_id, instance_id}, guid) do
    # (The zone answers after what the test asked of it before, so those packets are ahead of the marker.)
    state = Instance.via_tuple(world_id, instance_id) |> GenServer.whereis() |> :sys.get_state()
    marker = {:packets_so_far, make_ref()}
    send(state.player_info[guid].connection, marker)
    marker
  end

  @doc "The packets ahead of a `mark_packets/2` marker, each accepted by the client."
  def packets_before(marker, ms \\ 60_000), do: packets_until(marker, System.monotonic_time(:millisecond) + ms)

  defp packets_until(marker, deadline) do
    receive do
      {:connection_message, ^marker} ->
        []

      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        [{op, data} | packets_until(marker, deadline)]
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        ExUnit.Assertions.flunk("the test's connection is still behind the zone")
    end
  end

  @doc "No `opcode` within `ms`."
  def refute_packet(opcode, ms \\ 500) do
    packets = collect_packets(ms)
    refute Enum.any?(packets, fn {op, _} -> op == opcode end), "unexpected #{opcode}"
    packets
  end

  @doc "The zone's recent script actions, oldest first, as `{script_name, action}`."
  def actions(zone),
    do: zone |> Instance.scripts(:log) |> Enum.reverse() |> Enum.map(&{&1.name, &1.action})

  @doc "Assert that a script action matching `pattern` happens within `timeout`."
  defmacro assert_action(zone, pattern, timeout \\ 3_000) do
    quote do
      BezgelorWorld.ScriptCase.eventually(
        fn ->
          Enum.any?(
            BezgelorWorld.ScriptCase.actions(unquote(zone)),
            &match?({_, unquote(pattern)}, &1)
          )
        end,
        unquote(timeout)
      ) ||
        ExUnit.Assertions.flunk(
          "no action #{unquote(Macro.to_string(pattern))}: #{inspect(BezgelorWorld.ScriptCase.actions(unquote(zone)))}"
        )
    end
  end

  @doc "Loaded script instances (summaries)."
  def script_list(zone), do: Instance.scripts(zone, :list)

  @doc "Recorded script errors, newest first."
  def script_errors(zone), do: Instance.scripts(zone, :errors)

  @doc "The zone's public event records."
  def public_events(zone), do: Instance.scripts(zone, :public_events)

  @doc "Public events and challenges (`BezgelorWorld.Zone.ActivityHooks.call/3`)."
  def activity(zone, request), do: Instance.activity(zone, request)

  @doc "The instance summary for the script named `name` (first match)."
  def script(zone, name), do: Enum.find(script_list(zone), &(&1.name == name))

  @doc "A script instance's state (by name)."
  def script_state(zone, name) do
    case script(zone, name) do
      nil -> nil
      %{id: id} -> with {:ok, state} <- Instance.scripts(zone, {:state, id}), do: state
    end
  end

  @doc """
  Hold the timers of the script instance with id `id` (`script_list/1`): the
  running ones of `min_ms` or more are cancelled and the script starts no such
  timers, so a test that fires its timers by hand (`trigger/4`) does not race
  the real ones on a slow machine. Shorter timers (a script's sequencing steps,
  such as flags set 300 ms after a spawn) keep running; `min_ms` defaults to
  1 000. `release_timers/2` undoes it.
  """
  def hold_timers(zone, id, min_ms \\ 1_000),
    do: :ok = Instance.scripts(zone, {:hold_timers, id, min_ms})

  @doc "Let the script instance with id `id` start timers again."
  def release_timers(zone, id), do: :ok = Instance.scripts(zone, {:release_timers, id})

  @doc "Call `hook(args..., ctx)` on the script named `name`."
  def trigger(zone, name, hook, args) do
    %{id: id} =
      script(zone, name) ||
        ExUnit.Assertions.flunk("no script #{name}: #{inspect(script_list(zone))}")

    Instance.scripts(zone, {:trigger, id, hook, args})
  end

  @doc "Spawn a creature of a Creature2 id through a script action (`{:spawn, ...}` from a helper script)."
  def creatures_of(zone, creature_id, position, range \\ 500.0) do
    zone
    |> Instance.creatures_in_range(position, range, true)
    |> Enum.filter(&(&1.entity.creature_id == creature_id))
  end

  @doc """
  The boss who won: the same unit, home at `anchor`, out of the fight, at full health and open to be hit again (no
  shield, not passive) within `timeout` ms. Returns the creature.
  """
  def home_again(zone, guid, anchor, timeout \\ 10_000) do
    eventually(
      fn ->
        with %{ai: %{state: state}, entity: entity} = c when state not in [:combat, :evade, :dead] <-
               Instance.get_creature(zone, guid),
             flags = Map.get(c, :script_flags) || %{},
             true <- entity.health == entity.max_health,
             true <-
               Map.get(flags, :invulnerable, false) == false and
                 Map.get(flags, :passive, false) == false,
             true <- BezgelorWorld.Script.Context.distance(entity.position, anchor) < 1.0 do
          c
        else
          _ -> nil
        end
      end,
      timeout
    )
  end

  @doc "Damage a creature as `attacker`."
  def damage(zone, guid, attacker, amount),
    do: Instance.damage_creature(zone, guid, attacker, amount)

  @doc """
  Put `players` in the fight with `enemy`: each hits it once, for one point (the first for 100, so that it turns to them).

  For every player whose health a test reads, once all of them have entered. Who is on nobody's threat list is out of combat
  and heals half a percent of their MAXIMUM health every quarter second (`regenerate_players`, `Zone.Instance`). With the
  millions a test gives them that is more than any hit: a hit reads as a miss, and a check that somebody was spared holds
  though they were hit.
  """
  def join_fight(zone, enemy, players) do
    for {player, n} <- Enum.with_index(List.wrap(players)) do
      {:ok, :damaged, _} = damage(zone, enemy, player, if(n == 0, do: 100, else: 1))
    end

    :ok
  end

  @doc """
  Press the Scientist's Scan key once (ClientPathScientistDismissScanbotPathAction, 0x015F, which
  the zone takes as `:scan_with_scanbot`): with the scanbot out it scans the player's target. A
  target is not scanned by being targeted alone.
  """
  def press_scan(zone, guid), do: Instance.path_mission(zone, guid, :scan_with_scanbot)

  @doc """
  Keep pressing the Scan key every 250 ms, as a player who presses it again until a scan starts
  (through a running scan or the bot's cooldown, where a press does nothing), until
  `release_scan/1` or the test's end. Returns the presser.
  """
  def hold_scan(zone, guid) do
    test = self()
    spawn_link(fn -> scan_presses(zone, guid, test) end)
  end

  @doc "Stop a `hold_scan/2` presser."
  def release_scan(presser), do: send(presser, :release)

  defp scan_presses(zone, guid, test) do
    press_scan(zone, guid)

    receive do
      :release -> :ok
    after
      250 -> if Process.alive?(test), do: scan_presses(zone, guid, test), else: :ok
    end
  end

  @doc """
  Put a player into the Void for 3.5 s (Void Slip 58428, GitHub #1039). Returns a function that says whether they are
  still there.
  """
  def slip_into_void({world, instance} = zone, player) do
    Instance.cast_spell(zone, player, %{
      spell4_id: 58_428,
      target_id: player,
      user_initiated: false
    })

    in_the_void? = fn ->
      state = GenServer.call(Instance.via_tuple(world, instance), :get_state)
      BezgelorWorld.Zone.PlayerAuras.planes(state.player_info[player]) == {4, 4}
    end

    if not eventually(in_the_void?, 2_000), do: raise("not in the Void")
    in_the_void?
  end

  @doc "Poll `fun` until it returns a truthy value or `timeout` passes; returns the value (or false)."
  def eventually(fun, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    poll(fun, deadline)
  end

  defp poll(fun, deadline) do
    case fun.() do
      result when result not in [nil, false] ->
        result

      _ ->
        if System.monotonic_time(:millisecond) > deadline do
          false
        else
          Process.sleep(50)
          poll(fun, deadline)
        end
    end
  end
end
