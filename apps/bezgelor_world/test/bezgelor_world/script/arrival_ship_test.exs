defmodule BezgelorWorld.Script.ArrivalShipTest do
  @moduledoc """
  The ships of the Veteran arrivals are there when the landing cutscene is over.

  Everstar Grove (Exile Aurin, Mordesh): the landed Aurin ship is the captured unit "GC035 - Aurin
  Arrival - Aurin Ship" (48242, display 29364), without an ActivePropId. It stands on a prop of the
  map (3349258, Cine_EverstarGrove_AurinArrival_collision), which is the ship's solid shape: the
  client draws none of its parts. A unit sent with an ActivePropId gets its prop's model in place of
  its own, so bound to that prop the ship was invisible, and the player walked into it (player report).

  Northern Wilds (Exile Human, Granok): the landed drop pod (13649) is bound to the map's pod
  prop by the capture, and the cinematic puts it in AP_State0_Idle (visual effect 7913; a viewer
  under spell 25119, "Unable to See Open Drop Pod", sees that state too) as NexusForever does.

  The creates are the bytes `CreatureView` sends; every packet is checked by the client's parser.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{EntityClock, Zone}
  alias BezgelorProtocol.{CreatureView, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.{EverstarGroveMapScript, NorthernWildsMapScript}

  @exile 167
  @aurin 4
  @human 1

  @aurin_ship 48_242
  @aurin_ship_at {-773.2515, -904.217, -2269.524}
  @aurin_ship_display 29_364
  @aurin_ship_prop 3_349_258

  @drop_pod 13_649
  @drop_pod_at {4110.71, -660.86, -5145.48}
  @drop_pod_prop 489_582

  # The bytes CreatureView sends for a unit, and the same create with another ActivePropId.
  defp sent(unit) do
    [{:server_entity_create, data} | _] = CreatureView.packets_for(unit)
    data
  end

  defp with_prop(unit, prop, time) do
    {:ok, writer} = ServerEntityCreate.write(%{ServerEntityCreate.from_creature(unit) | active_prop_id: prop, time: time}, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  # Is the unit sent with this ActivePropId? A create carries the clock (ms) of its making, so the two are
  # compared at a time between just before and just after it was made.
  defp sent_with_prop?(unit, prop) do
    before = EntityClock.now()
    data = sent(unit)
    Enum.any?(before..EntityClock.now()//1, &(with_prop(unit, prop, &1) == data))
  end

  defp arrive(world_id, script, race) do
    start = Zone.veteran_start(@exile, race)
    assert start.world_id == world_id

    zone =
      start_zone(
        world_id: world_id,
        instance_id: 760_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, script, nil}]
      )

    guid = enter(zone, connection(), position: start.position, character: [race: race])
    {zone, guid}
  end

  # The cinematic's packets, from its first notify to ServerCinematicComplete.
  defp cinematic(acc \\ []) do
    receive do
      {:sent, :server_cinematic_complete, _data, verdict} ->
        assert verdict == :ok
        Enum.reverse(acc)

      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        cinematic([{op, data} | acc])
    after
      3_000 -> flunk("no ServerCinematicComplete")
    end
  end

  test "Everstar Grove: the landed Aurin ship is sent with its own model, not bound to the map's undrawn prop" do
    {zone, _guid} = arrive(990, EverstarGroveMapScript, @aurin)
    packets = cinematic()

    # The players are hidden by the cinematic (unit 0), and the landed ship by the map script (MapScriptsTest).
    assert {:server_cinematic_actor_visibility, <<0::little-32, 0::little-32, 1>>} in packets

    assert [{unit_id, @aurin_ship}] =
             for({:server_cinematic_actor_add, <<_delay::32, _flags::16, _lod::16, id::little-32, creature::little-32, _::binary>>} <- packets, creature == @aurin_ship, do: {id, creature})

    assert unit_id >= 0x4000_0000

    # The world's landed ship: a unit with its own display, and no ActivePropId.
    assert [ship] = creatures_of(zone, @aurin_ship, @aurin_ship_at, 0.5)
    assert ship.entity.display_info == @aurin_ship_display

    refute sent_with_prop?(ship, @aurin_ship_prop),
           "48242 is bound to the map prop #{@aurin_ship_prop}, which the client does not draw: the ship is invisible"

    assert sent_with_prop?(ship, 0)
  end

  test "Northern Wilds: the landed drop pod is bound to the map's pod prop and the arrival puts it in State0" do
    {zone, _guid} = arrive(426, NorthernWildsMapScript, @human)
    packets = cinematic()

    assert {:server_cinematic_actor_visibility, <<0::little-32, 0::little-32, 1>>} in packets

    assert [pod] = creatures_of(zone, @drop_pod, @drop_pod_at, 0.5)
    assert sent_with_prop?(pod, @drop_pod_prop), "the drop pod is not bound to the map's pod #{@drop_pod_prop}"

    assert {7913, pod.entity.guid} in visual_effects(packets),
           "no visual effect 7913 (AP_State0_Idle) on the drop pod #{pod.entity.guid}"
  end

  # ServerCinematicVisualEffectAdd: delay (32), unique id (32), then the bit stream of the visual
  # effect (17 bits) and the unit (32), low bits first.
  defp visual_effects(packets) do
    for {:server_cinematic_visual_effect_add, <<_delay::32, _uid::32, rest::binary-size(7), _::binary>>} <- packets do
      bits = :binary.decode_unsigned(rest, :little)
      {Bitwise.band(bits, 0x1FFFF), Bitwise.band(Bitwise.bsr(bits, 17), 0xFFFF_FFFF)}
    end
  end
end
