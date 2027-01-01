defmodule BezgelorBots.Test.Program do
  @moduledoc """
  A bot program for the tests: a WebSocket client (RFC 6455, text frames only) in the test's own process. It keeps
  what it was sent, so a test can wait for a message and look back at the others. A message that does not fit the
  published schema fails the test (`BezgelorBots.Test.Schema`).
  """

  import Bitwise

  defstruct [:socket, buffer: "", inbox: [], closed: nil]

  def connect(port, headers \\ []) do
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false, nodelay: true])
    key = Base.encode64(:crypto.strong_rand_bytes(16))

    lines = [
      "GET /botlink HTTP/1.1",
      "host: localhost",
      "upgrade: websocket",
      "connection: Upgrade",
      "sec-websocket-version: 13",
      "sec-websocket-key: #{key}" | headers
    ]

    :ok = :gen_tcp.send(socket, Enum.join(lines, "\r\n") <> "\r\n\r\n")
    {status, rest} = response(socket, "")
    if status == 101, do: {:ok, %__MODULE__{socket: socket, buffer: rest}}, else: {:error, status}
  end

  defp response(socket, got) do
    case String.split(got, "\r\n\r\n", parts: 2) do
      ["HTTP/1.1 " <> <<status::binary-3, _::binary>>, rest] ->
        {String.to_integer(status), rest}

      _ ->
        {:ok, data} = :gen_tcp.recv(socket, 0, 5_000)
        response(socket, got <> data)
    end
  end

  def tell(program, message) when is_map(message), do: tell(program, Jason.encode!(message))

  def tell(program, text) when is_binary(text) do
    size = byte_size(text)
    length = if size < 126, do: <<1::1, size::7>>, else: <<1::1, 126::7, size::16>>
    # A mask of zeros is a mask.
    :gen_tcp.send(program.socket, [<<0x81>>, length, <<0::32>>, text])
    program
  end

  @doc "Wait for a message of `op` (and for which `fun` holds): `{program, message}`."
  def hear(program, op, fun \\ fn _ -> true end, ms \\ 15_000) do
    until = System.monotonic_time(:millisecond) + ms
    wait(program, &(&1["op"] == op and fun.(&1)), until, op)
  end

  defp wait(program, match, until, what) do
    case Enum.split_while(program.inbox, &(not match.(&1))) do
      {before, [found | rest]} ->
        {%{program | inbox: before ++ rest}, found}

      {_, []} ->
        left = until - System.monotonic_time(:millisecond)

        cond do
          left <= 0 ->
            raise "no #{what} in time; got #{inspect(Enum.take(program.inbox, -15), limit: 60)}"

          program.closed ->
            raise "closed (#{inspect(program.closed)}) before #{what}; got #{inspect(program.inbox, limit: 60)}"

          true ->
            program |> receive_some(left) |> wait(match, until, what)
        end
    end
  end

  @doc "Wait for a percept: `{program, percept}`."
  def see(program, fun, ms \\ 15_000) do
    {program, message} = hear(program, "see", fn m -> Enum.any?(m["ev"], fun) end, ms)
    {program, Enum.find(message["ev"], fun)}
  end

  @doc "Everything that arrives within `ms`."
  def listen(program, ms) do
    until = System.monotonic_time(:millisecond) + ms
    listen_until(program, until)
  end

  defp listen_until(program, until) do
    left = until - System.monotonic_time(:millisecond)

    if left <= 0 or program.closed,
      do: program,
      else: program |> receive_some(left) |> listen_until(until)
  end

  @doc "Wait for the server to close: `{program, reason}`."
  def closed(program, ms \\ 5_000) do
    until = System.monotonic_time(:millisecond) + ms
    program = listen_until(program, until)
    {program, program.closed}
  end

  def close(program), do: :gen_tcp.close(program.socket)

  defp receive_some(program, ms) do
    case :gen_tcp.recv(program.socket, 0, max(ms, 1)) do
      {:ok, data} -> frames(%{program | buffer: program.buffer <> data})
      {:error, :timeout} -> program
      {:error, reason} -> %{program | closed: program.closed || reason}
    end
  end

  defp frames(%{buffer: <<_fin::4, opcode::4, 0::1, length::7, rest::binary>>} = program) do
    {size, rest} =
      case {length, rest} do
        {126, <<size::16, rest::binary>>} -> {size, rest}
        {127, <<size::64, rest::binary>>} -> {size, rest}
        {length, _} when length > 125 -> {:more, rest}
        {length, rest} -> {length, rest}
      end

    case rest do
      <<payload::binary-size(^size), rest::binary>> when is_integer(size) ->
        frame(opcode, payload, %{program | buffer: rest})

      _ ->
        program
    end
  end

  defp frames(program), do: program

  defp frame(1, text, program) do
    message = text |> Jason.decode!() |> BezgelorBots.Test.Schema.server!()
    frames(%{program | inbox: program.inbox ++ [message]})
  end

  defp frame(8, <<_code::16, reason::binary>>, program), do: %{program | closed: reason}
  defp frame(8, _, program), do: %{program | closed: ""}

  defp frame(9, payload, program) do
    :gen_tcp.send(program.socket, [<<0x8A, 1 <<< 7 ||| byte_size(payload), 0::32>>, payload])
    frames(program)
  end

  defp frame(_, _, program), do: frames(program)
end
