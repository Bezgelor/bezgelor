defmodule BezgelorWorld.WireReplay do
  @moduledoc """
  Plays the client side of a recorded session (`BezgelorWorld.WireRecording`) against a
  real world listener and compares what the server says with what it said when the
  session was recorded. Test-only. The idea comes from Genesis Prime (Jim Daily); see
  `docs/design/replayable-sessions.md` for the format and the stages.

  This is stage 1: the server is not deterministic (it reads the clock, draws random
  numbers, and its zones send on their own schedule), so the comparison is not byte for
  byte. The caller says what may differ:

  * `mask: %{opcode_name => :all | [{first_bit, bits}]}`: bits blanked in that message's
    body before comparing (bit 0 is the lowest bit of the first byte, the order the
    client reads fields in), or `:all` to compare its opcode only;
  * `unordered: [opcode_name]`: messages another process sends, which race the
    connection's own replies: each such opcode's messages are compared in their own order,
    but not their place among the others;
  * `interleave: {anchor, message, neighbors}`: just after the first anchor, one
    message may arrive anywhere among the contiguous neighbors. Its body and the
    order of the neighbors are still compared;
  * `interleave: :login_datacubes`: compare the single empty login snapshot
    in tracker order, independently of other senders;
  * `ignore: [opcode_name | {opcode_name, pick}]`: messages left out of the comparison
    altogether (a stream whose content depends on timing, such as creature movement);
    with `pick` (a function of the event), only those of the opcode it returns true for.

  Every mask weakens the check, so give each one a reason where it is declared.

  Pacing: before each recorded client message is sent, the replay waits until it has
  received as many compared server messages as had arrived before that message in the
  recording (or `step_timeout` passes). It never sleeps to match the recorded times.
  ClientHelloRealm is recorded without its body and is sent with `credentials:`
  (`{account_id, session_key, email}`); client messages the test client sent on its own
  (`auto`) are not sent, as the client answers again by itself.
  """

  import Bitwise

  alias BezgelorWorld.{TestClient, WireRecording}

  @type mismatch :: String.t()

  @doc """
  Replay the recording at `path` against the listener on `port`. Returns `:ok`, or
  `{:error, description}` naming the first message that differs. `record:` writes the
  replayed session too (for a diff by hand).
  """
  @spec run(Path.t(), non_neg_integer(), keyword()) :: :ok | {:error, mismatch()}
  def run(path, port, opts) do
    {_header, events} = WireRecording.read!(path)
    ignore = Keyword.get(opts, :ignore, [])
    step_timeout = Keyword.get(opts, :step_timeout, 15_000)
    settle_ms = Keyword.get(opts, :settle_ms, 300)
    compared? = &(&1[:from] == :server and not ignored?(&1, ignore))

    replay_path =
      Keyword.get(
        opts,
        :record,
        Path.join(System.tmp_dir!(), "replay-#{System.unique_integer([:positive])}.jsonl")
      )

    client =
      TestClient.connect(port, record: replay_path, scenario: "replay of #{Path.basename(path)}")

    {client, expected_before} =
      Enum.reduce(events, {client, 0}, fn event, {client, seen} ->
        cond do
          compared?.(event) ->
            {client, seen + 1}

          event[:from] == :client and not event.auto ->
            client = wait_for(client, compared?, seen, step_timeout)
            {send_recorded(client, event, opts), seen}

          true ->
            {client, seen}
        end
      end)

    client = wait_for(client, compared?, expected_before, step_timeout)
    {client, _} = TestClient.collect(client, settle_ms)
    actual = client |> TestClient.recorded_events() |> Enum.filter(compared?)
    TestClient.close(client)
    unless Keyword.has_key?(opts, :record), do: File.rm(replay_path)

    expected = Enum.filter(events, compared?)
    compare_messages(expected, actual, opts)
  end

  @doc false
  def compare_messages(expected, actual, opts) do
    mask = Keyword.get(opts, :mask, %{})
    interleave = Keyword.get(opts, :interleave)
    unordered = MapSet.new(Keyword.get(opts, :unordered, []))
    in_order? = &(not MapSet.member?(unordered, &1.name))

    ordered = fn events -> events |> Enum.filter(in_order?) |> interleave(interleave) end

    streams =
      [{"", ordered.(expected), ordered.(actual)}] ++
        for name <- Enum.sort(unordered) do
          {"#{name} (compared on its own): ", Enum.filter(expected, &(&1.name == name)),
           Enum.filter(actual, &(&1.name == name))}
        end

    Enum.find_value(streams, :ok, fn {label, expected, actual} ->
      case compare(expected, actual, mask) do
        :ok -> nil
        {:error, mismatch} -> {:error, label <> mismatch}
      end
    end)
  end

  # Tracker sends achievements, the datacube snapshot, then archive and map
  # data. Don't move the snapshot across a progression update or a world change.
  @entry_boundaries [
    :server_achievement_init,
    :server_achievement_update,
    :server_realm_first_achievement,
    :server_datacube_clear_all,
    :server_datacube_update,
    :server_datacube_volume_update,
    :server_galactic_archive_update,
    :server_galactic_archive_refresh,
    :server_zone_map,
    :server_tutorial,
    :server_titles,
    :server_title_update,
    :server_reputation_update,
    :server_reputation_override_add,
    :server_reputation_override_remove,
    :server_change_world,
    :server_player_entered_world
  ]

  defp interleave(events, nil), do: events

  defp interleave(events, :login_datacubes) do
    # Two zero counts. Leave populated snapshots, repeats and updates strict.
    case Enum.filter(events, &(&1.name == :server_datacube_update_list)) do
      [%{payload: <<0::64>>}] ->
        after_anchor(events, :server_achievement_init, :server_datacube_update_list, fn event ->
          event.name not in @entry_boundaries
        end)

      _ ->
        events
    end
  end

  defp interleave(events, {anchor, message, neighbors}) do
    after_anchor(events, anchor, message, &(&1.name == message or &1.name in neighbors))
  end

  defp after_anchor(events, anchor, message, in_stream?) do
    case Enum.split_while(events, &(&1.name != anchor)) do
      {before, [start | rest]} ->
        {run, tail} = Enum.split_while(rest, in_stream?)

        case Enum.split_with(run, &(&1.name == message)) do
          {[one], others} -> before ++ [start, one] ++ others ++ tail
          _ -> events
        end

      _ ->
        events
    end
  end

  @doc "`run/3`, failing the test with the mismatch."
  def assert_replays(path, port, opts) do
    case run(path, port, opts) do
      :ok ->
        :ok

      {:error, mismatch} ->
        ExUnit.Assertions.flunk("replay of #{Path.basename(path)} differs: " <> mismatch)
    end
  end

  @doc "A body with the masked bits blanked (`mask` as in `run/3`, for one message)."
  @spec masked(binary(), :all | [{non_neg_integer(), pos_integer()}]) :: binary()
  def masked(_payload, :all), do: <<>>

  def masked(payload, ranges) do
    size = byte_size(payload)

    value =
      Enum.reduce(ranges, :binary.decode_unsigned(payload, :little), fn {first, bits}, value ->
        value &&& bnot(((1 <<< bits) - 1) <<< first)
      end)

    if size == 0, do: payload, else: <<value::little-size(size * 8)>>
  end

  defp ignored?(event, ignore) do
    Enum.any?(ignore, fn
      {name, pick} -> event.name == name and pick.(event)
      name -> event.name == name
    end)
  end

  # -- sending --

  defp send_recorded(client, %{redacted: "credentials", name: :client_hello_realm}, opts) do
    {account_id, session_key, email} = Keyword.fetch!(opts, :credentials)
    TestClient.hello_realm(client, account_id, session_key, email)
  end

  defp send_recorded(_client, %{redacted: reason} = event, _opts),
    do: raise(ArgumentError, "no way to replay #{inspect(event.name)} (redacted: #{reason})")

  defp send_recorded(client, %{name: name, payload: payload}, _opts)
       when is_atom(name) and name != nil,
       do: TestClient.send_packet(client, name, payload)

  # -- pacing --

  defp wait_for(client, compared?, count, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_wait(client, compared?, count, deadline)
  end

  defp do_wait(client, compared?, count, deadline) do
    received = client |> TestClient.recorded_events() |> Enum.count(compared?)

    if received >= count or System.monotonic_time(:millisecond) >= deadline do
      client
    else
      {client, _} = TestClient.collect(client, 25)
      client |> TestClient.clear() |> do_wait(compared?, count, deadline)
    end
  end

  # -- comparing --

  defp compare(expected, actual, mask) do
    pairs = Enum.zip(expected, actual)

    case Enum.find_index(pairs, fn {e, a} -> key(e, mask) != key(a, mask) end) do
      nil when length(expected) == length(actual) ->
        :ok

      nil when length(expected) > length(actual) ->
        missing = Enum.drop(expected, length(actual))

        {:error,
         "#{length(missing)} of #{length(expected)} server messages never came, the first " <>
           "#{describe(hd(missing))} (#{Enum.map_join(Enum.take(missing, 8), ", ", & &1.name)})"}

      nil ->
        extra = Enum.drop(actual, length(expected))

        {:error,
         "#{length(extra)} server messages more than the recording's #{length(expected)}, the first " <>
           "#{describe(hd(extra))} (#{Enum.map_join(Enum.take(extra, 8), ", ", & &1.name)})"}

      i ->
        {e, a} = Enum.at(pairs, i)

        {:error,
         "server message #{i + 1} of #{length(expected)}: expected #{describe(e)}, got #{describe(a)}#{where(e, a, mask)}"}
    end
  end

  defp key(event, mask), do: {event.opcode, masked(event.payload, Map.get(mask, event.name, []))}

  defp describe(event),
    do:
      "#{event.name || event.opcode} (#{byte_size(event.payload)} bytes, recorded as line #{event.seq})"

  defp where(%{opcode: op} = e, %{opcode: op} = a, mask) do
    ranges = Map.get(mask, e.name, [])
    x = masked(e.payload, ranges)
    y = masked(a.payload, ranges)

    if byte_size(x) == byte_size(y) do
      diff = bxor(:binary.decode_unsigned(x, :little), :binary.decode_unsigned(y, :little))
      first = lowest_bit(diff, 0)

      "; first differing bit #{first} (byte #{div(first, 8)}: " <>
        "#{hex_at(x, div(first, 8))} recorded, #{hex_at(y, div(first, 8))} now)"
    else
      "; the body is #{byte_size(x)} bytes recorded, #{byte_size(y)} now"
    end
  end

  defp where(_e, _a, _mask), do: ""

  defp lowest_bit(value, n) when (value &&& 1) == 1, do: n
  defp lowest_bit(value, n), do: lowest_bit(value >>> 1, n + 1)

  defp hex_at(bin, at),
    do: bin |> binary_part(at, min(8, byte_size(bin) - at)) |> Base.encode16(case: :lower)
end
