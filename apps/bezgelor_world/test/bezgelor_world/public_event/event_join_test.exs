defmodule BezgelorWorld.PublicEvent.EventJoinTest do
  @moduledoc """
  What a player is told on joining an open-world public event (`ServerPublicEventStart`), for every event that
  starts by itself and for Pikefall Expedition (49) in particular.

  Players' clients crashed after Pikefall's join (GitHub #1978), and the cause was not found. The tests hold the
  line: a join names only objectives of the event, of a type the server runs, in the event's world.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @pikefall 49
  @supply_depots 59
  @auto_start [:proximity, :timer, :zone]

  @player %{guid: 0x2000_0001, character_id: 1, name: "Tester", class: 1, path: 0, level: 5}

  defp auto_start_events do
    for {id, d} <- Definitions.all(),
        d.start.kind in @auto_start,
        template = Data.template(id),
        do: {id, d, template}
  end

  # The ServerPublicEventStart a member of `team` gets when it joins the running event.
  defp join_packet(template, definition, team) do
    {e, _} = PublicEvent.new(template, definition, 1_000)
    PublicEvent.start_packet(e, team, 2_000)
  end

  defp join_packets(template, definition) do
    for team <- template.teams, do: {team, join_packet(template, definition, team)}
  end

  test "there are events that start by themselves to hold to this" do
    assert length(auto_start_events()) >= 20
  end

  test "a join names only objectives of the event, of a type the server runs" do
    for {id, d, t} <- auto_start_events(),
        {team, packet} <- join_packets(t, d),
        o <- packet.objectives do
      objective = Enum.find(t.objectives, &(&1.id == o.id))
      assert objective, "event #{id}, team #{team}: objective #{o.id} is not the event's"

      refute objective.type == :unknown,
             "event #{id}, team #{team}: objective #{o.id} is of type #{objective.type_id}, which this server cannot run; " <>
               "leave it out of the event (definition `omit`)"
    end
  end

  test "a join names the event's own place and its objectives' places, in the event's world" do
    for {id, d, t} <- auto_start_events(), {team, packet} <- join_packets(t, d) do
      places = packet.locations ++ Enum.flat_map(packet.objectives, & &1.locations)

      for location <- places do
        assert {:ok, %{worldId: world}} = BezgelorData.get_world_location(location),
               "event #{id}, team #{team}: WorldLocation2 #{location} does not exist"

        assert world == t.world_id,
               "event #{id}, team #{team}: WorldLocation2 #{location} is in world #{world}, the event in #{t.world_id}"
      end
    end
  end

  test "a join is for a team the event has and sends each objective once" do
    for {id, d, t} <- auto_start_events(), {team, packet} <- join_packets(t, d) do
      assert packet.team in t.teams, "event #{id}: team #{packet.team}"
      ids = Enum.map(packet.objectives, & &1.id)
      assert ids == Enum.uniq(ids), "event #{id}, team #{team}: an objective twice"
    end
  end

  describe "Pikefall Expedition (49)" do
    test "the join names its four objectives, none of them open, in the event's team" do
      {e, _} = PublicEvent.new(Data.template(@pikefall), Definitions.get(@pikefall), 1_000)

      {_e, [{:send, guid, %World.ServerPublicEventStart{} = start} | _units]} =
        PublicEvent.join(e, @player, 2_000)

      assert guid == @player.guid
      assert start.event_id == @pikefall
      assert start.team == 3
      assert Enum.map(start.objectives, & &1.id) == [@supply_depots, 60, 61, 214]
      assert Enum.all?(start.objectives, &(&1.status.status == :inactive))
    end
  end

  # The client's own parser takes every join packet (needs a copy of the client, see AGENTS.md).
  @tag :client_oracle
  test "the client's parser takes every join" do
    for {id, d, t} <-
          auto_start_events() ++
            [{@pikefall, Definitions.get(@pikefall), Data.template(@pikefall)}],
        {team, packet} <- join_packets(t, d) do
      payload = ClientOracle.encode(World.ServerPublicEventStart, packet)

      assert :ok = ClientOracle.accepts?(World.ServerPublicEventStart.opcode(), payload),
             "event #{id}, team #{team}: the client refuses the join"
    end
  end

  @tag :client_oracle
  test "the client's parser takes Pikefall's join in the middle of a run: supplies, drills, the Stalagmight" do
    {e, _} = PublicEvent.new(Data.template(@pikefall), Definitions.get(@pikefall), 1_000)
    {supplies, _} = PublicEvent.activate(e, 214, 2_000)
    {supplies, _} = PublicEvent.activate(supplies, @supply_depots, 2_000)
    {drills, _} = PublicEvent.advance(supplies, @supply_depots, 15, 3_000)
    {beast, _} = PublicEvent.advance(drills, 60, 50, 4_000)

    for {e, open} <- [{supplies, @supply_depots}, {drills, 60}, {beast, 61}] do
      assert e.objectives[open].status == :active

      payload =
        ClientOracle.encode(World.ServerPublicEventStart, PublicEvent.start_packet(e, 3, 5_000))

      assert :ok = ClientOracle.accepts?(World.ServerPublicEventStart.opcode(), payload),
             "objective #{open}"
    end
  end
end
