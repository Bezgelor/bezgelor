defmodule BezgelorProtocol.ArrivalVoice do
  @moduledoc """
  The voice line of an arrival: after a wake at a Holo-Crypt (ServerHoloCryptVoice) and after a Transmat
  Recall that changes the world (ServerTransmatRecallVoice). Both messages are empty: the client has the
  lines and picks one.

  The client plays the line at once, and only when it has the player's own unit. So it goes behind
  ServerPlayerEnteredWorld (`entered/1`): the unit is there, and that message is what lets the client end
  its loading screen.

  The connection notes the line when the teleport has started (`started/2`), so a refused one has none. A line
  belongs to its own arrival: a player who is sent back because the destination would not take them in hears
  nothing. No other teleport has a line, nor has Wake Here, which moves nobody.

  A Recall within the world the player is in has none either. The client covers that move with a loading
  screen of its own (ServerLoadingScreen, `BezgelorProtocol.Teleport`), sends nothing when it ends, and whether
  a line is heard behind it is not known.

  In recordings of the live game the line of a chosen wake at a Holo-Crypt starts as the player's health
  returns; that is read from picture and sound, not from a packet log. When the live game sent the message for
  a Recall is not known, and its moment here is our reading (docs/research/2026-10-14-death-and-flavour.md).
  """

  alias BezgelorProtocol.Packets.World.{ServerHoloCryptVoice, ServerTransmatRecallVoice}

  @voices %{
    holocrypt: ServerHoloCryptVoice.opcode(),
    recall: ServerTransmatRecallVoice.opcode()
  }

  @doc "A teleport to `location` has started: the line its arrival will have, if it has one."
  @spec started(map(), map()) :: map()
  def started(session, location) do
    case {session, Map.fetch(@voices, location[:source])} do
      {%{pending_teleport: %{}, map_entry_ref: ref}, {:ok, opcode}} when is_reference(ref) ->
        Map.put(session, :arrival_voice, {opcode, ref})

      _ ->
        Map.delete(session, :arrival_voice)
    end
  end

  @doc "The player is in the world: the line to send, once, and the session without it."
  @spec entered(map()) :: {[{atom(), binary()}], map()}
  def entered(session) do
    {voice, session} = Map.pop(session, :arrival_voice)

    case {voice, session} do
      {{opcode, ref}, %{map_entry_ref: ref}} -> {[{opcode, <<>>}], session}
      _ -> {[], session}
    end
  end
end
