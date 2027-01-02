defmodule BezgelorWorld.Tradeskills.RelearnTimer do
  @moduledoc """
  Tells the client when a tradeskill's relearn cooldown is over.

  The client keeps the end of the cooldown on its own clock (ServerTradeskillRelearnCooldown and
  ServerProfessionsLoad give the seconds left, `0x1403ec9a1`) and shows end minus now without looking whether
  the end has passed (`CraftingLib.GetRelearnCooldown`, `0x140593edd`): the unsigned difference wraps and the
  trainer shows about 50 days, until the next world entry. Only a cooldown of 0 clears it (`0x1403ec9bb`), so
  the server sends one when the time is up.

  The timer runs in the player's connection process, where a swap and a world entry are handled, one at a
  time per connection.
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Tradeskills.ServerTradeskillRelearnCooldown
  alias BezgelorWorld.Tradeskills

  @key {__MODULE__, :timer}

  @doc "The character has `seconds` of cooldown left: send its end to this connection. 0 only stops the last timer."
  @spec start(integer(), non_neg_integer()) :: :ok
  def start(character_id, seconds) do
    with timer when is_reference(timer) <- Process.delete(@key), do: Process.cancel_timer(timer)

    if seconds > 0 do
      # Connection's `{:run, ...}`; nobody waits for the answer.
      run = {:run, spawn(fn -> :ok end), make_ref(), &ended(&1, character_id)}
      Process.put(@key, Process.send_after(self(), run, seconds * 1000))
    end

    :ok
  end

  @doc false
  # `{result, packets, state}` for Connection's `{:run, ...}`. The connection may have another character by
  # now, or none in the world (at character select the session keeps `:character_id`; the next world entry starts
  # the timer again), or the clock may say there is still time.
  def ended(state, character_id) do
    if state.session_data[:entity_guid] != nil and
         state.session_data[:character_id] == character_id do
      case Tradeskills.cooldown_remaining(character_id) do
        0 -> {:ok, [packet()], state}
        seconds -> {start(character_id, seconds), [], state}
      end
    else
      {:ok, [], state}
    end
  end

  defp packet do
    {:ok, writer} =
      ServerTradeskillRelearnCooldown.write(
        %ServerTradeskillRelearnCooldown{cooldown: 0},
        PacketWriter.new()
      )

    {ServerTradeskillRelearnCooldown.opcode(), PacketWriter.to_binary(writer)}
  end
end
