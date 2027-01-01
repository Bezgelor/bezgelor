defmodule BezgelorWorld.TestClient do
  @moduledoc """
  A headless WildStar client for end-to-end tests: it talks to a real world
  listener over TCP with the real framing and encryption, and checks every
  packet it receives with the real client's parser (`BezgelorProtocol.ClientOracle`,
  when the client is available).

  Like the client: the world sends ServerHello encrypted with the auth build
  key; the client sends ClientHelloRealm (ClientEncrypted, same key), after
  which both sides use the session key (NexusForever SetEncryptionKey). Server
  packets arrive wrapped in ServerRealmEncrypted, client packets go in
  ClientEncrypted: `uint32 length (+4) | encrypted (opcode uint16 | payload)`.
  """

  import ExUnit.Assertions

  alias BezgelorCrypto.PacketCrypt
  alias BezgelorProtocol.{ClientOracle, Framing, Opcode, PacketWriter}
  alias BezgelorWorld.WireRecording

  defstruct socket: nil,
            crypt: nil,
            buffer: <<>>,
            inbox: [],
            oracle?: false,
            oracle_skip: [],
            # `record_failures/1`: oracle rejections and unknown opcodes are kept
            # here ({opcode, payload, reason}) instead of failing the test.
            failures: nil,
            # Verdicts already given, by {opcode, payload} hash: identical bytes
            # get the same verdict, so they're checked once.
            checked: MapSet.new(),
            # `oracle_sample/3`: {first, every} - per opcode, check the first
            # `first` distinct packets, then one in `every`; and the counts.
            sample: nil,
            seen_by_opcode: %{},
            # `timestamps/1`: when each packet came off the socket, as
            # {opcode, monotonic ms}, oldest first (before any oracle check).
            arrivals: nil,
            # `connect(port, record: path)`: the session written as JSON lines
            # (BezgelorWorld.WireRecording); nil when not recording (the default).
            recorder: nil

  @type t :: %__MODULE__{}

  @doc """
  Connect to a world listener and read its ServerHello.

  `record: path` writes the session to `path` as JSON lines (`BezgelorWorld.WireRecording`,
  replayed by `BezgelorWorld.WireReplay`), with `scenario:` as the header's description.
  Nothing is recorded without it.

  `oracle: false` checks no packet with the client oracle, the ServerHello neither: on a busy machine
  its answer can take longer than the server waits for a client to log in (15 s).
  """
  @spec connect(non_neg_integer(), keyword()) :: t()
  def connect(port, opts \\ []) do
    {:ok, socket} = :gen_tcp.connect(~c"localhost", port, [:binary, active: false])

    recorder =
      case Keyword.fetch(opts, :record) do
        {:ok, path} -> WireRecording.open(path, scenario: Keyword.get(opts, :scenario, ""))
        :error -> nil
      end

    client = %__MODULE__{
      socket: socket,
      crypt: PacketCrypt.new(PacketCrypt.key_from_auth_build()),
      oracle?: Keyword.get(opts, :oracle, true) and ClientOracle.available?(),
      recorder: recorder
    }

    {client, _hello} = expect(client, :server_hello)
    client
  end

  @doc "ClientHelloRealm with the account's session key; switches to the session key."
  @spec hello_realm(t(), integer(), binary(), String.t()) :: t()
  def hello_realm(client, account_id, session_key, email) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(account_id)
      |> PacketWriter.write_bytes(session_key)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(email)
      |> PacketWriter.write_uint32(3)
      |> PacketWriter.to_binary()

    # Never written to a recording: the message is redacted, and the recorder refuses any
    # other line that holds these.
    client = add_secrets(client, [session_key, email])
    client = send_packet(client, :client_hello_realm, payload)
    %{client | crypt: PacketCrypt.new(PacketCrypt.key_from_ticket(session_key))}
  end

  @doc "Send a client packet (opcode atom, payload) inside ClientEncrypted."
  @spec send_packet(t(), atom(), binary()) :: t()
  def send_packet(client, opcode, payload), do: send_packet(client, opcode, payload, [])

  defp send_packet(client, opcode, payload, record_opts) do
    inner = <<Opcode.to_integer(opcode)::little-16, payload::binary>>
    {:ok, encrypted} = PacketCrypt.encrypt(client.crypt, inner)
    wrapped = <<byte_size(encrypted) + 4::little-32, encrypted::binary>>
    :ok = :gen_tcp.send(client.socket, Framing.frame_packet(Opcode.to_integer(:client_encrypted), wrapped))
    record(client, :client, Opcode.to_integer(opcode), opcode, payload, record_opts)
  end

  @doc """
  Receive until `opcode` arrives; returns the client and that payload. Every
  packet on the way is kept in `inbox` (in order) and checked by the oracle.
  """
  @spec expect(t(), atom(), non_neg_integer()) :: {t(), binary()}
  # Generous: the oracle check takes a moment per packet, and a zone sends many.
  def expect(client, opcode, timeout \\ 30_000) do
    case Enum.split_while(client.inbox, fn {op, _} -> op != opcode end) do
      {before, [{^opcode, payload} | rest]} ->
        {%{client | inbox: before ++ rest}, payload}

      {_, []} ->
        deadline = System.monotonic_time(:millisecond) + timeout
        client |> receive_until(deadline, opcode) |> expect(opcode, 0)
    end
  end

  @doc "Every packet received within `ms` (kept in the inbox too)."
  @spec collect(t(), non_neg_integer()) :: {t(), [{atom(), binary()}]}
  def collect(client, ms) do
    client = receive_until(client, System.monotonic_time(:millisecond) + ms, nil)
    {client, client.inbox}
  end

  @doc """
  Stop checking these opcodes with the oracle (each check takes a moment; a
  test running two clients can't keep up with creature movement otherwise).
  Only for packets other tests already check.
  """
  def skip_oracle(client, opcodes), do: %{client | oracle_skip: opcodes}

  @doc """
  Keep oracle rejections and unknown opcodes in `failures` instead of failing
  (a long-running bot reports them as findings and goes on).
  """
  def record_failures(client), do: %{client | failures: []}

  @doc """
  Bound the oracle's work on a long session: per opcode, the first `first`
  distinct packets are checked, then one in `every` (every opcode is still
  checked, and identical bytes once). A day-one run receives ~100 packets a
  second in a busy zone, mostly creature movement, more than one oracle
  worker checks.
  """
  def oracle_sample(client, first, every), do: %{client | sample: {first, every}}

  @doc "Take the recorded failures (oldest first) and clear them."
  def take_failures(%{failures: nil} = client), do: {client, []}
  def take_failures(client), do: {%{client | failures: []}, Enum.reverse(client.failures)}

  @doc "Record when each packet arrives from now on (`arrivals`, read with `take_arrivals/1`)."
  def timestamps(client), do: %{client | arrivals: []}

  @doc "The recorded arrivals ({opcode, monotonic ms}, oldest first), cleared."
  def take_arrivals(client), do: {%{client | arrivals: []}, client.arrivals || []}

  @doc "Drop what's in the inbox."
  def clear(client), do: %{client | inbox: []}

  @doc "Whether the server closes the connection within `ms`. What it still sends is read away, unchecked."
  @spec closed_by_server?(t(), non_neg_integer()) :: boolean()
  def closed_by_server?(client, ms \\ 10_000),
    do: closed_until?(client.socket, System.monotonic_time(:millisecond) + ms)

  defp closed_until?(socket, deadline) do
    case :gen_tcp.recv(socket, 0, max(deadline - System.monotonic_time(:millisecond), 0)) do
      {:ok, _data} -> closed_until?(socket, deadline)
      {:error, reason} -> reason != :timeout
    end
  end

  @doc "Close the connection (and the recording, if any: the client closed it)."
  def close(client) do
    if client.recorder, do: WireRecording.close(client.recorder, :client)
    :gen_tcp.close(client.socket)
  end

  @doc "The recorded session so far (`BezgelorWorld.WireRecording.events/1`), or [] when not recording."
  def recorded_events(%{recorder: nil}), do: []
  def recorded_events(client), do: WireRecording.events(client.recorder)

  defp add_secrets(%{recorder: nil} = client, _secrets), do: client
  defp add_secrets(client, secrets), do: %{client | recorder: WireRecording.add_secrets(client.recorder, secrets)}

  defp record(%{recorder: nil} = client, _from, _opcode, _name, _payload, _opts), do: client

  defp record(client, from, opcode, name, payload, opts),
    do: %{client | recorder: WireRecording.message(client.recorder, from, opcode, name, payload, opts)}

  defp receive_until(client, deadline, opcode) do
    left = deadline - System.monotonic_time(:millisecond)

    cond do
      opcode != nil and Enum.any?(client.inbox, fn {op, _} -> op == opcode end) ->
        client

      left <= 0 ->
        if opcode, do: flunk("no #{opcode}; got #{inspect(Enum.map(client.inbox, &elem(&1, 0)))}")
        client

      true ->
        case :gen_tcp.recv(client.socket, 0, left) do
          {:ok, data} -> client |> absorb(data) |> receive_until(deadline, opcode)
          {:error, :timeout} -> receive_until(client, deadline, opcode)
          {:error, reason} -> flunk("connection #{inspect(reason)}")
        end
    end
  end

  defp absorb(client, data) do
    at = System.monotonic_time(:millisecond)
    {:ok, frames, rest} = Framing.parse_packets(client.buffer <> data)

    {packets, client} =
      Enum.map_reduce(frames, client, fn {opcode, payload}, client ->
        {opcode, payload} = unwrap(client, opcode, payload)
        name = case Opcode.from_integer(opcode), do: ({:ok, n} -> n; _ -> opcode)
        client = record(client, :server, opcode, if(is_atom(name), do: name), payload, [])
        {{name, payload}, client}
      end)

    # One emulator process per check: run a batch's checks side by side (a
    # zone sends hundreds of entities on entry).
    {fresh, checked, seen} =
      Enum.reduce(packets, {[], client.checked, client.seen_by_opcode}, fn {name, payload} = packet, {fresh, checked, seen} ->
        key = :erlang.phash2({name, payload})

        cond do
          MapSet.member?(checked, key) ->
            {fresh, checked, seen}

          sampled_out?(client.sample, Map.get(seen, name, 0) + 1) ->
            {fresh, checked, Map.update(seen, name, 1, &(&1 + 1))}

          true ->
            {[packet | fresh], MapSet.put(checked, key), Map.update(seen, name, 1, &(&1 + 1))}
        end
      end)

    client = %{client | seen_by_opcode: seen}

    client =
      if is_list(client.arrivals),
        do: %{client | arrivals: client.arrivals ++ for({name, _} <- packets, do: {name, at})},
        else: client

    results =
      fresh
      |> Enum.reverse()
      |> Task.async_stream(fn {name, payload} -> {name, payload, check(client, name, payload)} end,
        max_concurrency: String.to_integer(System.get_env("ORACLE_WORKERS", "1")),
        timeout: :infinity
      )
      |> Enum.map(fn {:ok, result} -> result end)

    client =
      Enum.reduce(results, client, fn
        {_name, _payload, :ok}, client ->
          client

        {name, payload, result}, %{failures: failures} = client when is_list(failures) ->
          %{client | failures: [{name, payload, result} | failures]}

        {name, _payload, result}, client ->
          assert {^name, :ok} = {name, result}
          client
      end)

    # A rejected packet is checked again if it comes again (it isn't cached as fine).
    rejected = for {name, payload, result} <- results, result != :ok, do: :erlang.phash2({name, payload})
    checked = Enum.reduce(rejected, checked, &MapSet.delete(&2, &1))

    client = %{client | buffer: rest, inbox: client.inbox ++ packets, checked: checked}
    Enum.reduce(packets, client, &acknowledge/2)
  end

  # Like the real client (WildStar64.exe 0x14057a630): a ServerMovementControl is answered with
  # 0x0635 (Server0635 in NexusForever) carrying its ticket, before the unit is moved again.
  defp acknowledge({:server_movement_control, <<ticket::little-32, _::binary>>}, client),
    do: send_packet(client, :server0635, <<ticket::little-32>>, auto: true)

  defp acknowledge(_packet, client), do: client

  defp sampled_out?(nil, _n), do: false
  defp sampled_out?({first, every}, n), do: n > first and rem(n, every) != 0

  # Like the real client, accept nothing on the world connection that isn't
  # inside ServerRealmEncrypted ("message from [id] without wrapper").
  defp unwrap(client, opcode, payload) do
    if opcode == Opcode.to_integer(:server_realm_encrypted) do
      <<_size::little-32, encrypted::binary>> = payload
      {:ok, <<inner::little-16, inner_payload::binary>>} = PacketCrypt.decrypt(client.crypt, encrypted)
      {inner, inner_payload}
    else
      flunk("world packet without ServerRealmEncrypted wrapper: #{inspect(Opcode.from_integer(opcode))}")
    end
  end

  defp check(%{oracle?: false}, _name, _payload), do: :ok

  # `oracle?` can also be a filter: only the opcodes it accepts are checked
  # (a test can skip the creature packet stream, which other tests check).
  defp check(%{oracle?: only} = client, name, payload) when is_function(only, 1) do
    if only.(name), do: check(%{client | oracle?: true}, name, payload), else: :ok
  end

  defp check(client, name, payload) when is_atom(name) do
    if name in client.oracle_skip, do: :ok, else: ClientOracle.accepts?(name, payload)
  end

  defp check(_client, name, _payload), do: {:error, "unknown opcode #{inspect(name)}"}
end
