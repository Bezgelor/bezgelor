defmodule BezgelorProtocol.ArrivalVoiceTest do
  @moduledoc "Which arrival has a voice line, and that it goes to the client once."
  use ExUnit.Case, async: true

  alias BezgelorProtocol.{ArrivalVoice, Opcode}

  @moduletag :no_client_data

  # A world change under way, as `BezgelorProtocol.Teleport` leaves the session.
  defp loading, do: %{pending_teleport: %{}, map_entry_ref: make_ref()}
  defp loaded(session), do: Map.delete(session, :pending_teleport)

  test "the messages are the client's 0x010D and 0x00B7" do
    assert Opcode.to_integer(:server_holo_crypt_voice) == 0x010D
    assert Opcode.to_integer(:server_transmat_recall_voice) == 0x00B7
  end

  test "a world change: the line goes with the world entry, once" do
    for {source, opcode} <- [
          holocrypt: :server_holo_crypt_voice,
          recall: :server_transmat_recall_voice
        ] do
      session = ArrivalVoice.started(loading(), %{source: source})
      assert {[{^opcode, <<>>}], session} = session |> loaded() |> ArrivalVoice.entered()
      assert {[], ^session} = ArrivalVoice.entered(session)
    end
  end

  test "another map entry than the one it was for has no line, nor has the one after it" do
    session = ArrivalVoice.started(loading(), %{source: :holocrypt})
    sent_back = Map.put(session, :map_entry_ref, make_ref())
    assert {[], session} = ArrivalVoice.entered(sent_back)
    assert {[], _} = ArrivalVoice.entered(session)
  end

  test "a move within the world has no line" do
    session = %{map_entry_ref: make_ref()}
    assert ArrivalVoice.started(session, %{source: :recall}) == session
  end

  test "no other teleport has a line, and it takes away one that was left" do
    left = Map.put(loading(), :arrival_voice, {:server_transmat_recall_voice, make_ref()})
    sources = ~w(gm instance objective portal script spell stuck taxi teleporter)a

    for location <- [%{}, %{source: nil}] ++ Enum.map(sources, &%{source: &1}),
        session <- [left, loaded(left)] do
      refute Map.has_key?(ArrivalVoice.started(session, location), :arrival_voice)
    end
  end
end
