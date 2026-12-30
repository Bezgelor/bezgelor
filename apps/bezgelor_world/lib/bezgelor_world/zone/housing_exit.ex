defmodule BezgelorWorld.Zone.HousingExit do
  @moduledoc """
  The exit teleporter of a residence's zone instance (`BezgelorWorld.Housing.Exit`):
  Creature2 6153 "Exit Teleporter", spawned when the residence loads and used
  with the generic activate spell. Using it takes the player out of housing to
  where it came from (`Zone.HousingHooks.escape/2`, the same as the housing
  bar's Escape), unless it is in combat (text 61374: "You cannot use this
  teleporter while you are in combat.").

  Logs `[Housing]`; telemetry `[:bezgelor, :housing, :exit_teleporter]`
  (`action: :spawn | :use | :refused`).
  """

  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Housing.Exit
  alias BezgelorWorld.Zone.{Creatures, HousingHooks}

  require Logger

  @combat_text 61374

  @doc "Spawn the exit teleporter into a residence zone (`state.housing` set), at a house's pad or as `spawn_def`."
  @spec spawn(map(), map() | nil) :: map()
  def spawn(state, spawn_def \\ Exit.spawn_def())

  def spawn(%{housing: %{} = housing} = state, spawn_def) do
    with %{} <- spawn_def,
         {{:ok, guid}, cs} <- Creatures.spawn_dynamic(state.zone_creatures, spawn_def) do
      # Never aggro or be attacked: the flag the combat code honours.
      cs =
        Creatures.update(cs, guid, fn c ->
          Map.update(c, :script_flags, %{passive: true}, &Map.put(&1, :passive, true))
        end)

      :telemetry.execute([:bezgelor, :housing, :exit_teleporter], %{count: 1}, %{action: :spawn})
      %{state | zone_creatures: cs, housing: Map.put(housing, :exit_teleporter, guid)}
    else
      other ->
        Logger.warning("[Housing] exit teleporter not spawned: #{inspect(other)}")
        state
    end
  end

  def spawn(state, _spawn_def), do: state

  @doc "Is `unit_id` this residence's exit teleporter?"
  @spec exit_teleporter?(map(), non_neg_integer()) :: boolean()
  def exit_teleporter?(state, unit_id), do: get_in(state, [:housing, :exit_teleporter]) == unit_id

  @doc """
  Player `guid` activated unit `unit_id`: if it is the exit teleporter, the
  player leaves (or is told it can't in combat). Returns the state.
  """
  @spec used(map(), non_neg_integer(), non_neg_integer()) :: map()
  def used(state, guid, unit_id) do
    if exit_teleporter?(state, unit_id) do
      case state.player_info[guid] do
        %{connection: connection, character: %{name: name}} ->
          if MapSet.member?(state.players_in_combat, guid) do
            Logger.warning("[Housing] #{name}: exit teleporter refused (in combat)")
            :telemetry.execute([:bezgelor, :housing, :exit_teleporter], %{count: 1}, %{action: :refused})
            tell(connection, combat_message())
          else
            Logger.info("[Housing] #{name} uses the exit teleporter")
            :telemetry.execute([:bezgelor, :housing, :exit_teleporter], %{count: 1}, %{action: :use})
            HousingHooks.escape(state, guid)
          end

        _ ->
          :ok
      end
    end

    state
  end

  @doc "The client's text for a teleporter used in combat (61374)."
  @spec combat_message() :: String.t()
  def combat_message do
    case BezgelorData.get_text(@combat_text) do
      {:ok, text} -> text
      :error -> "You cannot use this teleporter while you are in combat."
    end
  end

  defp tell(connection, text) do
    packet = ServerChat.system(text)
    {:ok, writer} = ServerChat.write(packet, PacketWriter.new())
    Connection.send_packet(connection, ServerChat.opcode(), PacketWriter.to_binary(writer))
  end
end
