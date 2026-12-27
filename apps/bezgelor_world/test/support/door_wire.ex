defmodule BezgelorWorld.DoorWire do
  @moduledoc """
  What a client is told about a door unit: the unit's creation (ServerEntityCreate: its entity type, its StandState and the
  prop of the map it is bound to) and the changes after it (ServerEntityStandState).

  A player's connection makes the creations itself, when the client has reported a position near the unit
  (`BezgelorProtocol.CreatureView`), and the changes go to the connections that have the unit (`BezgelorWorld.CreatureViewers`).
  The fake connection of `BezgelorWorld.ScriptCase` does neither, so `await_shown/6` does it for one, with the same code.

  A door unit's creation names the map prop it stands for (WorldPlacement type 1, the ActivePropId) and carries its
  StandState; its later StandState says the same of the change. These are the bindings and packets the tests of the
  arena and of the battleground gates exercise: a door is read as `:open` or `:shut` by its creation's StandState, bound to the prop the map's data names. What
  a client draws with them, on this map or any other, is not read here.
  """
  import ExUnit.Assertions
  import BezgelorWorld.ScriptCase

  alias BezgelorProtocol.{Connection, CreatureView, PacketReader}
  alias BezgelorWorld.CreatureViewers

  @door_type 4
  @stand_state 12
  @stand_state_open 4

  @doc "The one door unit bound to `prop` in the zone, as the zone has it; fails when there is none, or more than one."
  def door(zone, creature_id, prop, at) do
    bound =
      for c <- creatures_of(zone, creature_id, at, 1.0), create(c).active_prop_id == prop, do: c

    case bound do
      [door] ->
        door

      other ->
        flunk(
          "#{length(other)} units of Creature2 #{creature_id} are bound to prop #{prop} at #{inspect(at)}, not one"
        )
    end
  end

  @doc "`:open` or `:shut`: the state a client that comes now is sent for the door."
  def state(door), do: door |> create() |> Map.fetch!(:stats) |> stand()

  @doc """
  A ServerEntityCreate's bytes as a door, read from the bytes alone: its unit id, its entity type and the state of
  its creation (`:open` or `:shut`, its StandState; `nil` when it is not a door). `bound?/2` says whether it names a
  prop of the map.
  """
  def creation(data) do
    {:ok, guid, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, type, r} = PacketReader.read_bits(r, 6)
    %{guid: guid, type: type, state: door_state(type, r)}
  end

  @doc """
  The unit and its numeric StandState from a ServerEntityStandState payload: 4 (State1, open) or 3 (State0, shut).
  """
  def stand_change(data) do
    {:ok, guid, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, state, r} = PacketReader.read_bits(r, 4)
    {:ok, _emote, _r} = PacketReader.read_bits(r, 14)
    {guid, state}
  end

  # Only a door's model is a CreatureId (18 bits) between its type and its create flags; another type's model has
  # its own layout, which is not read here.
  defp door_state(@door_type, r) do
    {:ok, _creature, r} = PacketReader.read_bits(r, 18)
    {:ok, _flags, r} = PacketReader.read_bits(r, 8)
    {:ok, count, r} = PacketReader.read_bits(r, 5)
    r |> stats(count) |> stand()
  end

  defp door_state(_type, _r), do: nil

  defp create(door), do: BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(door)

  defp stand(stats), do: if({@stand_state, 2, 4} in stats, do: :open, else: :shut)

  @doc """
  The client of `player`, standing at `position`, is shown what is in view there: fails unless the unit `guid` is among it, as a
  door bound to `prop`, and returns the state of its creation, `:open` or `:shut`. The client has the unit from then on
  (`await_opened/2`).
  """
  def await_shown({world_id, instance_id} = _zone, player, position, guid, prop, timeout \\ 5_000) do
    {packets, session} =
      CreatureView.enter_world(
        %{instance_id: instance_id, entity_guid: player},
        world_id,
        position
      )

    # (`enter_world/3` notes the caller as the viewer: here that is the test, not a connection)
    CreatureView.clear(session)

    if guid not in session.visible_creatures,
      do: flunk("the client at #{inspect(position)} is not shown the door of prop #{prop}")

    client = connection()
    CreatureViewers.add(guid, client)

    for {opcode, <<^guid::little-32, _::binary>> = data} <- packets,
        do: Connection.send_packet(client, opcode, data)

    receive do
      {:sent, :server_entity_create, <<^guid::little-32, _::binary>> = data, verdict} ->
        assert verdict == :ok, "the client refuses the door's creation: #{inspect(verdict)}"
        shown = creation(data)
        assert shown.guid == guid, "the creation names unit #{shown.guid}, not #{guid}"
        assert shown.type == @door_type, "the unit is entity type #{shown.type}, not a door"
        assert bound?(data, prop), "the door is not bound to prop #{prop} on the wire"
        shown.state
    after
      timeout -> flunk("the client was not sent the door of prop #{prop}")
    end
  end

  @doc "Waits until the connection has been told that the unit `guid`, which it sees, is now open."
  def await_opened(guid, timeout \\ 5_000) do
    receive do
      {:sent, :server_entity_stand_state, <<^guid::little-32, _::4, 4::4, _::binary>> = data,
       _verdict} ->
        {read_guid, state} = stand_change(data)
        assert read_guid == guid, "the StandState names unit #{read_guid}, not #{guid}"

        assert state == @stand_state_open,
               "the StandState is #{state}, not open (#{@stand_state_open})"

        :ok
    after
      timeout -> flunk("the client was not told that the door opened")
    end
  end

  # ServerEntityCreate up to its type: unit id 32 bits, entity type 6; a door's stats follow its model.
  defp stats(_r, 0), do: []

  defp stats(r, n) do
    {:ok, id, r} = PacketReader.read_bits(r, 5)
    {:ok, type, r} = PacketReader.read_bits(r, 2)
    {:ok, value, r} = PacketReader.read_bits(r, 32)
    r = if type == 2, do: elem(PacketReader.read_bits(r, 32), 2), else: r
    [{id, type, value} | stats(r, n - 1)]
  end

  @doc """
  Does this ServerEntityCreate's WorldPlacement name the map prop `prop` (type 1: the prop 64 bits, the socket
  14)? Read from the bytes as written, at whatever bit the placement begins.
  """
  def bound?(data, prop) do
    placement = low_first(1, 2) <> low_first(prop, 64) <> low_first(0, 14)
    bits = for <<byte <- data>>, into: "", do: low_first(byte, 8)
    String.contains?(bits, placement)
  end

  defp low_first(value, bits),
    do: value |> Integer.to_string(2) |> String.pad_leading(bits, "0") |> String.reverse()
end
