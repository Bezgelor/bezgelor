defmodule BezgelorWorld.PublicEvent.SnowtronSmashTest.Standing do
  @moduledoc false
  # The festival's Snowtron: `designed_live_event_spawns.json` stands it in the capital's ring while
  # Winterfest is on, before any Snowtron Smash begins. A test zone has no live-event spawns, so this
  # map script puts up the same unit when the player enters.
  use BezgelorWorld.Script, map: :all

  @impl true
  def on_add_to_map(%{type: :player}, ctx) do
    %{creature_id: creature_id, at: at} = ctx.args
    [{:spawn, creature_id, at}]
  end

  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.PublicEvent.SnowtronSmashTest do
  @moduledoc """
  Winterfest's Snowtron Smash (public events 733 in Illium and 776 in Thayd): the client rows, the
  definitions built from them, the event's start while Winterfest is on, the units it places and the
  five-minute timer.

  The client tables (`public_events.json`, `public_event_objectives.json`) say:

    * 733 (world 22, Illium, WorldLocation2 50116) and 776 (world 51, Thayd, 50190) are one event per
      capital, of `publicEventTypeEnum` 21 (NonCombatEvent), name text 685287 / 685286
      ("Snowtron Smash");
    * objectives 4809 / 4869 (type 13 TimedWin, flag 0x10, failure time 300000 ms: "Toss Snowballs at
      a piloted Snowtron 9000..."), 4868 / 4870 (type 9 ScriptWithoutCount: "Pilot a Snowtron 9000
      and dodge snowballs...") and 4871 / 4872 (type 13 TimedWin, flag 0x01, failure time 300000 ms:
      "The Snowtron Smash will begin shortly..."), all at the event's WorldLocation2.

  Everything the tables do not say (where the Snowtron and the ice field stand, what starts the event,
  what ends it) is designed and labelled in `public_event_definitions.json`
  (docs/design/designed-values.md, "Public events").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.PublicEvents, as: EventData
  alias BezgelorWorld.LiveEvents
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @illium 22
  @thayd 51
  @snowtron_illium 70_852
  @snowtron_thayd 70_853
  @ice_field 70_816
  @location_illium 50_116
  @location_thayd 50_190

  setup do
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}
    Application.put_env(:bezgelor_world, :live_events, [])
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :live_event_calendar_on)
      {scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_events, scheduled)
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
    end)
  end

  defp wl_position(id) do
    {:ok, wl} = BezgelorData.get_world_location(id)
    {wl.position0 / 1, wl.position1 / 1, wl.position2 / 1}
  end

  # The real definition with the timer brought forward, so a test does not sit out its delay.
  defp soon(%{start: %{kind: :timer} = s} = d),
    do: %{d | start: %{s | initial_delay_ms: 0, interval_ms: 3_600_000}}

  defp soon(d), do: d

  # The real definition with the timer brought forward but not to zero: the festival's Snowtron has to
  # be standing before the event begins, as it is in the capitals.
  defp delayed(%{start: %{kind: :timer} = s} = d),
    do: %{d | start: %{s | initial_delay_ms: 3_000, interval_ms: 3_600_000}}

  defp delayed(d), do: d

  defp zone(events), do: start_zone(public_events: events)

  # Where the event stands its Snowtron: its anchor and the spawn's offset (`Zone.PublicEvents`).
  defp stand(%{anchor: {ax, ay, az}, spawns: [%{offset: {ox, oy, oz}}]}),
    do: {ax + ox, ay + oy, az + oz}

  # Where the festival stands its one `creature` in `world` (designed_live_event_spawns.json).
  defp placed(world, creature) do
    [row] = Enum.filter(LiveEvents.spawn_defs(world), &(&1.creature_id == creature))
    [x, y, z] = Enum.map(row.position, &(&1 / 1))
    {x, y, z}
  end

  describe "the definitions of 733 and 776" do
    test "both capitals' events are defined from their client rows" do
      for {id, world, location, snowtron, throwing, pilot, countdown} <- [
            {733, @illium, @location_illium, @snowtron_illium, 4809, 4868, 4871},
            {776, @thayd, @location_thayd, @snowtron_thayd, 4869, 4870, 4872}
          ] do
        template = EventData.template(id)
        assert template, "event #{id} is in the client table"
        assert template.world_id == world
        assert template.location == location

        d = Definitions.get(id)

        assert d.name ==
                 "Snowtron Smash (" <> if(world == @illium, do: "Illium", else: "Thayd") <> ")"

        # the anchor is the event's own WorldLocation2 (derived from the client row)
        assert {x, y, z} = d.anchor
        assert {x, y, z} == wl_position(location)
        # designed: the area is the location's ring doubled, at least 100 m
        assert d.radius >= 80

        # designed: it runs only while the festival is on, on a timer, not from proximity
        assert d.start.kind == :timer
        assert d.live_event == "winterfest"

        # the client's five-minute timers are not cut short
        for objective <- Enum.filter(template.objectives, &(&1.type == :timed_win)) do
          assert objective.failure_ms == 300_000
        end

        # the pilot objective is the Snowtron's meter (a ResourcePool, type 21)
        assert d.resource_pool == [pilot]

        # the throwing objective has the snowball's button; the hit is the script's, so a cast credits nothing here
        assert %{^throwing => %{spell4_id: 80_191, creatures: []}} = d.abilities
        assert map_size(d.abilities) == 1

        # its own music, for its members
        assert d.music == 83_876

        # the Snowtron is the pilot objective's unit and the event spawns it
        assert [%{objective: ^pilot, creature_ids: [^snowtron]}] = d.units
        assert [%{creature_id: ^snowtron, count: 1}] = d.spawns

        # all three objectives open with the event; the throwing timer's success does not end it
        # by itself (the Snowtron's script does: the client's 0x10 objective is a countdown here)
        assert d.sequence == [[countdown, throwing, pilot]]
        assert d.no_complete == [throwing]
      end
    end

    test "the five-minute timer succeeds at 300 s on the client's row" do
      d = Definitions.get(733)
      template = EventData.template(733)
      {event, _out} = PublicEvent.new(template, d, 0)

      assert %{status: :active} = event.objectives[4809]

      {event, _out} = PublicEvent.tick(event, 299_000, %{})
      assert %{status: :active} = event.objectives[4809]

      {event, _out} = PublicEvent.tick(event, 300_001, %{})
      assert %{status: :succeeded} = event.objectives[4809]
      # `no_complete`: the timer runs out but the event waits for the Snowtron's script
      assert event.status == :active
    end
  end

  describe "starting in the capital" do
    test "with Winterfest off nobody starts it, however long a player stands in the ring" do
      d = Definitions.get(733) |> soon()
      zone = zone([d])
      enter(zone, connection(), position: near(d.anchor))

      refute_receive {:sent, :server_public_event_start, _, _}, 2_500
      assert public_events(zone) == %{}
      assert script_errors(zone) == []
    end

    test "with Winterfest on the timer starts it, and the Snowtron stands as the pilot objective's unit" do
      LiveEvents.override("winterfest", :on)
      d = Definitions.get(733) |> soon()
      zone = zone([d])
      enter(zone, connection(), position: near(stand(d)))

      await_packet(:server_public_event_start, 5_000)
      assert %{733 => %{status: :active}} = public_events(zone)

      # the Snowtron stands where the definition puts it, and is the pilot objective's unit
      snowtron =
        eventually(
          fn ->
            match?([_], creatures_of(zone, @snowtron_illium, stand(d), 40.0)) and
              creatures_of(zone, @snowtron_illium, stand(d), 40.0)
          end,
          5_000
        )

      assert [unit] = snowtron
      assert distance(unit.entity.position, stand(d)) <= 1.0
      assert %{733 => %{units: 1}} = public_events(zone)
      assert script_errors(zone) == []
    end
  end

  describe "the scripts the event's content needs" do
    test "the Snowtron's script and Toss Snowball are registered, and the Snowtron it drains is placed" do
      # the registry binds the Snowtron's script to its two creature rows, and the snowball to the spell
      # the event's objectives ask for (no test zone loads the bindings: this is the boot index)
      all = BezgelorWorld.Script.Registry.all()

      for id <- [@snowtron_illium, @snowtron_thayd] do
        assert Enum.any?(
                 all,
                 &(&1.type == :creature and &1.id == id and
                     &1.module == BezgelorWorld.Scripts.SnowtronSmash)
               ),
               "Creature2 #{id} has no Snowtron Smash script bound"
      end

      assert Enum.any?(
               all,
               &(&1.type == :spell and &1.id == 80_191 and
                   &1.module == BezgelorWorld.Scripts.SnowtronSnowball)
             ),
             "Spell4 80191 (Toss Snowball) has no script bound"
    end
  end

  describe "the data places every unit the event relies on" do
    test "the Snowtron and the ice field stand somewhere the world spawns them" do
      LiveEvents.override("winterfest", :on)

      for {id, snowtron, world} <- [
            {733, @snowtron_illium, @illium},
            {776, @snowtron_thayd, @thayd}
          ] do
        d = Definitions.get(id)
        # the event's own copy, and the one the festival places while no event runs
        assert Enum.any?(d.spawns, &(&1.creature_id == snowtron))

        # the Snowtron: the event's own spawn at the anchor
        assert Enum.any?(d.spawns, &(&1.creature_id == snowtron)),
               "event #{id}: Creature2 #{snowtron} is spawned by nothing"

        # the ice field: the Winterfest units (designed_live_event_spawns.json)
        defs = LiveEvents.spawn_defs(world)

        assert Enum.any?(defs, &(&1.creature_id == @ice_field)),
               "world #{world}: Creature2 #{@ice_field} is placed nowhere"

        {:ok, wl} =
          BezgelorData.get_world_location(
            if(world == @illium, do: @location_illium, else: @location_thayd)
          )

        anchor = {wl.position0 / 1, wl.position1 / 1, wl.position2 / 1}

        for def <- defs, def.creature_id == @ice_field do
          [x, y, z] = Enum.map(def.position, &(&1 / 1))

          assert distance({x, y, z}, anchor) <= 40.0,
                 "world #{world}: the ice field stands in the event ring"
        end
      end
    end
  end

  describe "one Snowtron, never two" do
    setup do
      LiveEvents.override("winterfest", :on)
      :ok
    end

    # The event claims the festival's Snowtron only when it stands within `PublicEvent.twin_radius/0` of
    # the event's own place (the zone puts that place on the terrain first); farther off, the event would
    # stand a second one beside it.
    test "the festival's Snowtron, its ice field and the event's own place are one place in each capital" do
      for {id, snowtron, world} <- [
            {733, @snowtron_illium, @illium},
            {776, @snowtron_thayd, @thayd}
          ] do
        {x, y, z} = stand = stand(Definitions.get(id))

        for creature <- [snowtron, @ice_field] do
          apart = distance(placed(world, creature), stand)

          assert apart <= 0.1,
                 "event #{id}: Creature2 #{creature} is placed #{Float.round(apart, 2)} m from where the event stands its Snowtron"
        end

        ground = BezgelorData.Terrain.height_at(world, x, z)

        assert ground == nil or abs(ground - y) <= 1.0,
               "event #{id}: the event would put its Snowtron at height #{inspect(ground)}, not at #{y}"
      end
    end

    # The client's Winterfest plug of socket 2300 has a tall tree at the ring's middle. The district is not decorated
    # yet; Illium's Snowtron stands 14 m west of it with and without, inside the ring.
    test "Illium's stands clear of the tree the city's decoration has in the ring's middle" do
      d = Definitions.get(733)
      {x, y, z} = placed(@illium, @snowtron_illium)

      assert_in_delta x, -3063.23, 0.1
      assert_in_delta y, -908.0, 0.1
      assert_in_delta z, -704.57, 0.1

      # the client's place is still the ring's middle, and the Snowtron is inside the location's own 40 m
      assert d.anchor == wl_position(@location_illium)
      assert_in_delta distance({x, y, z}, d.anchor), 14.0, 0.5
    end
  end

  describe "the Snowtron's script" do
    setup do
      LiveEvents.override("winterfest", :on)
      :ok
    end

    # The event with its timer brought forward, so a test does not sit out its delay; the Snowtron's
    # script and Toss Snowball bound to their ids (a test zone loads no registry bindings).
    defp event_zone(d \\ soon(Definitions.get(733))) do
      start_zone(
        public_events: [d],
        scripts: [
          {:creature, [70_852, 70_853], BezgelorWorld.Scripts.SnowtronSmash, nil},
          {:spell, [80_191], BezgelorWorld.Scripts.SnowtronSnowball, nil}
        ]
      )
    end

    defp snowtron(zone, d) do
      eventually(
        fn ->
          case creatures_of(zone, @snowtron_illium, stand(d), 40.0) do
            [unit | _] -> unit
            _ -> false
          end
        end,
        5_000
      )
    end

    # A snowball: the player's cast of Toss Snowball at the Snowtron, whose script tells it of the hit.
    defp throw_snowball(zone, player, unit) do
      :ok = trigger(zone, "SnowtronSnowball", :on_cast, [player, 80_191, [unit.entity.guid]])
    end

    test "its health is the design's: 40 for one player, and a share for each further one, less the later" do
      alias BezgelorWorld.Scripts.SnowtronSmash

      assert SnowtronSmash.health() == 40
      assert SnowtronSmash.snowball_damage() == 1

      # the first hit of a further player: by the time left of the five minutes
      assert SnowtronSmash.share(0) == 20
      assert SnowtronSmash.share(150_000) == 10
      assert SnowtronSmash.share(270_000) == 2
      assert SnowtronSmash.share(300_000) == 0
      # a clock past the end takes nothing off the meter
      assert SnowtronSmash.share(310_000) == 0
    end

    test "one player alone wins with 40 hits, and those who only stand by change nothing" do
      zone = event_zone()
      d = Definitions.get(733)
      player = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)

      # two passers-by, members of the event as everybody within its 80 m is
      for {id, dx} <- [{7_702, 10.0}, {7_703, 20.0}] do
        enter(zone, connection(), id: id, position: near(stand(d), dx), health: 100_000_000)
      end

      await_packet(:server_public_event_start, 5_000)
      unit = snowtron(zone, d)
      assert eventually(fn -> match?(%{733 => %{members: 3}}, public_events(zone)) end, 5_000)
      assert eventually(fn -> meter(zone, 4868) == {40, 40} end, 5_000)

      for _ <- 1..39, do: throw_snowball(zone, player, unit)
      assert eventually(fn -> meter(zone, 4868) == {1, 40} end, 5_000)
      assert %{733 => %{status: :active}} = public_events(zone)

      throw_snowball(zone, player, unit)

      assert eventually(
               fn -> match?(%{733 => %{status: :success}}, public_events(zone)) end,
               5_000
             )

      assert script_errors(zone) == []
    end

    test "a second player's first hit raises the running meter, and doesn't fill it again" do
      zone = event_zone()
      d = Definitions.get(733)
      first = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)

      second =
        enter(zone, connection(), id: 7_702, position: near(stand(d), -3.0), health: 100_000_000)

      await_packet(:server_public_event_start, 5_000)
      unit = snowtron(zone, d)
      assert eventually(fn -> meter(zone, 4868) == {40, 40} end, 5_000)

      for _ <- 1..15, do: throw_snowball(zone, first, unit)
      assert eventually(fn -> meter(zone, 4868) == {25, 40} end, 5_000)

      # the 15 points stay off: what is left and the maximum grow alike, by the share of the time left
      throw_snowball(zone, second, unit)
      assert eventually(fn -> match?({_, max} when max > 40, meter(zone, 4868)) end, 5_000)
      {left, max} = meter(zone, 4868)
      assert max in 58..60
      assert left == max - 16

      # neither raises it again
      throw_snowball(zone, second, unit)
      throw_snowball(zone, first, unit)
      assert eventually(fn -> meter(zone, 4868) == {max - 18, max} end, 5_000)
      assert script_errors(zone) == []
    end

    test "the snowball's button goes when the player walks out of the ring, comes back with them, and goes at the end" do
      zone = event_zone()
      d = Definitions.get(733)
      player = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)
      assert await_button_change() == {80_191, 4809, 1}

      {x, y, z} = d.anchor
      Instance.player_moved(zone, player, {x + 130.0, y, z}, {0.0, 0.0, 0.0})
      assert await_button_change() == {80_191, 4809, 0}
      await_packet(:server_public_event_leave, 3_000)

      Instance.player_moved(zone, player, near(stand(d)), {0.0, 0.0, 0.0})
      assert await_button_change() == {80_191, 4809, 1}

      :ok = trigger(zone, "SnowtronSmash", :on_timer, [:leave, nil])
      assert await_button_change() == {80_191, 4809, 0}
      await_packet(:server_public_event_end, 6_000)
      assert script_errors(zone) == []
    end

    test "a run ends with Winterfest: no result and no pay, and the button goes" do
      zone = event_zone()
      d = Definitions.get(733)
      player = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)
      assert await_button_change() == {80_191, 4809, 1}
      unit = snowtron(zone, d)
      throw_snowball(zone, player, unit)

      LiveEvents.override("winterfest", :off)
      assert await_button_change() == {80_191, 4809, 0}
      await_packet(:server_public_event_leave, 3_000)

      assert eventually(
               fn -> not match?(%{733 => %{status: :active}}, public_events(zone)) end,
               3_000
             )

      refute_receive {:sent, :server_public_event_end, _, _}, 1_500
      refute_received {:sent, :server_experience_gained, _, _}
      assert script_errors(zone) == []
    end

    test "a festival switched off leaves an event of a whole instance alone: the SuperMall ends its visits itself" do
      # the mall's event names its festival and is a whole instance's
      assert %{live_event: "supermall", scope: :instance} = Definitions.get(679)

      d = Definitions.get(733) |> soon() |> Map.put(:scope, :instance)
      zone = zone([d])
      enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)

      LiveEvents.override("winterfest", :off)
      # (longer than the two ticks that would end it)
      refute_receive {:sent, :server_public_event_leave, _, _}, 2_500
      assert %{733 => %{status: :active, members: 1}} = public_events(zone)
    end

    test "a wrong music id is told once, as the zone loads" do
      d = Definitions.get(733) |> soon() |> Map.put(:music, 999_999_999)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          zone = zone([d])
          enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
          await_packet(:server_public_event_start, 5_000)
          assert eventually(fn -> match?(%{733 => %{members: 1}}, public_events(zone)) end, 5_000)
        end)

      assert length(String.split(log, "Spell4 999999999, is no spell")) == 2
    end

    test "the music is a member's: from joining, also late, to leaving, and off with the festival" do
      zone = event_zone()
      d = Definitions.get(733)
      {x, y, z} = d.anchor
      player = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)

      # in the same zone, far from the ring
      far = enter(zone, connection(), id: 7_702, position: {x + 1_700.0, y, z}, health: 100_000_000)

      await_packet(:server_public_event_start, 5_000)
      assert eventually(fn -> music_aura?(zone, player) != nil end, 5_000)
      assert music_aura?(zone, far) == nil

      # the far one comes to the ring during the run, the first one leaves it
      Instance.player_moved(zone, far, near(stand(d)), {0.0, 0.0, 0.0})
      Instance.player_moved(zone, player, {x + 130.0, y, z}, {0.0, 0.0, 0.0})
      assert eventually(fn -> music_aura?(zone, far) != nil end, 5_000)
      assert eventually(fn -> music_aura?(zone, player) == nil end, 5_000)

      LiveEvents.override("winterfest", :off)
      assert eventually(fn -> music_aura?(zone, far) == nil end, 5_000)
      assert script_errors(zone) == []
    end

    test "a member who dies in the ring has the music again on standing up" do
      zone = event_zone()
      d = Definitions.get(733)
      {x, y, z} = d.anchor
      member = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      outside = enter(zone, connection(), id: 7_702, position: {x + 1_700.0, y, z})
      await_packet(:server_public_event_start, 5_000)
      assert eventually(fn -> music_aura?(zone, member) != nil end, 5_000)

      for player <- [member, outside],
          do: assert({:ok, :killed} = Instance.death_admin(zone, player, :kill))

      assert eventually(fn -> music_aura?(zone, member) == nil end, 5_000)
      for player <- [member, outside], do: Instance.death_admin(zone, player, :revive)

      assert eventually(fn -> music_aura?(zone, member) != nil end, 3_000),
             "the member who died and stood up in the ring has no music"

      # who stands up elsewhere in the zone gets none
      assert {:ok, %{health: health}} = Instance.get_entity(zone, outside)
      assert health > 0
      assert music_aura?(zone, outside) == nil

      # and it goes with the run, once and for all
      :ok = trigger(zone, "SnowtronSmash", :on_timer, [:leave, nil])
      assert eventually(fn -> music_aura?(zone, member) == nil end, 5_000)
      assert script_errors(zone) == []
    end

    # The dead become members by where their body lies (a ghost's steps don't move it): in the ring before the run.
    test "a player who lies dead in the ring as a run begins has the music on standing up" do
      d = Definitions.get(733)
      # (its own timer is minutes away: the run begins when this test says so)
      zone = event_zone(d)
      player = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)

      assert :ok = Instance.activity(zone, {:start, 733, :gm})
      assert eventually(fn -> match?(%{733 => %{members: 1}}, public_events(zone)) end, 3_000)

      # (longer than two of the event's ticks)
      refute eventually(fn -> music_aura?(zone, player) != nil end, 2_500),
             "the event's music plays for a dead player"

      Instance.death_admin(zone, player, :revive)

      assert eventually(fn -> music_aura?(zone, player) != nil end, 3_000),
             "the player who lay dead as the run began and stood up in the ring has no music"

      assert script_errors(zone) == []
    end

    test "a won run ends and pays once, whatever is thrown after it" do
      zone = event_zone()
      d = Definitions.get(733)
      player = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)
      unit = snowtron(zone, d)
      assert eventually(fn -> meter(zone, 4868) == {40, 40} end, 5_000)

      for _ <- 1..45, do: throw_snowball(zone, player, unit)

      await_packet(:server_experience_gained, 6_000)
      assert %{733 => %{status: :success}} = public_events(zone)
      refute_receive {:sent, :server_experience_gained, _, _}, 1_500
      assert script_errors(zone) == []
    end

    test "a snowball takes a point off the meter the pilot objective shows, to the last one" do
      zone = event_zone()
      d = Definitions.get(733)
      player = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)

      unit = snowtron(zone, d)
      max = BezgelorWorld.Scripts.SnowtronSmash.health()

      # the pilot objective (type 21 ResourcePool) opens full, at the Snowtron's health
      assert eventually(fn -> meter(zone, 4868) == {max, max} end, 5_000)

      throw_snowball(zone, player, unit)
      assert eventually(fn -> meter(zone, 4868) == {max - 1, max} end, 5_000)

      # the client's tracker is told: the status update carries what is left of the meter
      assert await_objective_update(4868) == {4868, max - 1, max}

      for _ <- 1..(max - 2) do
        throw_snowball(zone, player, unit)
      end

      assert eventually(fn -> meter(zone, 4868) == {1, max} end, 5_000)
      throw_snowball(zone, player, unit)

      # the last hit succeeds the pilot objective and wins the event
      await_packet(:server_public_event_end, 6_000)
      assert %{733 => %{status: :success}} = public_events(zone)

      assert eventually(
               fn -> creatures_of(zone, @snowtron_illium, stand(d), 40.0) == [] end,
               3_000
             )

      assert script_errors(zone) == []
    end

    test "nobody boards it: the client is offered no seat, and a board it sends all the same is refused" do
      alias BezgelorWorld.Zone.VehicleSeats

      # the client's rows make it a vehicle with a seat for a pilot
      for id <- [@snowtron_illium, @snowtron_thayd] do
        {:ok, row} = BezgelorData.Store.get_creature_full(id)
        assert row[:CreationTypeEnum] in [3, 9]

        assert {:ok, %{numberPilots: 1}} =
                 BezgelorData.Store.get_unit_vehicle(row[:unitVehicleId])

        assert VehicleSeats.vehicle(id) == nil
        assert VehicleSeats.mark(%{creature_id: id}, id) == %{creature_id: id}
      end

      zone = event_zone()
      d = Definitions.get(733)
      player = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)
      unit = snowtron(zone, d)

      Instance.board_vehicle(zone, player, unit.entity.guid, 3, 0)
      refute_receive {:sent, :server_vehicle_passenger_add, _, _}, 1_500
      assert script_errors(zone) == []
    end

    test "an ordinary blow does not move the meter: the Snowtron takes no damage as a creature" do
      zone = event_zone()
      d = Definitions.get(733)
      player = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)
      unit = snowtron(zone, d)
      max = BezgelorWorld.Scripts.SnowtronSmash.health()

      # the event's unit takes no damage as a creature: it is a passive, invulnerable event unit
      assert {:error, :invulnerable} = damage(zone, unit.entity.guid, player, 1_000)
      assert eventually(fn -> meter(zone, 4868) == {max, max} end, 5_000)
      assert script_errors(zone) == []
    end

    test "a player's own cast of Toss Snowball starts, and the hit it lands drains the meter" do
      zone = event_zone()
      d = Definitions.get(733)
      player = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)
      unit = snowtron(zone, d)
      max = BezgelorWorld.Scripts.SnowtronSmash.health()

      assert eventually(fn -> meter(zone, 4868) == {max, max} end, 5_000)

      # the client's cast of the spell: its ServerSpellStart goes out as the 0.25 s cast begins
      :ok =
        Instance.cast_spell(zone, player, %{
          spell4_id: 80_191,
          target_id: unit.entity.guid,
          client_cast_id: 1
        })

      await_spell_start(80_191)

      assert eventually(fn -> meter(zone, 4868) == {max - 1, max} end, 5_000)
      assert await_objective_update(4868) == {4868, max - 1, max}
      assert script_errors(zone) == []
    end

    test "a snowball's hit is credited to the player who threw it" do
      zone = event_zone()
      d = Definitions.get(733)
      player = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)
      unit = snowtron(zone, d)

      throw_snowball(zone, player, unit)

      # the objective's credit, as a kill of an event unit's is: the medal at the end is the share of
      # the work (PublicEvent.add_contribution/3)
      assert eventually(
               fn ->
                 case public_events(zone) do
                   %{733 => %{contributions: contributions}} ->
                     map_size(contributions) == 1 and
                       Enum.any?(contributions, fn {_, c} -> c > 0 end)

                   _ ->
                     false
                 end
               end,
               5_000
             )

      assert script_errors(zone) == []
    end

    test "the five minutes run out: the Snowtron leaves and the event is lost" do
      zone = event_zone()
      d = Definitions.get(733)
      enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)
      _unit = snowtron(zone, d)

      # its own departure timer, the client's 300000 ms countdown (fire it here, not wait 5 minutes)
      :ok = trigger(zone, "SnowtronSmash", :on_timer, [:leave, nil])

      await_packet(:server_public_event_end, 6_000)
      assert %{733 => %{status: :failure}} = public_events(zone)

      assert eventually(
               fn -> creatures_of(zone, @snowtron_illium, stand(d), 40.0) == [] end,
               3_000
             )

      assert script_errors(zone) == []
    end

    test "the Snowtron casts Speed Boost but never Ice Blast, even on a stray blast timer" do
      zone = event_zone()
      d = Definitions.get(733)
      enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)
      _unit = snowtron(zone, d)

      :ok = trigger(zone, "SnowtronSmash", :on_timer, [:blast, nil])
      :ok = trigger(zone, "SnowtronSmash", :on_timer, [:boost, nil])

      start = await_spell_start([80_189, 80_267])
      {:ok, _cast, reader} = PacketReader.read_uint32(PacketReader.new(start))
      {:ok, spell, _} = PacketReader.read_bits(reader, 18)
      assert spell == 80_189
      refute :blast in script(zone, "SnowtronSmash").timers
      assert script_errors(zone) == []
    end
  end

  describe "the ResourcePool objective (type 21)" do
    # A ResourcePool the engine drives without any Snowtron: a unit of the event's own, drained hit by
    # hit. The rule is the engine's, not the Snowtron's (the registry's type 21 has no other consumer).
    test "a pool opens full, drain/4 takes points off it down to 0 and it succeeds there" do
      d = Definitions.get(733)
      {event, _out} = PublicEvent.new(EventData.template(733), d, 0)
      {event, _out} = PublicEvent.activate(event, 4868, 0, 12)

      assert %{
               def: %{type: :resource_pool},
               count: 12,
               dynamic_max: 12,
               health: {12, 12},
               status: :active
             } =
               event.objectives[4868]

      {event, []} = PublicEvent.drain(event, 4868, 5, 1)

      assert %{health: {7, 12}, count: 7, dynamic_max: 12, status: :active} =
               event.objectives[4868]

      {event, out} = PublicEvent.drain(event, 4868, 7, 2)
      assert %{health: {0, 12}, count: 0} = event.objectives[4868]
      assert Enum.any?(out, &match?({:transition, {:objective, 4868, :succeeded, 0}}, &1))

      # an objective that is no pool drains nothing, and neither does one that already succeeded
      assert {_, []} = PublicEvent.drain(event, 4809, 1, 3)
      assert {_, []} = PublicEvent.drain(event, 424_242, 1, 3)
    end

    test "raise_pool/4 makes a running pool bigger: what was taken off stays off" do
      d = Definitions.get(733)
      {event, _out} = PublicEvent.new(EventData.template(733), d, 0)

      # a pool that isn't open stays as it is
      closed = %{
        event
        | objectives: Map.update!(event.objectives, 4868, &%{&1 | status: :inactive})
      }

      assert {^closed, []} = PublicEvent.raise_pool(closed, 4868, 8, 1)

      {event, _out} = PublicEvent.activate(event, 4868, 0, 12)
      {event, []} = PublicEvent.drain(event, 4868, 5, 1)
      {event, []} = PublicEvent.raise_pool(event, 4868, 8, 2)

      assert %{count: 15, dynamic_max: 20, health: {15, 20}, ratio: 0.75} =
               event.objectives[4868]

      # nothing to add, and an objective that is no pool: unchanged
      assert {^event, []} = PublicEvent.raise_pool(event, 4868, 0, 3)
      assert {^event, []} = PublicEvent.raise_pool(event, 4809, 8, 3)

      {event, _out} = PublicEvent.drain(event, 4868, 15, 4)
      assert %{status: :succeeded, count: 0} = event.objectives[4868]
    end

    test "a hit on the unit the pool names moves the meter with it, without any script" do
      d = Definitions.get(733)
      {event, _out} = PublicEvent.new(EventData.template(733), d, 0)
      {event, _out} = PublicEvent.activate(event, 4868, 0)

      {event, _out} =
        PublicEvent.add_unit(event, 9001, 4868, %{
          creature_id: 70_852,
          health: 40,
          max_health: 40,
          spawned: true
        })

      event = PublicEvent.damaged(event, 77_701, 9001, 4, {36, 40})
      assert %{health: {36, 40}, count: 36, dynamic_max: 40, ratio: 0.9} = event.objectives[4868]

      assert %{status: :active, count: 36, dynamic_max: 40} =
               PublicEvent.objective_view(event, event.objectives[4868], 1).status
    end

    test "its status reaches the client as the meter's Count and DynamicMax" do
      d = Definitions.get(733)
      {event, _out} = PublicEvent.new(EventData.template(733), d, 0)
      {event, _out} = PublicEvent.activate(event, 4868, 0, 40)
      {event, []} = PublicEvent.drain(event, 4868, 10, 1)

      o = event.objectives[4868]

      assert %{status: :active, count: 30, dynamic_max: 40, ratio: 0.75} =
               PublicEvent.objective_view(event, o, 1).status

      assert %{health: {30, 40}, count: 30} = o
    end
  end

  describe "the Snowtron the festival stands in the ring" do
    setup do
      LiveEvents.override("winterfest", :on)
      :ok
    end

    # In Illium and Thayd the Snowtron stands in the ring all Winterfest long
    # (`designed_live_event_spawns.json`), and the event claims that unit instead of spawning its own
    # (`PublicEvent.twin/3`). The unit's script has run its on_add_to_map long before the event begins,
    # so the event's own start and end are what arm and disarm the Snowtron.
    defp standing_zone(d) do
      start_zone(
        public_events: [delayed(d)],
        scripts: [
          {:map, :all, BezgelorWorld.PublicEvent.SnowtronSmashTest.Standing,
           %{creature_id: @snowtron_illium, at: placed(@illium, @snowtron_illium)}},
          {:creature, [70_852, 70_853], BezgelorWorld.Scripts.SnowtronSmash, nil},
          {:spell, [80_191], BezgelorWorld.Scripts.SnowtronSnowball, nil}
        ]
      )
    end

    test "the event claims the standing unit: its meter opens, and the unit stays after a lost run" do
      d = Definitions.get(733) |> soon()
      zone = standing_zone(d)
      player = enter(zone, connection(), position: near(stand(d)), health: 100_000_000)

      # the festival's unit stands there with no event running
      [unit] = eventually(fn -> creatures_of(zone, @snowtron_illium, stand(d), 40.0) end, 3_000)
      assert public_events(zone) == %{}

      await_packet(:server_public_event_start, 5_000)

      # the event holds the standing unit (one unit, the one it did not spawn) and its meter opens full
      assert %{733 => %{units: 1}} = public_events(zone)
      assert eventually(fn -> meter(zone, 4868) == {40, 40} end, 5_000)
      assert [held] = creatures_of(zone, @snowtron_illium, stand(d), 40.0)
      assert held.entity.guid == unit.entity.guid

      # the event's own music, Spell4 83876, on the member while the run lasts
      assert eventually(fn -> music_aura?(zone, player) != nil end, 5_000)

      # a lost run hands the unit back to the festival instead of taking it away
      :ok = trigger(zone, "SnowtronSmash", :on_timer, [:leave, nil])
      await_packet(:server_public_event_end, 6_000)
      assert %{733 => %{status: :failure}} = public_events(zone)
      assert [%{entity: %{guid: kept}}] = creatures_of(zone, @snowtron_illium, stand(d), 40.0)
      assert kept == unit.entity.guid
      assert eventually(fn -> music_aura?(zone, player) == nil end, 3_000)
      assert script_errors(zone) == []
    end

    test "a run's hits and timers belong to that run, not to the next one" do
      d = Definitions.get(733) |> soon()
      zone = standing_zone(d)
      enter(zone, connection(), position: near(stand(d)), health: 100_000_000)
      await_packet(:server_public_event_start, 5_000)

      [unit] = creatures_of(zone, @snowtron_illium, stand(d), 40.0)
      throw_snowball(zone, player_guid(), unit)
      assert eventually(fn -> meter(zone, 4868) == {39, 40} end, 5_000)

      :ok = trigger(zone, "SnowtronSmash", :on_timer, [:leave, nil])
      await_packet(:server_public_event_end, 6_000)

      assert [%{entity: %{health: 40, max_health: 40}}] =
               creatures_of(zone, @snowtron_illium, stand(d), 40.0)

      # the next run opens a fresh meter at the Snowtron's health, and its first snowball takes one
      # point off it (a carried-over count would leave it short of its maximum)
      assert :ok = activity(zone, {:start, 733, :gm})
      assert eventually(fn -> match?(%{status: :active}, public_events(zone)[733]) end, 5_000)
      assert eventually(fn -> meter(zone, 4868) == {40, 40} end, 5_000)
      throw_snowball(zone, player_guid(), unit)
      assert eventually(fn -> meter(zone, 4868) == {39, 40} end, 5_000)

      assert :ok = activity(zone, {:stop, 733, :reset})
      await_packet(:server_public_event_leave, 3_000)

      assert [%{entity: %{health: 40, max_health: 40}}] =
               creatures_of(zone, @snowtron_illium, stand(d), 40.0)

      assert script_errors(zone) == []
    end
  end

  # The zone's player info (the test player's auras are here).
  defp zone_state(zone) do
    {world_id, instance_id} = zone
    :sys.get_state(BezgelorWorld.Zone.Instance.via_tuple(world_id, instance_id))
  end

  # The event's music (Spell4 83876) as an aura on the player, or nil.
  defp music_aura?(zone, guid) do
    zone_state(zone).player_info
    |> get_in([guid, :auras])
    |> Kernel.||(%{})
    |> Enum.find_value(fn {_id, aura} ->
      if aura.spell4_id == 83_876, do: aura
    end)
  end

  # An objective's meter as the zone holds it: `{left, required}` (a ResourcePool's count and maximum).
  defp meter(zone, objective_id) do
    with %{733 => %{objective_states: states}} <- public_events(zone),
         %{status: :active, count: left, required: max} when max > 0 <-
           Enum.find(states, &(&1.id == objective_id)) do
      {left, max}
    else
      _ -> nil
    end
  end

  # What an objective's status update tells the client: `{objective_id, count, dynamic_max}`.
  defp await_objective_update(objective_id, timeout \\ 5_000) do
    receive do
      {:sent, :server_public_event_objective_update, data, verdict} ->
        assert verdict == :ok, "objective update rejected by the client: #{inspect(verdict)}"
        {:ok, id, reader} = PacketReader.read_bits(PacketReader.new(data), 15)
        {:ok, status, r} = PacketReader.read_bits(reader, 32)
        {:ok, count, r} = PacketReader.read_bits(r, 32)
        {:ok, dynamic_max, _} = PacketReader.read_bits(r, 32)
        assert status == 1, "an active objective"

        if id == objective_id,
          do: {id, count, dynamic_max},
          else: await_objective_update(objective_id, timeout)

      {:sent, other, _data, verdict} ->
        assert verdict == :ok, "#{other} rejected by the client: #{inspect(verdict)}"
        await_objective_update(objective_id, timeout)
    after
      timeout -> flunk("no objective update for #{objective_id} within #{timeout} ms")
    end
  end

  # The next change of a button on the event tracker: `{spell, objective, 1 for added or 0 for removed}`.
  defp await_button_change do
    data = await_packet(:server_quest_spell_shortcut, 6_000)
    {:ok, spell, reader} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, 3, reader} = PacketReader.read_bits(reader, 3)
    {:ok, objective, reader} = PacketReader.read_uint32(reader)
    {:ok, add, _} = PacketReader.read_bits(reader, 1)
    {spell, objective, add}
  end

  defp near({x, y, z}, dx \\ 3.0, dz \\ 3.0), do: {x + dx, y, z + dz}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
