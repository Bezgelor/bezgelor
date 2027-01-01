defmodule BezgelorWorld.Instances.Manager do
  @moduledoc """
  The realm's instanced maps (F4): the `BezgelorWorld.Instances.Directory`
  state, the zone processes behind it, and the timers.

  One process for the realm (like `BezgelorWorld.Group.Manager`): instance
  numbering, map locks and lockouts span every world and group. It never calls
  a zone instance; zones and connections tell it what happened (casts), and it
  starts and stops zone instances through `BezgelorWorld.Zone.InstanceSupervisor`
  (one `Zone.WorldSupervisor` per world). Work that must happen in a player's
  own process (teleporting them out) is sent to the player's connection as a
  `{:run, ...}` message.

  Each second it expires stale reservations, checks group membership in group
  instances (pending removals), removes players whose countdown ran out, and
  unloads instances that have been empty for `Rules.empty_unload_ms/0`. Every
  hour it deletes expired lockouts.

  Telemetry: `[:bezgelor, :instance, :created | :entered | :left | :unloaded |
  :refused | :reset | :lockout | :removal]`.
  """

  use GenServer

  alias BezgelorWorld.Instances.{Directory, Rules}
  alias BezgelorWorld.Zone.InstanceSupervisor

  require Logger

  @tick_ms 1_000
  @expire_ms 3_600_000

  # -- client API --------------------------------------------------------------------

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Cast to the manager (never raises; a missing manager drops the message)."
  def cast(msg) do
    GenServer.cast(__MODULE__, msg)
  catch
    :exit, _ -> :ok
  end

  @doc "Call the manager; `{:error, :unavailable}` when it doesn't answer."
  def call(msg, timeout \\ 10_000) do
    GenServer.call(__MODULE__, msg, timeout)
  catch
    :exit, reason ->
      Logger.warning("[Instance] manager unavailable: #{inspect(reason, limit: 5)}")
      {:error, :unavailable}
  end

  # -- server ------------------------------------------------------------------------

  @impl true
  def init(_opts) do
    Logger.metadata(service: :instances)
    Process.send_after(self(), :tick, @tick_ms)
    send(self(), :expire_lockouts)
    state = %{dir: Directory.new(max_saved_id()), monitors: %{}}
    {:ok, adopt_running(state)}
  end

  # After a restart (a crash here), the instanced zones still running are
  # adopted with their players, so nothing is orphaned or leaks.
  defp adopt_running(state) do
    for {world_id, instance_id, pid} <- InstanceSupervisor.list_instances(), instance_id != 1, reduce: state do
      state ->
        try do
          case GenServer.call(pid, :info, 2_000) do
            %{instance: %{} = meta, occupants: occupants} ->
              Logger.warning("[Instance] adopting running instance #{world_id}/#{instance_id} (#{map_size(occupants)} players)")
              key = {world_id, instance_id}
              now = now()

              instance =
                Map.merge(meta, %{
                  key: key,
                  world_id: world_id,
                  instance_id: instance_id,
                  created_at: now,
                  occupants: occupants,
                  reserved: %{},
                  empty_since: if(occupants == %{}, do: now),
                  defeated: Enum.uniq(meta.defeated ++ saved_encounters(meta, instance_id))
                })

              {owner, difficulty} = {meta.owner, meta.difficulty}

              dir = %{
                state.dir
                | instances: Map.put(state.dir.instances, key, instance),
                  bindings: Map.put(state.dir.bindings, {owner, world_id, difficulty}, instance_id),
                  next_id: max(state.dir.next_id, instance_id + 1)
              }

              monitors =
                for {cid, cpid} <- occupants, into: state.monitors, do: {Process.monitor(cpid), {key, cid}}

              %{state | dir: dir, monitors: monitors}

            _ ->
              state
          end
        catch
          :exit, _ -> state
        end
    end
  end

  # The encounters defeated since the zone started, which it does not know: those of its lockouts.
  defp saved_encounters(%{lockout: lockout}, instance_id) when lockout not in [nil, :none] do
    lockouts = safe_db(fn -> BezgelorDb.Instances.lockouts_for_instance(instance_id) end) || []
    Enum.flat_map(lockouts, & &1.encounters)
  end

  defp saved_encounters(_meta, _instance_id), do: []

  # The world's own range (World.primeLevelMax; 0 without Prime levels), whichever way the instance is asked for.
  defp known_prime_level(%{world_id: world_id, prime_level: level} = req) when is_integer(level),
    do: %{req | prime_level: level |> max(0) |> min(Rules.max_prime_level(world_id))}

  defp known_prime_level(req), do: req

  defp max_saved_id do
    BezgelorDb.Instances.max_instance_id()
  rescue
    _ -> 0
  catch
    :exit, _ -> 0
  end

  @impl true
  def handle_call({:resolve, req}, _from, state) do
    now = now()
    req = req |> Map.put_new(:creation_limit, Rules.creation_limit()) |> known_prime_level()

    case Directory.resolve(state.dir, req, now) do
      {:ok, key, how, dir} ->
        # Hook instance_created: a module sets the capacity and scale of a new instance, once.
        dir = if how == :created, do: scaled(dir, key, req), else: dir
        instance = dir.instances[key]

        case ensure_running(instance, how) do
          :ok ->
            if how == :created, do: created(instance, req)
            {:reply, {:ok, instance}, %{state | dir: dir}}

          {:error, reason} ->
            Logger.error("[Instance] could not start #{inspect(key)}: #{inspect(reason)}")
            dir = if how == :created, do: Directory.unloaded(dir, key), else: state.dir
            {:reply, {:error, :instance_not_found}, %{state | dir: dir}}
        end

      {:error, reason} ->
        refused(req, reason)
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:login, character_id, group_id, key}, _from, state) do
    now = now()

    case state.dir.instances[key] do
      %{owner: owner} = instance ->
        eligible? =
          owner == {:solo, character_id} or owner == {:group, group_id} or
            Map.has_key?(instance.occupants, character_id) or
            # A match's instance (a battleground): the match keeps the member's place.
            match?({:match, _}, owner)

        if eligible? do
          instance = %{instance | reserved: Map.put(instance.reserved, character_id, now), empty_since: nil}
          {:reply, {:ok, instance}, put_in(state.dir.instances[key], instance)}
        else
          {:reply, {:error, :not_in_group}, state}
        end

      nil ->
        {:reply, {:error, :instance_not_found}, state}
    end
  end

  def handle_call({:reset, character_id, group_id, leader?, scope}, _from, state) do
    if group_id != nil and not leader? do
      {:reply, {:error, :not_leader}, state}
    else
      owner = Directory.owner(character_id, group_id)
      {results, stop, dir} = Directory.reset(state.dir, owner, scope)
      Enum.each(stop, &stop_instance(&1, :reset))

      for {world_id, result} <- results do
        Logger.info("[Instance] reset by #{character_id} (#{inspect(owner)}): world #{world_id} #{result}")
        :telemetry.execute([:bezgelor, :instance, :reset], %{count: 1}, %{world_id: world_id, result: result})
      end

      {:reply, {:ok, results}, %{state | dir: dir}}
    end
  end

  # A GM or the portal resets one instance: everyone inside goes back to their
  # return location, the instance stops, and (optionally) its lockouts go.
  def handle_call({:force_reset, key, opts}, _from, state) do
    case state.dir.instances[key] do
      nil ->
        {:reply, {:error, :instance_not_found}, state}

      instance ->
        for {cid, pid} <- instance.occupants, do: exit_player(pid, cid, :reset)

        if Keyword.get(opts, :lockouts, false),
          do: safe_db(fn -> BezgelorDb.Instances.delete_instance(instance.instance_id) end)

        # Give the players a moment to leave before the zone stops.
        delay = if instance.occupants == %{}, do: 0, else: 2_000
        Process.send_after(self(), {:stop_instance, key, :gm_reset}, delay)

        Logger.info("[Instance] #{inspect(key)} reset by GM (#{map_size(instance.occupants)} players sent out)")
        :telemetry.execute([:bezgelor, :instance, :reset], %{count: 1}, %{world_id: elem(key, 0), result: :gm})
        {:reply, :ok, %{state | dir: Directory.unloaded(state.dir, key)}}
    end
  end

  def handle_call({:leave_now, character_id}, _from, state) do
    case Directory.take_removal(state.dir, character_id) do
      {{_key, pid}, dir} ->
        exit_player(pid, character_id, :pending_removal)
        {:reply, :ok, %{state | dir: dir}}

      {nil, dir} ->
        {:reply, {:error, :no_pending_removal}, %{state | dir: dir}}
    end
  end

  def handle_call({:ensure, key}, _from, state) do
    case state.dir.instances[key] do
      nil ->
        {:reply, {:error, :instance_not_found}, state}

      instance ->
        case ensure_running(instance, :joined) do
          :ok -> {:reply, {:ok, BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key)}, state}
          {:error, _} -> {:reply, {:error, :instance_not_found}, state}
        end
    end
  end

  def handle_call({:existing, character_id, group_id, world_id}, _from, state) do
    {:reply, Directory.bound_instance(state.dir, Directory.owner(character_id, group_id), world_id), state}
  end

  # A residence's (or match's) instance by its owner (BezgelorWorld.Housing.zone/1).
  def handle_call({:bound, owner, world_id}, _from, state),
    do: {:reply, Directory.bound_instance(state.dir, owner, world_id), state}

  def handle_call({:instance_of, character_id}, _from, state),
    do: {:reply, Directory.instance_of(state.dir, character_id), state}

  def handle_call(:list, _from, state), do: {:reply, Map.values(state.dir.instances), state}
  def handle_call(:directory, _from, state), do: {:reply, state.dir, state}

  # Tests: run the periodic work now with a given clock.
  def handle_call({:tick, now}, _from, state), do: {:reply, :ok, tick(state, now)}

  @impl true
  def handle_cast({:entered, key, character_id, connection}, state) do
    if Directory.alive?(state.dir, key) and BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key) != nil do
      state = demonitor(state, character_id)
      ref = Process.monitor(connection)
      dir = Directory.entered(state.dir, key, character_id, connection)
      Logger.info("[Instance] character #{character_id} entered #{inspect(key)}")
      Bezgelor.Events.emit(:instance_entered, %{
        character_id: character_id,
        world_id: elem(key, 0),
        instance_id: elem(key, 1),
        kind: get_in(state.dir.instances, [key, Access.key(:kind)]),
        difficulty: get_in(state.dir.instances, [key, Access.key(:difficulty)])
      })
      {:noreply, %{state | dir: dir, monitors: Map.put(state.monitors, ref, {key, character_id})}}
    else
      # Reset while the player was loading into it: they were no occupant yet, so the reset sent nobody a way
      # out, and the zone has stopped or is about to. Or its zone stopped without a reset: they are in no zone.
      Logger.warning("[Instance] character #{character_id} entered #{inspect(key)}, unknown or without a zone, sending them out")
      exit_player(connection, character_id, :reset)
      {:noreply, state}
    end
  end

  def handle_cast({:left, key, character_id, reason}, state) do
    {:noreply, player_left(demonitor(state, character_id), key, character_id, reason)}
  end

  def handle_cast({:replaced, key, character_id, connection}, state) do
    if get_in(state.dir.instances, [key, :occupants, character_id]) == connection do
      {:noreply, player_left(demonitor(state, character_id, key), key, character_id, :replaced)}
    else
      {:noreply, state}
    end
  end

  # A zone reports a defeated encounter: saved progress, and lockouts for the
  # players inside when the world has a lockout.
  def handle_cast({:encounter_defeated, key, encounter}, state) do
    case state.dir.instances[key] do
      nil ->
        {:noreply, state}

      instance ->
        dir = Directory.defeated(state.dir, key, encounter)
        Logger.info("[Instance] #{inspect(key)} encounter #{encounter} defeated")

        if instance.lockout != :none do
          expires_at = Rules.reset_at(instance.lockout, DateTime.utc_now())

          for cid <- Map.keys(instance.occupants) do
            safe_db(fn ->
              BezgelorDb.Instances.save(
                %{
                  character_id: cid,
                  world_id: instance.world_id,
                  difficulty: instance.difficulty,
                  instance_id: instance.instance_id,
                  prime_level: instance.prime_level,
                  expires_at: expires_at
                },
                encounter
              )
            end)

            Logger.info("[Instance] character #{cid} saved to #{inspect(key)} until #{expires_at}")

            Bezgelor.Events.emit(:instance_lockout, %{
              character_id: cid,
              world_id: instance.world_id,
              instance_id: instance.instance_id,
              encounter: encounter,
              difficulty: instance.difficulty,
              expires_at: expires_at
            })
          end

          :telemetry.execute([:bezgelor, :instance, :lockout], %{count: map_size(instance.occupants)}, %{
            world_id: instance.world_id,
            encounter: encounter
          })
        end

        {:noreply, %{state | dir: dir}}
    end
  end

  @impl true
  def handle_info(:tick, state) do
    Process.send_after(self(), :tick, @tick_ms)
    {:noreply, tick(state, now())}
  end

  def handle_info(:expire_lockouts, state) do
    Process.send_after(self(), :expire_lockouts, @expire_ms)
    n = safe_db(fn -> BezgelorDb.Instances.expire() end)
    if is_integer(n) and n > 0, do: Logger.info("[Instance] #{n} lockouts expired")
    {:noreply, state}
  end

  def handle_info({:stop_instance, key, reason}, state) do
    stop_instance(key, reason)
    {:noreply, state}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Map.pop(state.monitors, ref) do
      {{key, cid}, monitors} -> {:noreply, player_left(%{state | monitors: monitors}, key, cid, :disconnect)}
      {nil, _} -> {:noreply, state}
    end
  end

  # The {:run, ...} reply from a connection we asked to teleport its player out.
  def handle_info({ref, _result}, state) when is_reference(ref), do: {:noreply, state}
  def handle_info(_msg, state), do: {:noreply, state}

  # -- internals ---------------------------------------------------------------------

  defp tick(state, now) do
    dir = Directory.expire_reservations(state.dir, now, Rules.reservation_ms())

    {started, cancelled, dir} =
      Directory.group_check(dir, &BezgelorWorld.Group.Manager.group_id/1, now, Rules.pending_removal_ms())

    for {cid, key, pid} <- started do
      Logger.info("[Instance] character #{cid} is no longer in the group of #{inspect(key)}: removal pending")
      :telemetry.execute([:bezgelor, :instance, :removal], %{count: 1}, %{world_id: elem(key, 0), result: :pending})
      send_packet(pid, %BezgelorProtocol.Packets.World.ServerPendingWorldRemoval{reason: 0})
    end

    for {cid, key, pid} <- cancelled do
      Logger.info("[Instance] character #{cid} rejoined the group of #{inspect(key)}: removal cancelled")
      send_packet(pid, %BezgelorProtocol.Packets.World.ServerPendingWorldRemovalCancel{})
    end

    {due, dir} = Directory.due_removals(dir, now)

    for {cid, key, pid} <- due do
      Logger.info("[Instance] character #{cid} removed from #{inspect(key)} (left the group)")
      :telemetry.execute([:bezgelor, :instance, :removal], %{count: 1}, %{world_id: elem(key, 0), result: :removed})
      exit_player(pid, cid, :group_membership)
    end

    dir =
      dir
      |> Directory.due_unloads(now, Rules.empty_unload_ms())
      |> Enum.reduce(dir, fn key, dir ->
        stop_instance(key, :empty)
        Directory.unloaded(dir, key)
      end)

    %{state | dir: dir}
  end

  defp player_left(state, key, character_id, reason) do
    if Directory.alive?(state.dir, key) do
      Logger.info("[Instance] character #{character_id} left #{inspect(key)} (#{reason})")
      Bezgelor.Events.emit(:instance_left, %{
        character_id: character_id,
        world_id: elem(key, 0),
        instance_id: elem(key, 1),
        reason: reason
      })
    end

    # A removal that was pending there is dropped with the player (`Directory.left/4`): its client is told, or the
    # warning would count down outside the instance (a teleport out that is not `Instances.exit_instance/2`, or a
    # warning that was sent while the player was already on the way out).
    with %{key: ^key} <- state.dir.removals[character_id],
         pid when is_pid(pid) <- get_in(state.dir.instances, [key, :occupants, character_id]),
         true <- reason != :disconnect do
      send_packet(pid, %BezgelorProtocol.Packets.World.ServerPendingWorldRemovalCancel{})
    end

    %{state | dir: Directory.left(state.dir, key, character_id, now())}
  end

  defp demonitor(state, character_id, zone_key \\ nil) do
    {drop, keep} =
      Enum.split_with(state.monitors, fn {_ref, {key, cid}} ->
        cid == character_id and (is_nil(zone_key) or key == zone_key)
      end)

    Enum.each(drop, fn {ref, _} -> Process.demonitor(ref, [:flush]) end)
    %{state | monitors: Map.new(keep)}
  end

  defp ensure_running(instance, how) do
    case BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, instance.key) do
      pid when is_pid(pid) ->
        :ok

      nil ->
        if how == :joined, do: Logger.warning("[Instance] #{inspect(instance.key)} was not running; starting it")

        case InstanceSupervisor.start_instance(instance.world_id, instance.instance_id, zone_data(instance)) do
          {:ok, _pid} -> :ok
          error -> error
        end
    end
  end

  # What the zone instance needs to know about itself (spawns, scripts, portal).
  defp zone_data(instance) do
    %{
      name: "#{instance.kind} #{instance.world_id}/#{instance.instance_id}",
      instance:
        Map.take(instance, [:kind, :owner, :difficulty, :prime_level, :rally, :defeated, :lockout, :max_players, :scale, :forces_level_scaling])
    }
  end

  # With no module on the hook the instance is left as the directory made it.
  defp scaled(dir, key, req) do
    if Bezgelor.Hooks.any?(:instance_created) do
      instance = dir.instances[key]

      payload = %Bezgelor.Hooks.InstanceCreated{
        world_id: instance.world_id,
        instance_id: instance.instance_id,
        kind: instance.kind,
        difficulty: instance.difficulty,
        group_size: Map.get(req, :group_size, 1),
        capacity: instance.max_players
      }

      result = Bezgelor.Hooks.filter(:instance_created, payload, %{realm_id: BezgelorCore.Realm.id()})

      instance =
        instance
        |> Map.put(:max_players, result.capacity)
        |> Map.put(:scale, result.scale)
        |> Map.put(:forces_level_scaling, result.forces_level_scaling)

      put_in(dir.instances[key], instance)
    else
      dir
    end
  end

  defp created(instance, req) do
    Logger.info(
      "[Instance] created #{instance.kind} #{inspect(instance.key)} for #{inspect(instance.owner)} " <>
        "(difficulty #{instance.difficulty}, prime #{instance.prime_level}, #{length(instance.defeated)} encounters saved)"
    )

    :telemetry.execute([:bezgelor, :instance, :created], %{count: 1}, %{
      world_id: instance.world_id,
      kind: instance.kind,
      character_id: req.character_id
    })
  end

  defp refused(req, reason) do
    Logger.warning("[Instance] entry to world #{req.world_id} refused for character #{req.character_id}: #{reason}")
    :telemetry.execute([:bezgelor, :instance, :refused], %{count: 1}, %{world_id: req.world_id, reason: reason})
  end

  defp stop_instance({world_id, instance_id} = key, reason) do
    case InstanceSupervisor.stop_instance(world_id, instance_id) do
      :ok ->
        Logger.info("[Instance] #{inspect(key)} unloaded (#{reason})")
        :telemetry.execute([:bezgelor, :instance, :unloaded], %{count: 1}, %{world_id: world_id, reason: reason})

      {:error, :not_found} ->
        :ok
    end
  end

  # Teleport the player out, in its own connection process.
  defp exit_player(pid, character_id, reason) do
    ref = make_ref()
    send(pid, {:run, self(), ref, &BezgelorWorld.Instances.exit_instance(&1, reason)})
    Logger.debug("[Instance] sending character #{character_id} out (#{reason})")
  end

  defp send_packet(pid, %module{} = packet) do
    {:ok, writer} = module.write(packet, BezgelorProtocol.PacketWriter.new())
    BezgelorProtocol.Connection.send_packet(pid, module.opcode(), BezgelorProtocol.PacketWriter.to_binary(writer))
  end

  defp safe_db(fun) do
    fun.()
  rescue
    error ->
      Logger.warning("[Instance] database: #{Exception.message(error)}")
      nil
  catch
    :exit, reason ->
      Logger.warning("[Instance] database: #{inspect(reason, limit: 5)}")
      nil
  end

  defp now, do: System.monotonic_time(:millisecond)
end
