defmodule BezgelorProtocol.Handler.ClientNoticeHandler do
  @moduledoc """
  Client messages that report something the client did on its own and wait for no reply.
  The handler reads nothing and sends nothing; it exists so the message is a known one
  and leaves the admin "Client messages without a handler" list.

  Evidence, per message (WildStar64.exe, NexusForever and the client's Lua API notes in
  `docs/community/lua-api`):

    * `ClientCinematicCameraSubjectPosVel` (0x071D), `...Spline` (0x071E) and `...Unit`
      (0x071F): the client's cinematic camera reports the subject it follows. NexusForever
      declares the three messages and has no handler for any; no server message answers.
    * `ClientCinematicWhiteOutFinished` (0x0721): the client's screen fade started by
      `ServerCinematicWhiteOut` has finished (no payload). NexusForever sends that fade in
      five cinematics and has no handler for this message; no script of ours waits for it.
    * `ClientFortuneNotifyStorefront` (0x03D3): the player opened Madame Fay's Fortunes
      (`GameLib.OpenFortunes`, zero bytes). It is for the storefront service. The message sent
      with it, `ClientFortuneNotifyGame` (0x0793), does wait for an answer: see
      `BezgelorWorld.Handler.FortuneHandler`.
    * `State2` (0x0001): the network layer's pong. The client's frame reader takes a bare
      0x0000 or 0x0001 before any game message, and the pong answers a ping. The server
      sends no pings, so a pong is unsolicited and there is nothing to match it to.
  """

  @behaviour BezgelorProtocol.Handler

  @impl true
  def handle(_payload, state), do: {:ok, state}
end
