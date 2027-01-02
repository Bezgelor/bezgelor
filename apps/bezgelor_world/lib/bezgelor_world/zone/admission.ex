defmodule BezgelorWorld.Zone.Admission do
  @moduledoc """
  Login under the account lock. Only the connection waits for other processes.
  The destination accepts a handover before the old zone retires the exact
  visit. The last zone with the old unit owns the single cancellation gate.

  A zone that has taken the entry is waited for a while longer (`answer_ms/0`, for the old and the new zone together;
  the install has a sixth of it in any case). One that has not answered by then hangs:
  the login fails, which ends the connection and gives the account's lock back. What the zone may still install goes
  with that connection.
  """

  alias BezgelorWorld.{ProcessLookup, Progress, WorldManager, ZoneRegistry}

  require Logger

  @answer_ms 30_000

  @doc "How long a zone that has taken an entry is waited for, in milliseconds."
  @spec answer_ms() :: pos_integer()
  def answer_ms, do: Application.get_env(:bezgelor_world, :admission_answer_ms, @answer_ms)

  def enter(zone, key, entity, character, session, spells, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    timer = get_in(session, [:ability_entry, :timer])
    ref = session.map_entry_ref
    probe = {:enter, entity, %{prepare_login: timer}, self(), %{}, ref, spells}
    gate = :atomics.new(1, [])

    # Before the zone is asked: it would wait for these writes with everyone in it.
    BezgelorDb.WriteBehind.flush(character.id, [:quests], remaining(deadline))

    with :ready <- prepare(zone, probe, deadline),
         {:ok, tracker} <- Progress.reserve_login(character, gate, remaining(deadline)) do
      guard = %{
        zone: zone,
        timer: timer,
        deadline: deadline,
        answer_until: deadline + answer_ms(),
        tracker: tracker,
        gate: gate
      }

      request = {:enter, entity, character, self(), %{}, ref, spells}

      try do
        with {:ok, old} <- previous(WorldManager.other_visit(session, key), entity.guid, deadline),
             {:ok, _, _} = success <- admit(request, old, guard),
             :ok <- Progress.await_login(tracker, gate) do
          success
        end
      after
        Progress.release_login(tracker, gate)
      end
    end
  end

  defp prepare(zone, request, deadline) do
    GenServer.call(zone, request, remaining(deadline))
  catch
    :exit, _ -> {:error, :zone_unavailable}
  end

  defp previous(nil, _, _), do: {:ok, nil}

  defp previous({key, pid, ref}, guid, deadline) do
    case ProcessLookup.whereis(ZoneRegistry, key) do
      nil ->
        {:ok, nil}

      old ->
        # Drain the queue without removing anything. The player can keep
        # acting while the destination decides, so drain again at retirement.
        case prepare(old, {:check_visit, guid, pid, ref}, deadline) do
          :present -> {:ok, {old, {:leave_visit, guid, pid, ref}}}
          :absent -> {:ok, nil}
          {:error, _} = error -> if Process.alive?(old), do: error, else: {:ok, nil}
        end
    end
  end

  defp admit(request, nil, guard), do: ask(guard.zone, request, guard)

  defp admit(request, {old, leave}, guard) do
    with :drain <- ask(guard.zone, request, Map.put(guard, :handover, true)) do
      case ask(old, leave, guard) do
        {:retired, buffs} ->
          request |> with_buffs(buffs) |> install(guard)

        :absent ->
          admit(request, nil, guard)

        {:error, :zone_down} ->
          if :atomics.get(guard.gate, 1) == 1,
            do: install(request, guard),
            else: admit(request, nil, guard)

        {:error, _} = error ->
          error
      end
    end
  end

  # What the retired unit still had on, in place of the last write the login read (`Spell.CarriedBuffs`).
  defp with_buffs(request, nil), do: request

  defp with_buffs({:enter, _, _, _, _, _, spells} = request, buffs),
    do: put_elem(request, 6, spells |> Map.delete(:stored_buffs) |> Map.put(:carried_buffs, buffs))

  # The destination has accepted and the old zone won the gate. As with
  # same-zone entry after claim, only a zone that fails or hangs can interrupt install.
  defp install(request, guard) do
    GenServer.call(guard.zone, {:install_login, request, guard}, answer_left(guard))
  catch
    :exit, {:timeout, _} -> given_up(guard.zone, guard)
    :exit, _ -> {:error, :zone_down}
  end

  # A GenServer timeout alone leaves a live request in the queue. Race
  # cancellation against dequeue, not against the reply. If the callback
  # already took the request, collect its answer or the monitored PID's DOWN,
  # unless it hangs there.
  defp ask(zone, request, guard) do
    id = :gen_server.send_request(zone, Tuple.insert_at(request, tuple_size(request), guard))

    case :gen_server.wait_response(id, remaining(guard.deadline)) do
      :timeout ->
        case :atomics.compare_exchange(guard.gate, 1, 0, 2) do
          :ok ->
            :gen_server.receive_response(id, 0)
            {:error, :timeout}

          1 ->
            case :gen_server.receive_response(id, answer_left(guard)) do
              :timeout -> given_up(zone, guard)
              result -> response(result)
            end
        end

      result ->
        response(result)
    end
  end

  # (an install that still waits in the zone's queue does nothing then)
  defp given_up(zone, guard) do
    :atomics.put(guard.gate, 1, 2)

    Logger.error(
      "Zone #{inspect(zone)} took a login and has not answered #{answer_ms()} ms after the entry's time: it is given up"
    )

    {:error, :timeout}
  end

  defp response({:reply, result}), do: result
  defp response({:error, _}), do: {:error, :zone_down}

  defp remaining(deadline), do: max(0, deadline - System.monotonic_time(:millisecond))

  defp answer_left(guard), do: max(remaining(guard.answer_until), div(answer_ms(), 6))

  @doc false
  def current?(nil), do: true
  def current?(timer), do: Process.read_timer(timer) not in [false, 0]

  @doc false
  def take?(guard, caller, character_id) do
    # All messages ahead of this request have now submitted their writes.
    # Keep the current unit if the writer cannot finish them in time.
    live?(guard, caller) and
      BezgelorDb.WriteBehind.flush(character_id, [:quests, :paths], remaining(guard.deadline)) == :ok and
      live?(guard, caller) and :atomics.compare_exchange(guard.gate, 1, 0, 1) == :ok
  end

  @doc false
  def live?(guard, caller) do
    Process.alive?(caller) and Process.alive?(guard.zone) and Process.alive?(guard.tracker) and
      current?(guard.timer) and remaining(guard.deadline) > 0
  end
end
