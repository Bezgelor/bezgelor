defmodule BezgelorProtocol.Handler.WrappedMessageTest do
  @moduledoc """
  A message inside a wrapper (ClientEncrypted, ClientPacked, ClientPackedWorld) is treated as the same message
  without one: it counts against its family's rate, and a refused ClientHelloRealm ends the connection. Any other
  message a handler refuses leaves the connection open.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data
  @moduletag :capture_log

  alias BezgelorCrypto.PacketCrypt
  alias BezgelorProtocol.Handler.{EncryptedHandler, PackedHandler, PackedWorldHandler}
  alias BezgelorProtocol.{Opcode, PacketRegistry, PacketWriter, RateLimit}

  # A client opcode no protocol handler uses.
  @other :client_housing_residence_privacy_level
  # A message of another family than the one an unknown message is in.
  @chat :client_chat

  defmodule Refusing do
    @behaviour BezgelorProtocol.Handler
    @impl true
    def handle(_payload, _state), do: {:error, :refused}
  end

  defmodule Accepting do
    @behaviour BezgelorProtocol.Handler
    @impl true
    def handle(_payload, state), do: {:ok, state}
  end

  setup do
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)

    on_exit(fn ->
      PacketRegistry.unregister(@other)

      if previous,
        do: Application.put_env(:bezgelor_protocol, :trust_checks, previous),
        else: Application.delete_env(:bezgelor_protocol, :trust_checks)
    end)
  end

  defp cipher, do: PacketCrypt.new(PacketCrypt.key_from_auth_build())
  defp state, do: %{connection_type: :world, session_data: %{}, encryption: cipher()}
  defp message(opcode, payload), do: <<Opcode.to_integer(opcode)::little-16, payload::binary>>

  defp wrap(EncryptedHandler, inner) do
    {:ok, encrypted} = PacketCrypt.encrypt(cipher(), inner)
    <<byte_size(encrypted) + 4::little-32, encrypted::binary>>
  end

  defp wrap(PackedHandler, inner), do: <<byte_size(inner) + 4::little-32, inner::binary>>

  defp wrap(PackedWorldHandler, inner) do
    PacketWriter.new()
    |> PacketWriter.write_bits(11, 5)
    |> PacketWriter.flush_bits()
    |> PacketWriter.write_uint32(byte_size(inner) + 4)
    |> PacketWriter.write_bytes(inner)
    |> PacketWriter.to_binary()
  end

  for {opcode, wrapper} <- [
        client_encrypted: EncryptedHandler,
        client_packed: PackedHandler,
        client_packed_world: PackedWorldHandler
      ] do
    test "#{inspect(wrapper)}: a ClientHelloRealm that is refused is handed on as an error" do
      # Too short to be read, so no database is asked.
      payload = wrap(unquote(wrapper), message(:client_hello_realm, <<1>>))
      assert {:error, {:sign_in_refused, _}} = unquote(wrapper).handle(payload, state())
    end

    test "#{inspect(wrapper)}: another refused message leaves the connection open" do
      :ok = PacketRegistry.register(@other, Refusing)
      payload = wrap(unquote(wrapper), message(@other, <<1>>))
      assert {:ok, _state} = unquote(wrapper).handle(payload, state())
    end

    test "#{inspect(wrapper)}: the message inside counts in its own family, the wrapper in none" do
      Application.put_env(:bezgelor_protocol, :trust_checks, rate_limit: [mode: :reject])
      assert RateLimit.family(@chat) == :chat
      handler = PacketRegistry.lookup(@chat)
      on_exit(fn -> if handler, do: PacketRegistry.register(@chat, handler), else: PacketRegistry.unregister(@chat) end)
      :ok = PacketRegistry.register(@chat, Accepting)
      payload = wrap(unquote(wrapper), message(@chat, <<1>>))

      {:ok, once} = RateLimit.dispatch(state(), unquote(opcode), payload, unquote(wrapper))
      assert Map.keys(once.session_data.rate_limit) == [:chat]
    end

    test "#{inspect(wrapper)}: messages that end in an error are counted, and too many end the connection" do
      Application.put_env(:bezgelor_protocol, :trust_checks, rate_limit: [mode: :reject])
      :ok = PacketRegistry.register(@other, Refusing)
      payload = wrap(unquote(wrapper), message(@other, <<1>>))

      Enum.reduce(1..1_000, state(), fn _, state ->
        {:ok, state} = RateLimit.dispatch(state, unquote(opcode), payload, unquote(wrapper))
        state
      end)

      assert_received {:disconnect, :packet_flood}
    end
  end

  test "a refused ClientHelloRealm inside two wrappers is handed on through both" do
    inner = message(:client_packed_world, wrap(PackedWorldHandler, message(:client_hello_realm, <<1>>)))
    assert {:error, {:sign_in_refused, _}} = EncryptedHandler.handle(wrap(EncryptedHandler, inner), state())
  end

  test "a refused message inside two wrappers is counted once" do
    :ok = PacketRegistry.register(@other, Refusing)
    inner = message(:client_packed_world, wrap(PackedWorldHandler, message(@other, <<1>>)))

    assert {:ok, %{session_data: %{rate_limit: limits}}} =
             EncryptedHandler.handle(wrap(EncryptedHandler, inner), state())

    assert Map.keys(limits) == [:other]
    assert limits.other.tokens == 99
  end

  test "a message nobody handles is not counted, inside a wrapper or two" do
    :ok = PacketRegistry.unregister(@other)
    message = message(@other, <<1>>)
    inner = message(:client_packed_world, wrap(PackedWorldHandler, message))
    for payload <- [wrap(EncryptedHandler, message), wrap(EncryptedHandler, inner)] do
      assert {:ok, %{session_data: session}} = EncryptedHandler.handle(payload, state())
      assert session == %{}
    end
  end

  defmodule NewKey do
    @behaviour BezgelorProtocol.Handler
    @impl true
    def handle(_payload, state), do: {:ok, %{state | encryption: :new_key}}
  end

  test "what a handler changes in the connection comes back through two wrappers" do
    :ok = PacketRegistry.register(@other, NewKey)
    inner = message(:client_packed_world, wrap(PackedWorldHandler, message(@other, <<1>>)))
    assert {:ok, %{encryption: :new_key}} = EncryptedHandler.handle(wrap(EncryptedHandler, inner), state())
  end
end
