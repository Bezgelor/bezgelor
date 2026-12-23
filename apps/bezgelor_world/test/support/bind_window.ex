defmodule BezgelorWorld.BindWindow do
  @moduledoc """
  Test helper: a Transmat Terminal's Yes/No window as the client works it. A press sends
  ClientCastBindPointSpell; the window opens on the ServerSpellStart of Spell4 8566 and answers
  with ClientSpellClientSideInteraction: 3 as it starts, then 1 (Yes) or 0 (No, or the window's
  close button).
  """

  import ExUnit.Assertions

  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.TestClient

  @spell 8_566
  # The spell's Spell4Base id (7573) plus one, as the client sends it.
  @base_plus_one 7_574

  @doc "Right-click the terminal, wait for its window and answer Yes."
  def bind(client, terminal, client_cast_id \\ 7) do
    {client, cast_id} = client |> press(terminal, client_cast_id) |> window(terminal)
    client |> answer(cast_id, 3) |> answer(cast_id, 1)
  end

  @doc "Right-click the terminal."
  def press(client, terminal, client_cast_id \\ 7) do
    TestClient.send_packet(
      client,
      :client_cast_bind_point_spell,
      <<client_cast_id::little-32, terminal::little-32>>
    )
  end

  @doc "Wait for the window that asks about `terminal`; returns the client and the server's cast id."
  def window(client, terminal) do
    {client, start} = TestClient.expect(client, :server_spell_start)

    case question(start) do
      nil ->
        window(client, terminal)

      cast_id ->
        assert primary_target(start) == terminal
        {client, cast_id}
    end
  end

  @doc "Did any of `packets` open a terminal's window?"
  def asked?(packets),
    do:
      Enum.any?(packets, fn {op, data} -> op == :server_spell_start and question(data) != nil end)

  @doc "Answer the window of cast `cast_id` (3 started, 1 Yes, 0 No or closed, 2 cancelled)."
  def answer(client, cast_id, response) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(cast_id, 32)
      |> PacketWriter.write_bits(response, 3)
      |> PacketWriter.write_bits(@base_plus_one, 32)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_spell_client_side_interaction, payload)
  end

  @doc "Wait until the server has ended the cast `cast_id` (ServerSpellInterrupted1)."
  def ended(client, cast_id) do
    {client, <<id::little-32, _::binary>>} = TestClient.expect(client, :server_spell_interrupted1)
    if id == cast_id, do: client, else: ended(client, cast_id)
  end

  # The cast id of a ServerSpellStart of the bind spell, else nil.
  defp question(data) do
    case fields(data) do
      %{spell4_id: @spell, cast_id: cast_id} -> cast_id
      _ -> nil
    end
  end

  defp primary_target(data), do: fields(data).primary_target

  # ServerSpellStart: cast id 32, spell, root and parent 18 bits each, caster 32, 16 unused,
  # primary target 32; least significant bit first.
  defp fields(data) do
    bits = :binary.decode_unsigned(data, :little)

    %{
      cast_id: field(bits, 0, 32),
      spell4_id: field(bits, 32, 18),
      primary_target: field(bits, 32 + 3 * 18 + 32 + 16, 32)
    }
  end

  defp field(bits, at, size),
    do: bits |> Bitwise.bsr(at) |> Bitwise.band(Bitwise.bsl(1, size) - 1)
end
