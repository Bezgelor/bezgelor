defmodule BezgelorProtocol.Packets.World.ServerScheduledEvent do
  @moduledoc """
  ServerScheduledEvent (0x036F): a scheduled event starts or ends. NexusForever has no name for the message; the name is
  that of the condition which reads it (PrerequisiteType 18, ScheduledEvent), the layout and the meaning are the client's
  (WildStar64 build 16042):

    * the unpack `0x14007c340` reads the event's id (uint32) and one bit;
    * the handler (`0x1403ec896`) puts the id into a set of the client's state when the bit is **0** and takes it out when
      it is 1, then runs the ClientEvent rows of type 3 with that id;
    * Prerequisite type 18 (`0x14049ef00`) asks whether its value is in that set.

  Event 37 is the Bloodfeast: ClientEvents 18 ("Deradune Bloodsky") and 26 turn the sky of Bloodfire Village (WorldZone
  484) red while it is in the set, and back when it leaves it. Seen in the client.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct event_id: 0, ended: false

  @type t :: %__MODULE__{event_id: non_neg_integer(), ended: boolean()}

  @impl true
  def opcode, do: :server_scheduled_event

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.event_id, 32)
     |> PacketWriter.write_bits(if(p.ended, do: 1, else: 0), 1)}
  end
end
