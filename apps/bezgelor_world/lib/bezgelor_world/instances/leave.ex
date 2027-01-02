defmodule BezgelorWorld.Instances.Leave do
  @moduledoc """
  `/c leave`, for everyone (docs/design/player-commands.md): out of the dungeon, adventure,
  expedition or other instance the player is in, at once, to where they came in (the return
  location, `BezgelorWorld.Instances.exit_instance/2`), as an exit portal would.

      /c leave         leave this place
      /c leave help    what it does

  It is the way out that always works, whatever state the instance's script is in: players were
  locked inside the Fragment Zero expedition, whose steps could not be done and whose ship
  could not take them back. Refused in the open world, in battlegrounds and warplots (a match
  has its own way out), in the tutorials, and while dead (the death window's choices apply).
  Not refused in combat: leaving ends the fight for the one who leaves, as the exit portal and
  retail's "Leave instance" did. Designed (docs/design/designed-values.md, "Player commands").

  Runs in the player's connection (the chat handler's process). Returns `{packets, state}`.
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.Rules

  require Logger

  @doc "The lines `/c leave help` shows."
  @spec help() :: [String.t()]
  def help do
    [
      "/c leave takes you out of the dungeon, adventure or expedition you are in, back to where you entered it.",
      "It works at any time except while dead, and not in battlegrounds or the tutorial."
    ]
  end

  @doc "Run `/c leave <args>` for the connection `state`."
  @spec run([String.t()], map()) :: {list(), map()}
  def run(args, state) do
    case Enum.map(args, &String.downcase/1) do
      [word | _] when word in ["help", "?"] -> {system(help()), state}
      _ -> leave(state)
    end
  end

  defp leave(state) do
    session = state.session_data

    case check(Map.put(session, :dead?, dead?(session))) do
      :ok ->
        case Instances.exit_instance(state, :leave) do
          {:ok, packets, state} ->
            Logger.info(
              "[Instance] #{session[:character_name]} used /c leave in world #{session[:world_id]}"
            )

            {packets, state}

          {{:error, :not_in_instance}, packets, state} ->
            {packets ++ system([refusal(:open)]), state}

          {{:error, reason}, packets, state} ->
            Logger.warning(
              "[Instance] #{session[:character_name]} /c leave failed: #{inspect(reason)}"
            )

            {packets ++
               system(["You cannot leave right now. Try again in a moment, or type /c stuck."]),
             state}
        end

      {:error, reason} ->
        {system([refusal(reason)]), state}
    end
  end

  @doc """
  May the player leave? `session`: `world_id`, `instance_id`, `in_world`, `pending_teleport` and
  `dead?` (from the zone's snapshot). `:ok` or `{:error, reason}`.
  """
  @spec check(map()) :: :ok | {:error, atom()}
  def check(session) do
    world_id = session[:world_id]

    cond do
      not Map.get(session, :in_world, false) -> {:error, :not_in_world}
      session[:pending_teleport] -> {:error, :moving}
      (session[:instance_id] || 1) == 1 or not Rules.instanced?(world_id) -> {:error, :open}
      Rules.kind(world_id) in [:pvp, :warplot] -> {:error, :pvp}
      not Rules.leavable?(world_id) -> {:error, :tutorial}
      session[:dead?] -> {:error, :dead}
      true -> :ok
    end
  end

  @doc "The plain-language line for a refused `/c leave`."
  @spec refusal(atom()) :: String.t()
  def refusal(:not_in_world), do: "You can only use /c leave in the world."
  def refusal(:moving), do: "You are already being moved. Wait a moment."

  def refusal(:open),
    do:
      "You are not in a dungeon, adventure or expedition. /c leave only works inside one. " <>
        "Type /c stuck if you cannot get out of here."

  def refusal(:pvp),
    do: "You cannot use /c leave in a battleground. Use the match's own leave button."

  def refusal(:tutorial), do: "You cannot use /c leave here. Type /c stuck if you are stuck."
  def refusal(:dead), do: "You cannot use /c leave while dead. Wake up first."
  def refusal(_), do: "You cannot leave right now."

  # The zone knows whether the player is a ghost (`Zone.CommandHooks.snapshot/3`); a zone that
  # does not answer is no reason to keep the player in.
  defp dead?(session) do
    case BezgelorWorld.PlayerCommands.snapshot(session) do
      {:ok, %{dead?: dead?}} -> dead?
      _ -> false
    end
  catch
    :exit, _ -> false
  end

  defp system(lines) do
    for line <- lines do
      {:ok, writer} = ServerChat.write(ServerChat.system(line), PacketWriter.new())
      {:server_chat, PacketWriter.to_binary(writer)}
    end
  end
end
