defmodule BezgelorProtocol.SessionRecording do
  @moduledoc """
  The last two minutes of a player's game, kept only for a player who asked for it with `/c bug record on`, so that
  a bug report can carry them (docs/design/bug-reports.md, "The recording").

  It lives in the process dictionary of the player's connection: nobody else can read it, nothing is stored, and it
  ends with the connection. Leaving the world ends it too (`BezgelorProtocol.Connection.leave_world/2`).

  `sent/2` is told every world message the server sends, `received/2` every one the client sends and `moved/1` every
  position. For a player who did not ask, each is one look into the process dictionary at most. For one who did, the
  start of a message of interest is kept as it is (40 bytes, no text) and only read when a report is filed
  (`lines/2`). At most 1,500 rows and two minutes are kept.

  A report is often a conversation of several minutes, so `hold/0` keeps what was recorded when it began: the queue is
  immutable, so that costs nothing.

  The lines name units by their number and creature. No player's name and no chat is in them.
  """

  alias BezgelorProtocol.PacketReader

  @rows :bezgelor_session_recording
  @held :bezgelor_session_recording_held

  @window_ms 120_000
  @max_rows 1_500
  # Enough for the longest entry read below (a combat log's damage, 298 bits).
  @kept_bytes 40
  @move_ms 1_000
  # The newest lines a report takes.
  @max_lines 1_000

  @sent [
    :server_entity_create,
    :server_entity_destroy,
    :server_entity_death_state,
    :server_unit_entered_combat,
    :server_spell_start,
    :server_spell_cast_result,
    :server_combat_log,
    :server_quest_objective_update,
    :server_quest_state_change
  ]
  @received [
    :client_entity_select,
    :client_entity_interact,
    :client_activate_unit,
    :client_activate_unit_cast,
    :client_quest_accept,
    :client_quest_complete,
    :client_quest_abandon
  ]

  @nonplayer 0
  @player 20

  # The combat log's cast data: caster, target, spell, result.
  @cast_data [32, 32, 18, 4]
  @damage [32, 32, 32, 32, 32, 32, 1, 1, 1, 3, 8]
  @heal [32, 32, 32, 8]

  @quest_states %{
    1 => "accepted",
    2 => "achieved",
    3 => "completed",
    4 => "botched",
    5 => "mentioned",
    6 => "abandoned",
    7 => "ignored"
  }

  @doc "Begin a new recording for the calling connection."
  @spec start() :: :ok
  def start do
    Process.put(@rows, {:queue.new(), 0, nil})
    Process.delete(@held)
    :ok
  end

  @doc "End the calling connection's recording and forget it."
  @spec stop() :: :ok
  def stop do
    Process.delete(@rows)
    Process.delete(@held)
    :ok
  end

  @doc "Is the calling connection recorded?"
  @spec on?() :: boolean()
  def on?, do: Process.get(@rows) != nil

  @doc "Keep what is recorded now for the report that begins; the recording goes on."
  @spec hold(integer()) :: :ok
  def hold(now \\ now_ms()) do
    case Process.get(@rows) do
      nil -> :ok
      {rows, _count, _moved_at} -> Process.put(@held, {now, rows})
    end

    :ok
  end

  @doc "The report `hold/0` was for is sent or dropped."
  @spec release() :: :ok
  def release do
    Process.delete(@held)
    :ok
  end

  @doc "The server sent the client this message."
  @spec sent(atom(), binary(), integer() | nil) :: :ok
  def sent(opcode, payload, now \\ nil)
  def sent(opcode, payload, now) when opcode in @sent, do: keep(opcode, payload, now)
  def sent(_opcode, _payload, _now), do: :ok

  @doc "The client sent this message."
  @spec received(atom(), binary(), integer() | nil) :: :ok
  def received(opcode, payload, now \\ nil)
  def received(opcode, payload, now) when opcode in @received, do: keep(opcode, payload, now)
  def received(_opcode, _payload, _now), do: :ok

  @doc "The player is at this position; one a second is kept."
  @spec moved({number(), number(), number()}, integer() | nil) :: :ok
  def moved(position, now \\ nil) do
    case Process.get(@rows) do
      nil ->
        :ok

      {rows, count, moved_at} ->
        now = now || now_ms()

        if moved_at == nil or now - moved_at >= @move_ms,
          do: push(rows, count, now, {now, :moved, position}),
          else: :ok
    end
  end

  defp keep(opcode, payload, now) do
    case Process.get(@rows) do
      nil ->
        :ok

      {rows, count, moved_at} ->
        now = now || now_ms()
        # A copy: a part of the message would keep all of it in memory.
        start = payload |> binary_part(0, min(byte_size(payload), @kept_bytes)) |> :binary.copy()
        push(rows, count, moved_at, {now, opcode, start})
    end
  end

  defp push(rows, count, moved_at, {now, _, _} = row) do
    {rows, count} = trim(:queue.in(row, rows), count + 1, now - @window_ms)
    Process.put(@rows, {rows, count, moved_at})
    :ok
  end

  defp trim(rows, count, oldest) do
    case :queue.peek(rows) do
      {:value, {at, _, _}} when count > @max_rows or at < oldest ->
        trim(:queue.drop(rows), count - 1, oldest)

      _ ->
        {rows, count}
    end
  end

  @doc """
  The recording as lines, oldest first, each with the seconds before the report; nil without one. `self` is the
  player's own unit, shown as "the player". `held?: true` takes what `hold/0` kept, when it kept something.
  """
  @spec lines(integer() | nil, keyword()) :: [String.t()] | nil
  def lines(self, opts \\ []) do
    now = Keyword.get_lazy(opts, :now, &now_ms/0)
    held = if opts[:held?], do: Process.get(@held)

    case {held, Process.get(@rows)} do
      {{at, rows}, _} -> lines(rows, at, self)
      {nil, {rows, _count, _moved_at}} -> lines(rows, now, self)
      {nil, nil} -> nil
    end
  end

  defp lines(rows, now, self) do
    rows
    |> :queue.to_list()
    |> Enum.filter(fn {at, _, _} -> now - at <= @window_ms end)
    |> Enum.take(-@max_lines)
    |> Enum.map(fn {at, kind, data} -> "-#{seconds(now - at)} s  #{text(kind, data, self)}" end)
  end

  defp seconds(ms), do: :erlang.float_to_binary(max(ms, 0) / 1000, decimals: 1)

  defp text(:moved, {x, y, z}, _self),
    do:
      "the player is at #{Enum.map_join([x, y, z], " ", &:erlang.float_to_binary(&1 * 1.0, decimals: 1))}"

  defp text(opcode, start, self) do
    describe(opcode, start, self) || "#{opcode} (too short to read)"
  end

  defp describe(:server_entity_create, start, self) do
    case fields(start, [32, 6, 18]) do
      [guid, @nonplayer, creature] -> "#{unit(guid, self)} appears: creature #{creature}"
      [guid, @player, _] -> "#{unit(guid, self)} appears: a player"
      [guid, type, _] -> "#{unit(guid, self)} appears: entity type #{type}"
      nil -> nil
    end
  end

  defp describe(:server_entity_destroy, start, self) do
    with [guid] <- fields(start, [32]), do: "#{unit(guid, self)} disappears"
  end

  defp describe(:server_entity_death_state, start, self) do
    with [guid, dead] <- fields(start, [32, 1]),
         do: "#{unit(guid, self)} #{if dead == 1, do: "dies", else: "lives again"}"
  end

  defp describe(:server_unit_entered_combat, start, self) do
    with [guid, combat] <- fields(start, [32, 1]),
         do: "#{unit(guid, self)} #{if combat == 1, do: "enters", else: "leaves"} combat"
  end

  defp describe(:server_spell_start, start, self) do
    with [_cast, spell, _root, _parent, caster, _unused, target] <-
           fields(start, [32, 18, 18, 18, 32, 16, 32]),
         do: "#{unit(caster, self)} casts spell #{spell} at #{unit(target, self)}"
  end

  defp describe(:server_spell_cast_result, start, _self) do
    with [_cast, spell, result] <- fields(start, [32, 18, 9]),
         do: "the player's cast of spell #{spell} is answered with result #{result}"
  end

  defp describe(:server_quest_objective_update, start, _self) do
    with [quest, index, progress] <- fields(start, [15, 32, 32]),
         do: "quest #{quest}: objective #{index} is at #{progress}"
  end

  defp describe(:server_quest_state_change, start, _self) do
    with [quest, state] <- fields(start, [15, 32]),
         do: "quest #{quest}: #{Map.get(@quest_states, state, "state #{state}")}"
  end

  defp describe(:server_combat_log, start, self) do
    with [type] <- fields(start, [6]), do: combat(type, start, self)
  end

  defp describe(:client_entity_select, start, self) do
    with [guid] <- fields(start, [32]), do: "the player targets #{unit(guid, self)}"
  end

  defp describe(:client_entity_interact, start, self) do
    with [guid, type] <- fields(start, [32, 7]),
         do: "the player interacts with #{unit(guid, self)} (type #{type})"
  end

  defp describe(:client_activate_unit, start, self) do
    with [guid] <- fields(start, [32]), do: "the player uses #{unit(guid, self)}"
  end

  # Its first field is the use's own number.
  defp describe(:client_activate_unit_cast, start, self) do
    with [_use, guid] <- fields(start, [32, 32]), do: "the player uses #{unit(guid, self)}"
  end

  defp describe(:client_quest_accept, start, _self) do
    with [_location, _index, quest] <- fields(start, [9, 32, 15]),
         do: "the player accepts quest #{quest}"
  end

  defp describe(:client_quest_complete, start, _self) do
    with [quest] <- fields(start, [15]), do: "the player hands in quest #{quest}"
  end

  defp describe(:client_quest_abandon, start, _self) do
    with [quest] <- fields(start, [15]), do: "the player abandons quest #{quest}"
  end

  # CombatLogType (BezgelorProtocol.Packets.World.ServerCombatLog).
  defp combat(type, start, self) when type in [3, 6] do
    with [_, damage, _raw, shield, absorbed, _, _, _, killed, _, _, _, caster, target, spell, _] <-
           fields(start, [6] ++ @damage ++ @cast_data) do
      "#{unit(caster, self)} hits #{unit(target, self)} with spell #{spell} for #{damage}" <>
        " (shield #{shield}, absorbed #{absorbed})" <> if(killed == 1, do: ", a kill", else: "")
    end
  end

  defp combat(type, start, self) when type in [12, 13] do
    with [_, amount, over, _, _, caster, target, spell, _] <-
           fields(start, [6] ++ @heal ++ @cast_data) do
      "#{unit(caster, self)} heals #{unit(target, self)} with spell #{spell} for #{amount} (#{over} too much)"
    end
  end

  defp combat(17, start, self) do
    with [_, _, caster, target, spell, _] <- fields(start, [6, 1] ++ @cast_data),
         do: "#{unit(target, self)} deflects spell #{spell} of #{unit(caster, self)}"
  end

  defp combat(18, start, self) do
    with [_, caster, target, spell, _] <- fields(start, [6] ++ @cast_data),
         do: "#{unit(target, self)} is immune to spell #{spell} of #{unit(caster, self)}"
  end

  defp combat(8, start, self) do
    with [_, guid, damage] <- fields(start, [6, 32, 32]),
         do: "#{unit(guid, self)} takes #{damage} from a fall"
  end

  defp combat(type, _start, _self), do: "combat log entry of type #{type}"

  defp unit(0, _self), do: "nobody"
  defp unit(self, self), do: "the player"
  defp unit(guid, _self), do: "unit #{guid}"

  # The bit fields at the start of a message, or nil when it is shorter than they are.
  defp fields(start, sizes), do: fields(PacketReader.new(start), sizes, [])

  defp fields(_reader, [], values), do: Enum.reverse(values)

  defp fields(reader, [size | sizes], values) do
    case PacketReader.read_bits(reader, size) do
      {:ok, value, reader} -> fields(reader, sizes, [value | values])
      {:error, _} -> nil
    end
  end

  defp now_ms, do: System.monotonic_time(:millisecond)
end
