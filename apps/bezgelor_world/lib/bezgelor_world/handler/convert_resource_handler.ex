defmodule BezgelorWorld.Handler.ConvertResourceHandler do
  @moduledoc """
  ClientConvertResource (0x00D7), the Convert button of a creature's Resource Conversion window: one handler
  for every row of the client's table (`BezgelorWorld.ResourceConversion`). A refusal is answered with the
  client's own message; the window redraws itself on the inventory and account currency updates. Not in
  NexusForever.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientConvertResource
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.ResourceConversion

  require Logger

  @impl true
  def handle(payload, state) do
    with {:ok, packet, _} <- ClientConvertResource.read(PacketReader.new(payload)) do
      if state.session_data[:character_id], do: convert(packet, state), else: {:ok, state}
    end
  end

  defp convert(packet, state) do
    session = state.session_data

    case ResourceConversion.prepare(session, packet.conversion_id, packet.amount) do
      {:ok, exchange} ->
        InventoryHandler.run_exchange(
          state,
          "ClientConvertResource",
          &ResourceConversion.exchange(exchange, &1, &2),
          [],
          fn -> ResourceConversion.converted(session, exchange) end
        )

      {:error, reason} ->
        Logger.warning(
          "[Conversion] #{session[:character_name]} conversion #{packet.conversion_id} of " <>
            "#{packet.amount} refused: #{reason}",
          character_id: session[:character_id]
        )

        InventoryHandler.reply([ResourceConversion.refusal(reason)], state)
    end
  end
end
