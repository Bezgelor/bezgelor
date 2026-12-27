defmodule BezgelorProtocol.Handler.WrapperLengthTest do
  @moduledoc """
  The three wrapper messages (ClientEncrypted, ClientPacked, ClientPackedWorld) carry a length the
  client writes: a uint32 that counts itself and the message inside. A length that describes no
  message (under 4, or more bytes than the wrapper holds) and a wrapper cut short are refused like
  any other message that does not parse: the handler logs it, it counts once against the rate of
  the other messages, and the connection goes on. It must not raise, which would end the connection
  process with a crash report.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  use ExUnitProperties

  import ExUnit.CaptureLog

  alias BezgelorCrypto.PacketCrypt
  alias BezgelorProtocol.Handler.{EncryptedHandler, PackedHandler, PackedWorldHandler}

  # ClientPackedWorld has 5 bits before its length, which starts at the next whole byte.
  @handlers [
    {EncryptedHandler, :length_first},
    {PackedHandler, :length_first},
    {PackedWorldHandler, :after_five_bits}
  ]

  defp state do
    %{
      connection_type: :world,
      session_data: %{},
      encryption: PacketCrypt.new(PacketCrypt.key_from_auth_build())
    }
  end

  # The wrapper on the wire, with `rest` in place of its length and data.
  defp wire(:length_first, rest), do: rest
  defp wire(:after_five_bits, rest), do: <<11, rest::binary>>

  # The connection goes on, and one of the 100 messages of a burst is used.
  defp counted_once?({:ok, %{session_data: %{rate_limit: %{other: %{tokens: tokens}} = limits}}}),
    do: tokens == 99 and map_size(limits) == 1

  defp counted_once?(_result), do: false

  defp refused(handler, payload) do
    {result, log} = with_log(fn -> handler.handle(payload, state()) end)

    assert counted_once?(result),
           "#{inspect(handler)} answered #{inspect(result)} to #{inspect(payload)}"

    assert log =~ "failed to process",
           "#{inspect(handler)} did not report #{inspect(payload)}: #{inspect(log)}"
  end

  for {handler, layout} <- @handlers do
    name = handler |> Module.split() |> List.last()

    describe name do
      test "a length under 4, less than the length field itself, is refused" do
        for length <- 0..3 do
          refused(unquote(handler), wire(unquote(layout), <<length::little-32>>))

          refused(
            unquote(handler),
            wire(unquote(layout), <<length::little-32, 0x8F, 0x07, 1, 2, 3, 4>>)
          )
        end
      end

      test "a wrapper too short to hold its length is refused" do
        for rest <- [<<>>, <<8>>, <<8, 0>>, <<8, 0, 0>>] do
          refused(unquote(handler), wire(unquote(layout), rest))
        end

        refused(unquote(handler), <<>>)
      end

      test "a length that promises more bytes than the wrapper holds is refused" do
        refused(unquote(handler), wire(unquote(layout), <<12::little-32, 0x8F, 0x07>>))

        refused(
          unquote(handler),
          wire(unquote(layout), <<0xFFFFFFFF::little-32, 0x8F, 0x07, 0, 0>>)
        )
      end

      property "no length that does not fit the bytes after it raises" do
        check all(
                data <- binary(max_length: 64),
                length <- one_of([integer(0..3), integer((byte_size(data) + 5)..0xFFFFFFFF)])
              ) do
          payload = wire(unquote(layout), <<length::little-32, data::binary>>)

          {result, _log} = with_log(fn -> unquote(handler).handle(payload, state()) end)
          assert counted_once?(result)
        end
      end
    end
  end
end
