defmodule BezgelorProtocol.ClientOracle do
  @moduledoc """
  Checks server packet bytes against the real WildStar client's own parser.

  Runs the client's unpack function for a message (located by the Ghidra message
  table) under the Unicorn CPU emulator, via our `tools/community/oracle/oracle.py`
  in batch mode: a small pool of long-lived Python workers
  (`BezgelorProtocol.ClientOracle.Pool`, `ORACLE_WORKERS`, default 1: each worker maps the client image, about 0.2 GB), one
  message per line. A process per packet saturated the machine when several
  test runs checked hundreds of packets at once. Neither the client binary nor the decompiled
  material is part of this repository, so tests using this are tagged
  `:client_oracle` and skipped when the files aren't present.

  Configure with:
    * `WILDSTAR_CLIENT_EXE` (default
      `$XDG_DATA_HOME/bezgelor/client/Client64/WildStar64.exe`)
    * `WILDSTAR_ORACLE_DIR` (default `$XDG_DATA_HOME/bezgelor/re/ghidra`; must contain
      `venv/bin/python` (with unicorn) and `message_table.csv`)
    * `ORACLE_WORKERS` (default 1): batch workers per test run (about 0.2 GB each)
  """

  alias BezgelorProtocol.{Opcode, PacketWriter}

  @doc "Are the client binary and oracle available on this machine?"
  def available? do
    Enum.all?([exe(), python(), script(), table()], &File.exists?/1)
  end

  @doc """
  Unpack `payload` (packet bytes after the 16-bit opcode) with the client's parser.

  Returns `{:ok, %{consumed_bits: n, total_bits: m, struct: hex}}` when the client
  accepted it, or `{:error, reason}`.
  """
  def unpack(opcode, payload) when is_atom(opcode) and is_binary(payload) do
    id = opcode |> Opcode.to_integer() |> Integer.to_string(16)

    case BezgelorProtocol.ClientOracle.Pool.unpack(id, Base.encode16(payload)) do
      {:ok, %{"error" => error}} ->
        {:error, error}

      {:ok, %{"hresult" => 0} = r} ->
        {:ok,
         %{consumed_bits: r["consumed_bits"], total_bits: r["total_bits"], struct: r["struct"]}}

      {:ok, %{"hresult" => hr}} ->
        {:error, "client unpack returned HRESULT 0x#{Integer.to_string(hr, 16)}"}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Accepted means: HRESULT 0, no bits read past the end of the payload, and every
  bit consumed except the final byte's padding.
  """
  def accepts?(opcode, payload) do
    case unpack(opcode, payload) do
      # The emulated reader is padded with zeros past the payload, so the client
      # reading *more* bits than we sent (a truncated packet) must fail too.
      {:ok, %{consumed_bits: c, total_bits: t}} when c <= t and t - c < 8 ->
        :ok

      {:ok, %{consumed_bits: c, total_bits: t}} when c > t ->
        {:error, "client read #{c} bits but only #{t} were sent"}

      {:ok, %{consumed_bits: c, total_bits: t}} ->
        {:error, "client consumed #{c} of #{t} bits"}

      error ->
        error
    end
  end

  @doc """
  The client->server direction: run the client's pack function for `opcode` on `struct` (the
  client's message struct, laid out as the decompiled pack function reads it) and return
  `{:ok, payload, bits}`, the bytes the client sends, for a reader to decode. One short `oracle.py
  --pack` process per call (not the pool: few tests need it).
  """
  def pack(opcode, struct) when is_atom(opcode) and is_binary(struct) do
    id = opcode |> Opcode.to_integer() |> Integer.to_string(16)
    args = ["-I", script(), exe(), id, "--pack", Base.encode16(struct), "--table", table()]

    with {out, 0} <- System.cmd(python(), args, stderr_to_stdout: false),
         line when is_binary(line) <- out |> String.split("\n", trim: true) |> List.last(),
         {:ok, %{"payload" => hex, "bits" => bits}} <- Jason.decode(line) do
      {:ok, Base.decode16!(hex, case: :mixed), bits}
    else
      {out, status} when is_integer(status) -> {:error, "oracle exited with #{status}: #{out}"}
      other -> {:error, inspect(other)}
    end
  end

  @doc """
  The client's own handling of an ICComm join reply (`:server_ic_comm_channel_join`, handler
  0x140630930, or `:server_ic_comm_channel_join_result`, handler 0x140630cd0): its unpack function
  AND its message handler run on `payload`, against a pending channel registered under
  (`type`, `name`), the key `ICCommLib.JoinChannel(name, type)` stores. Returns the decoded JSON:
  `"parsed"` (what the unpack function read), `"ready"` (the flag `channel:IsReady()` returns),
  `"channel_id_stored"`, and `"callbacks"` (the join-result calls, each with its `"result"`). See
  `Client.ic_channel` in tools/community/oracle/oracle.py for what is the client's code and what
  is hand-built around it.
  """
  def ic_channel(opcode, payload, type, name) when is_atom(opcode) and is_binary(payload) do
    id = opcode |> Opcode.to_integer() |> Integer.to_string(16)

    args = [
      "-I",
      script(),
      exe(),
      id,
      Base.encode16(payload),
      "--ic-channel",
      "#{type}:#{name}",
      "--table",
      table()
    ]

    with {out, 0} <- System.cmd(python(), args, stderr_to_stdout: false),
         line when is_binary(line) <- out |> String.split("\n", trim: true) |> List.last(),
         {:ok, %{} = result} <- Jason.decode(line) do
      {:ok, result}
    else
      {out, status} when is_integer(status) -> {:error, "oracle exited with #{status}: #{out}"}
      other -> {:error, inspect(other)}
    end
  end

  @doc "The name the client's message table gives a message id, e.g. \"ServerICCommChannelJoin\"."
  def message_name(opcode) when is_atom(opcode) do
    id = Opcode.to_integer(opcode)

    table()
    |> File.stream!()
    |> Enum.find_value(fn line ->
      with [hex, _dec, name | _] <- String.split(line, ","),
           {^id, ""} <- Integer.parse(String.trim_leading(hex, "0x"), 16) do
        name
      else
        _ -> nil
      end
    end)
  end

  @doc "Serialize a Writable packet struct to payload bytes the way handlers do."
  def encode(module, packet) do
    # Exactly what handlers do (no explicit flush), so encoding bugs show up here.
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp exe,
    do:
      System.get_env(
        "WILDSTAR_CLIENT_EXE",
        Path.join(data_home(), "client/Client64/WildStar64.exe")
      )

  defp dir, do: System.get_env("WILDSTAR_ORACLE_DIR", Path.join(data_home(), "re/ghidra"))

  defp data_home do
    base =
      case System.get_env("XDG_DATA_HOME") do
        dir when is_binary(dir) and dir != "" -> dir
        _ -> Path.expand("~/.local/share")
      end

    Path.join(base, "bezgelor")
  end

  @doc false
  def python, do: Path.join(dir(), "venv/bin/python")
  @doc false
  def script, do: Path.expand("../../../../tools/community/oracle/oracle.py", __DIR__)
  @doc false
  def table, do: Path.join(dir(), "message_table.csv")
  @doc false
  def exe_path, do: exe()
end

defmodule BezgelorProtocol.ClientOracle.Pool do
  @moduledoc false
  # A few long-lived `oracle.py --batch` workers per test run. Started on first
  # use; requests are spread round-robin; each worker answers one line per
  # request, in order.

  alias BezgelorProtocol.ClientOracle

  @call_timeout 120_000

  def unpack(id_hex, payload_hex) do
    workers = workers()
    n = :atomics.add_get(counter(), 1, 1)
    worker = elem(workers, rem(n, tuple_size(workers)))
    GenServer.call(worker, {:unpack, id_hex, payload_hex}, @call_timeout)
  catch
    :exit, reason -> {:error, "oracle worker exited: #{inspect(reason)}"}
  end

  defp workers do
    case :persistent_term.get({__MODULE__, :workers}, nil) do
      nil -> start()
      workers -> workers
    end
  end

  defp counter, do: :persistent_term.get({__MODULE__, :counter})

  # Serialised so concurrent first callers start one pool.
  defp start do
    :global.trans({__MODULE__, self()}, fn ->
      case :persistent_term.get({__MODULE__, :workers}, nil) do
        nil ->
          size = String.to_integer(System.get_env("ORACLE_WORKERS", "1"))

          workers =
            for _ <- 1..size do
              {:ok, pid} = GenServer.start(__MODULE__.Worker, [])
              pid
            end
            |> List.to_tuple()

          :persistent_term.put({__MODULE__, :counter}, :atomics.new(1, []))
          :persistent_term.put({__MODULE__, :workers}, workers)
          workers

        workers ->
          workers
      end
    end)
  end

  defmodule Worker do
    @moduledoc false
    use GenServer

    @still_ms 2_000

    @impl true
    def init(_) do
      Process.flag(:trap_exit, true)
      {:ok, %{port: open()}}
    end

    @impl true
    def handle_call({:unpack, id, hex}, _from, %{port: port} = state) do
      asked = System.monotonic_time(:millisecond)
      true = Port.command(port, [id, " ", hex, "\n"])
      answer = read_line(port, [])
      stood_still(System.monotonic_time(:millisecond) - asked, id)

      case answer do
        {:ok, line} ->
          {:reply, decode(line), state}

        {:error, reason} ->
          {:reply, {:error, reason}, %{state | port: open()}}
      end
    end

    # An answer takes some 10 ms. When the machine gives the checker no memory for a while, it stands still for
    # seconds, and a test that waits for a packet meanwhile fails although the server sent it: say so in the output.
    defp stood_still(ms, id) when ms >= @still_ms,
      do:
        IO.puts(
          "\nThe packet checker stood still for #{ms} ms at message 0x#{id} (#{DateTime.utc_now()}): " <>
            "a test that waited for a packet then may have failed for that alone."
        )

    defp stood_still(_ms, _id), do: :ok

    @impl true
    def handle_info({:EXIT, _port, _reason}, state), do: {:noreply, state}
    def handle_info(_msg, state), do: {:noreply, state}

    defp open do
      Port.open({:spawn_executable, ClientOracle.python()}, [
        :binary,
        :exit_status,
        {:line, 1_048_576},
        args: [
          "-I",
          ClientOracle.script(),
          ClientOracle.exe_path(),
          "--batch",
          "--table",
          ClientOracle.table()
        ]
      ])
    end

    defp read_line(port, acc) do
      receive do
        {^port, {:data, {:eol, chunk}}} -> {:ok, IO.iodata_to_binary(Enum.reverse([chunk | acc]))}
        {^port, {:data, {:noeol, chunk}}} -> read_line(port, [chunk | acc])
        {^port, {:exit_status, status}} -> {:error, "oracle exited with status #{status}"}
      after
        60_000 -> {:error, "oracle timeout"}
      end
    end

    # Lines that aren't JSON (a warning on start-up) are skipped by the caller's retry.
    defp decode(line) do
      case Jason.decode(line) do
        {:ok, map} when is_map(map) -> {:ok, map}
        _ -> {:error, "oracle said: " <> String.slice(line, 0, 300)}
      end
    end
  end
end
