defmodule BezgelorWorld.Marketplace.ModuleChecksTest do
  @moduledoc "Issue #2309: a server module that keeps a character from the auction house and the commodity exchange."
  use BezgelorWorld.ScriptCase

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.NpcHandler
  alias BezgelorWorld.Marketplace.Access
  alias BezgelorWorld.Test.ModuleStub

  # Creature2 25209, a commodities broker (activationFlags bit 17).
  @broker 25_209

  setup do
    zone = {world_id, instance_id} = start_zone()
    {:ok, broker} = Instance.spawn_creature(zone, @broker, {2.0, 0.0, 0.0})

    session = %{
      character_id: 5,
      character_name: "Trader",
      character: %{level: 9},
      world_id: world_id,
      instance_id: instance_id,
      entity: %{position: {0.0, 0.0, 0.0}}
    }

    {:ok, broker: broker, state: %{session_data: session}}
  end

  defp interact(state, unit_id) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit_id)
      |> PacketWriter.write_bits(Access.interaction_commodity(), 7)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    {:ok, %{session_data: session}} = NpcHandler.handle(payload, state)
    session
  end

  defp refuse do
    test = self()

    ModuleStub.install(
      check: [
        may_interact: fn asked ->
          send(test, {:asked, asked})
          {:deny, "You do not trade."}
        end
      ]
    )
  end

  test "without a module the broker's window opens", %{broker: broker, state: state} do
    session = interact(state, broker)
    assert session.market_unit == {:commodity, broker}
    assert Access.open?(session, :commodity)
    refute_received {:send_packet, %ServerChat{}}
  end

  test "a refusal keeps it shut for every request, and the chat says why", %{
    broker: broker,
    state: state
  } do
    refuse()
    session = interact(state, broker)
    refute Map.has_key?(session, :market_unit)
    assert_received {:send_packet, %ServerChat{text: "You do not trade."}}

    assert_received {:asked, %{kind: :market, character_id: 5, level: 9, other_character_id: nil}}
  end

  test "a window that is open already buys nothing once the module refuses", %{
    broker: broker,
    state: state
  } do
    session = interact(state, broker)
    refuse()
    refute Access.open?(session, :commodity)
  end
end
