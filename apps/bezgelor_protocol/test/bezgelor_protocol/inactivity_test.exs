defmodule BezgelorProtocol.InactivityTest do
  @moduledoc """
  A player in the world who does nothing is told, and then logged out with the client's own reason
  (`BezgelorProtocol.Inactivity`). The times here are fractions of a second.
  """
  use ExUnit.Case
  @moduletag :no_client_data
  @moduletag :capture_log

  alias BezgelorCrypto.PacketCrypt

  alias BezgelorProtocol.{
    Connection,
    ConnectionLimits,
    Framing,
    Inactivity,
    PacketWriter,
    RateLimit,
    TcpListener
  }

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerForceKick

  @listener :test_inactivity
  @warning_ms 400
  @logout_ms 800

  defmodule Quiet do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler
    @impl true
    def handle(_payload, state), do: {:ok, state}
  end

  setup do
    saved = Application.get_env(:bezgelor_protocol, :connection_limits)

    on_exit(fn ->
      if saved,
        do: Application.put_env(:bezgelor_protocol, :connection_limits, saved),
        else: Application.delete_env(:bezgelor_protocol, :connection_limits)
    end)

    Application.put_env(:bezgelor_protocol, :connection_limits,
      game: [
        auth_deadline_ms: 60_000,
        inactivity_warning_ms: @warning_ms,
        inactivity_logout_ms: @logout_ms
      ]
    )
  end

  defp never, do: flunk("the queue was asked about")
  defp waited(ms), do: Process.sleep(ms + 5)

  test "the times are 25 and 30 minutes" do
    Application.delete_env(:bezgelor_protocol, :connection_limits)
    assert ConnectionLimits.get(:game, :inactivity_warning_ms) == 25 * 60_000
    assert ConnectionLimits.get(:game, :inactivity_logout_ms) == 30 * 60_000

    assert Inactivity.line(25 * 60_000, 5 * 60_000) ==
             "You have been inactive for 25 minutes. You will be logged out in 5 minutes."
  end

  describe "check/2" do
    test "waits, warns once, and logs out with the last message that counted" do
      Inactivity.note(:client_cast_spell)
      assert {:wait, ms} = Inactivity.check(true, &never/0)
      assert ms in (@warning_ms - 50)..@warning_ms

      waited(@warning_ms)

      assert {:warn, "You have been inactive for " <> _, 400} =
               Inactivity.check(true, fn -> false end)

      assert {:wait, _} = Inactivity.check(true, fn -> false end)

      waited(@logout_ms - @warning_ms)
      assert {:logout, idle, :client_cast_spell} = Inactivity.check(true, fn -> false end)
      assert idle >= @logout_ms
    end

    test "the logout never comes sooner after the warning than announced, however late the warning was" do
      Inactivity.note(:client_cast_spell)
      waited(@logout_ms + 100)
      assert {:warn, _, 400} = Inactivity.check(true, fn -> false end)
      assert {:wait, _} = Inactivity.check(true, fn -> false end)
    end

    test "a message after the warning starts everything anew, with a new warning" do
      Inactivity.note(:client_cast_spell)
      waited(@warning_ms)
      assert {:warn, _, _} = Inactivity.check(true, fn -> false end)

      waited(20)
      Inactivity.note(:client_entity_command)
      assert {:wait, ms} = Inactivity.check(true, fn -> false end)
      assert ms > @warning_ms - 100

      waited(@warning_ms)
      assert {:warn, _, _} = Inactivity.check(true, fn -> false end)
    end

    test "what the client sends by itself counts for nothing, nor does a wrapper" do
      Inactivity.note(:client_cast_spell)
      waited(@warning_ms)

      for opcode <- [
            :client_statistics_watchdog,
            :client_statistics_connection,
            :client_statistics_gfx,
            :client_statistics_framerate,
            :client_pregame_keep_alive,
            :client_friendship_set_auto_response_message,
            :client_friendship_account_personal_presence_change,
            :client_encrypted,
            :client_packed,
            :client_packed_world
          ],
          do: Inactivity.note(opcode)

      assert {:warn, _, _} = Inactivity.check(true, fn -> false end)
    end

    test "a queue protects for as long as it lasts, and the whole time runs again after it" do
      Inactivity.note(:client_cast_spell)

      for _ <- 1..3 do
        waited(@warning_ms)
        assert {:wait, @warning_ms} = Inactivity.check(true, fn -> true end)
      end

      assert {:wait, _} = Inactivity.check(true, &never/0)
      waited(@warning_ms)
      assert {:warn, _, _} = Inactivity.check(true, fn -> false end)
    end

    test "the character screens and loading don't count" do
      Inactivity.note(:client_cast_spell)
      waited(@logout_ms)
      assert {:wait, @warning_ms} = Inactivity.check(false, &never/0)
      assert {:wait, _} = Inactivity.check(true, &never/0)
    end
  end

  test "every message given to a handler is told, by its own name" do
    assert {:ok, _} = RateLimit.dispatch(%{session_data: %{}}, :client_dash, <<>>, Quiet)
    waited(@warning_ms)
    assert {:warn, _, _} = Inactivity.check(true, fn -> false end)
    waited(@logout_ms - @warning_ms)
    assert {:logout, _, :client_dash} = Inactivity.check(true, fn -> false end)
  end

  describe "a connection" do
    test "of a player in the world is told, then ended with the reason the client has a text for" do
      ctx = connect(:world)
      in_world(ctx, true)

      assert {[{:server_chat, line}], rest} = recv_world(ctx.socket, ctx.crypt, ctx.buffer, 1)

      assert line ==
               packet(
                 ServerChat.system(
                   "You have been inactive for 1 minute. You will be logged out in 1 minute."
                 )
               )

      assert {[{:server_force_kick, <<reason>>}], _} = recv_world(ctx.socket, ctx.crypt, rest, 1)
      assert reason == ServerForceKick.reason(:inactivity)
      assert {:error, :closed} = :gen_tcp.recv(ctx.socket, 0, 5_000)
    end

    test "at the character screens stays open" do
      ctx = connect(:world)
      in_world(ctx, false)
      assert {:error, :timeout} = :gen_tcp.recv(ctx.socket, 0, 2 * @logout_ms)
    end

    test "to the realm list stays open" do
      ctx = connect(:auth)
      in_world(ctx, true)
      assert {:error, :timeout} = :gen_tcp.recv(ctx.socket, 0, 2 * @logout_ms)
    end
  end

  defp connect(type) do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: Connection,
        name: @listener,
        handler_opts: [connection_type: type]
      )

    on_exit(fn -> TcpListener.stop(@listener) end)

    {:ok, socket} =
      :gen_tcp.connect(~c"localhost", TcpListener.get_port(@listener), [:binary, active: false])

    crypt = PacketCrypt.new(PacketCrypt.key_from_auth_build())
    {:ok, hello} = :gen_tcp.recv(socket, 0, 5_000)

    if type == :world do
      {[{:server_hello, _}], buffer} = read(crypt, hello, [])
      %{socket: socket, crypt: crypt, buffer: buffer}
    else
      %{socket: socket, crypt: crypt, buffer: <<>>}
    end
  end

  defp in_world(_ctx, there?) do
    [pid] = :ranch.procs(@listener, :connections)
    ref = make_ref()

    send(
      pid,
      {:run, self(), ref,
       fn state ->
         {:ok, [],
          %{
            state
            | session_data: Map.merge(state.session_data, %{account_id: 1, in_world: there?})
          }}
       end}
    )

    assert_receive {^ref, :ok}, 1_000
  end

  defp packet(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  # `count` server messages from inside ServerRealmEncrypted, and what follows them.
  defp recv_world(socket, crypt, buffer, count) do
    case read(crypt, buffer, []) do
      {messages, rest} when length(messages) >= count ->
        {messages, rest}

      {[], rest} ->
        {:ok, data} = :gen_tcp.recv(socket, 0, 5_000)
        recv_world(socket, crypt, rest <> data, count)
    end
  end

  # One message at a time: two may arrive together.
  defp read(crypt, buffer, []) do
    case Framing.parse_packets(buffer) do
      {:ok, [{_, payload} | later], rest} ->
        <<_size::little-32, encrypted::binary>> = payload
        {:ok, <<inner::little-16, body::binary>>} = PacketCrypt.decrypt(crypt, encrypted)
        {:ok, name} = BezgelorProtocol.Opcode.from_integer(inner)

        {[{name, body}],
         IO.iodata_to_binary([
           Enum.map(later, fn {op, p} -> Framing.frame_packet(op, p) end),
           rest
         ])}

      {:ok, [], rest} ->
        {[], rest}
    end
  end
end
