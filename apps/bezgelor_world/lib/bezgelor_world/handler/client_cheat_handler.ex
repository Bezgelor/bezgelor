defmodule BezgelorWorld.Handler.ClientCheatHandler do
  @moduledoc """
  ClientCheat: the client's own `/c` (and `/cc`) slash command. Typing
  `/c teleport transmat Thayd` in the chat box sends ClientCheat with
  `"teleport transmat Thayd"`; this runs it exactly like the chat line
  `!teleport transmat Thayd` (`BezgelorWorld.Handler.ClientChatHandler.run_command/3`),
  with the same permissions and the same System-channel replies.

  Why `/c`: the stock chat box sends nothing for a slash command it does not
  know (ChatLog.lua `OnChatInputReturn` prints "Unknown command" when
  `SplitInput` reports `bValidCommand` false), and the client's only built-in
  command that carries free text to the server is `/c` (registered with `/cc`
  on entering the world, `FUN_14053b4a0`; handler `FUN_14063fb10` sends
  ClientCheat). `/` opens the chat box from the game, unlike `!`. NexusForever
  handles ClientCheat the same way, through its command manager.
  Research: `docs/research/2026-10-14-slash-commands.md`.

  A leading `!` or `/` inside the text is dropped, so `/c !stuck` also works.
  `/c` on its own lists the player commands.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.Chat.{ClientCheat, ServerChat}
  alias BezgelorWorld.Handler.ClientChatHandler
  alias BezgelorWorld.PlayerCommands

  require Logger

  @empty_reply "Commands for everyone: /c bug, /c idea, /c stuck, /c where, /c leave, /c why, /c known, /c progress, /c remember. " <>
                 "Each answers help, for example /c stuck help. "

  @impl true
  def handle(payload, state) do
    case ClientCheat.read(PacketReader.new(payload)) do
      {:ok, %ClientCheat{message: message}, _reader} ->
        message |> normalize() |> run(state)

      {:error, reason} ->
        Logger.warning("[Commands] ClientCheat refused: cannot read it (#{inspect(reason)})")
        {:ok, state}
    end
  end

  @doc "The command line inside a `/c` text: trimmed, without a leading `!` or `/`."
  @spec normalize(String.t()) :: String.t()
  def normalize(message) do
    message
    |> String.trim()
    |> String.trim_leading("!")
    |> String.trim_leading("/")
    |> String.trim()
  end

  defp run("", state),
    do:
      {:reply_multi_world_encrypted, [system(@empty_reply <> PlayerCommands.other_ways())], state}

  defp run(line, state) do
    case ClientChatHandler.run_command(line, :slash, state) do
      {[], state} -> {:ok, state}
      {packets, state} -> {:reply_multi_world_encrypted, packets, state}
    end
  end

  defp system(text) do
    {:ok, writer} = ServerChat.write(ServerChat.system(text), PacketWriter.new())
    {:server_chat, PacketWriter.to_binary(writer)}
  end
end
