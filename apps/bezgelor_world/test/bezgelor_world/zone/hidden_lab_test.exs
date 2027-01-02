defmodule BezgelorWorld.Zone.HiddenLabTest do
  @moduledoc """
  "The Hidden Lab" (7748, Exile) and "Fortuitous Discovery" (7749, Dominion) on Farside send a player into Exo-Lab 13,
  and nothing led there.

  Their directions (QuestDirection 388 and 389) end, for a player outside the lab, at WorldLocation2 31777: a disc of
  cracked ground in the Arid Sands, the client's map prop 2367353. The Sinkhole (Creature2 38879, "Sinkhole Door -
  Farside Tract 1 - Exo-Lab 3") is the door unit of that disc. A recording of the live game shows it there, used by
  nobody (https://www.youtube.com/watch?v=-5oc_9RqHXs&t=89s). It breaks as the Unstable Ground of Malgrave does
  (`Scripts.UnstableGround`), and the hole under it carries who is in it to the lab's landing (WorldLocation2 30861).
  The pad inside (WorldLocation2 42091, the exit marker of the lab's zone) leads to 30862, beside the disc.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.UnstableGround
  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.{FallDamage, Instance, TeleporterHooks}

  @moduletag timeout: 300_000

  @exile 167
  @dominion 166

  @farside 1421
  @arid_sands 2029
  @lab 2168
  @quests [7748, 7749]

  @sinkhole 38_879
  @prop 2_367_353
  @middle {4003.04, -951.2, -1564.86}

  # Read from the client's map: the closed disc's top, the bowl under it in the middle and where it is 5 m out, and the
  # ground beside the disc.
  @on_the_disc {4004.0, -950.8, -1564.0}
  @bottom {4003.04, -966.2, -1564.86}
  @beside {4003.0, -950.3, -1546.0}

  @landing {4540.457, -1379.149, -1421.85}
  @pad {4541.027, -1375.437, -1404.422}
  @outside {4001.437, -950.224, -1547.207}

  @pit "exo-lab-13-sinkhole:pit"
  @out "wl42091-wl30862:out"

  describe "the data" do
    test "the hole leads to the lab's landing, and the lab's pad out to the ground beside the disc" do
      pit = Teleporters.get(@pit)
      out = Teleporters.get(@out)
      assert pit, "nothing carries a player out of the hole under the Sinkhole into Exo-Lab 13"
      assert out, "no teleporter leads out of Exo-Lab 13"

      for t <- [pit, out] do
        assert t.rule == "designed" and t.world_id == @farside and t.quests == @quests
        assert t.reverse == nil and t.one_way
      end

      assert_near(pit.to.position, @landing)
      assert pit.to.world_id == @farside and pit.to.world_zone == @lab
      assert pit.plain, "a fall is not an Eldan Teleporter: it has none of its effects"

      assert_near(out.position, @pad)
      assert_near(out.to.position, @outside)
      assert out.to.world_id == @farside and out.to.world_zone == @arid_sands
    end

    test "neither end is a way back: who lands at the one stands in no trigger" do
      pads = Teleporters.for_world(@farside)
      assert Teleporters.inside(pads, @bottom) != []
      assert Teleporters.inside(pads, @landing) == []
      assert Teleporters.inside(pads, @outside) == []
    end

    # The disc's top lies at -950.95 at its lowest, and the ground round it, within 20 m, at -951.2.
    test "nobody on the closed disc or beside it is in the hole" do
      pads = Teleporters.for_world(@farside)
      {x, _, z} = @middle

      for r <- 0..20, a <- 0..355//5, y <- [-950.2, -950.95, -951.2] do
        at = {x + r * :math.cos(a * :math.pi() / 180), y, z + r * :math.sin(a * :math.pi() / 180)}

        assert Teleporters.inside(pads, at) == [],
               "the hole carries a player who stands at #{inspect(at)}"
      end
    end

    # The bottom is 15 m down: with the 500 ms of a pad the loading screen came 1.4 s after the cast, in mid-air. Filmed in
    # Malgrave it comes 2.3 to 2.8 s after (`UnstableGround`).
    test "the hole lets the fall end first; every other teleporter carries after half a second" do
      others =
        for {_world, pads} <- Teleporters.all(),
            pad <- pads,
            Teleporters.carry_delay_ms(pad) != 500,
            uniq: true,
            do: {pad.id, Teleporters.carry_delay_ms(pad)}

      assert others == [{@pit, 1_400}]
    end
  end

  # A door is the one type of `designed_scenery.json` the client cannot be sent as another: a door sent as an NPC stands
  # on its prop and never opens.
  describe "doors in the designed data" do
    test "the Sinkhole stays a door, and no other designed unit becomes one" do
      named =
        for file <- ["designed_scenery.json", "designed_spawns.json"],
            %{"entity_type" => 4} = e <- read(file)["spawns"],
            do: {e["world_id"], e["creature_id"]}

      assert named == [{@farside, @sinkhole}]

      door = ServerEntityCreate.door_type()

      doors =
        for world <-
              read("designed_scenery.json")["spawns"] |> Enum.map(& &1["world_id"]) |> Enum.uniq(),
            %{entity_type: ^door} = s <- BezgelorWorld.DesignedSpawns.for_world(world),
            do: {world, s.creature_id}

      assert doors == [{@farside, @sinkhole}]
    end
  end

  describe "the Sinkhole" do
    setup do
      {:ok, zone: farside()}
    end

    test "stands shut on the map's disc", %{zone: zone} do
      {unit, creature} = sinkhole(zone)
      create = ServerEntityCreate.from_creature(creature)
      assert create.entity_type == ServerEntityCreate.door_type()
      assert create.active_prop_id == @prop
      refute open?(zone, unit)
    end

    # The client's tables ask for nothing but a player (prerequisite 1050): no quest, no side.
    for {side, faction} <- [exile: @exile, dominion: @dominion] do
      test "#{side}: who uses it breaks it, falls, and comes to the lab without a quest", %{
        zone: zone
      } do
        {unit, _} = sinkhole(zone)
        guid = arrive(zone, @on_the_disc, unquote(faction))

        # Standing and walking on it does nothing.
        refute_receive {:teleport_to, _}, 800
        refute open?(zone, unit)

        Instance.activate_unit(zone, guid, unit, :cast, 1)
        assert wait_until(fn -> open?(zone, unit) end, 8_000), "the floor did not break"
        refute_received {:teleport_to, _}

        fall(zone, guid)
        assert_carried(@landing, @lab)

        # Once: the floor of Malgrave moves its user 2.2 s after the cast, this one's hole has done it.
        refute_receive {:teleport_to, _}, 2_500
      end
    end

    test "takes in who stands on it as another breaks it, and who comes while it is open", %{
      zone: zone
    } do
      {unit, _} = sinkhole(zone)
      user = arrive(zone, @on_the_disc, @exile)
      bystander = arrive(zone, shift(@on_the_disc, 4.0), @dominion)
      later = arrive(zone, @beside, @exile)

      Instance.activate_unit(zone, user, unit, :cast, 1)
      assert wait_until(fn -> open?(zone, unit) end, 8_000)

      for guid <- [user, bystander] do
        fall(zone, guid)
        assert_carried(@landing, @lab)
      end

      # At the rim nobody reaches the unit (its spell reaches 5 m): who jumps in uses nothing.
      refute_receive {:teleport_to, _}, 800
      fall(zone, later)
      assert_carried(@landing, @lab)
    end

    # From a jump over the disc, 17 m: 2 m more than a fall may be, 5 % of the health.
    # (A server without the terrain of Farside counts no fall; the test of the fall below brings a ground of its own.)
    test "who lands on the bottom keeps their health, and is carried 1.4 s after falling in", %{
      zone: zone
    } do
      {x, bottom, z} = @bottom
      guid = enter_at(zone, {x, bottom + 17.0, z}, @exile)

      step = fn down ->
        move(zone, guid, {x, bottom + 17.0 - down, z})
        Process.sleep(100)
      end

      Enum.each([0.1, 1.5, 4.0, 7.0], step)
      refute_received {:teleport_to, _}
      before = health(zone, guid)
      fell_in = System.monotonic_time(:millisecond)
      Enum.each([10.0, 13.0, 16.0, 17.0, 17.0], step)
      refute_received {:teleport_to, _}
      assert health(zone, guid) == before

      assert_carried(@landing, @lab)
      assert System.monotonic_time(:millisecond) - fell_in >= 1_390
      assert health(zone, guid) == before
    end

    test "who jumps in after another is carried by a time of their own", %{zone: zone} do
      fell_in =
        for who <- [:first, :second], into: %{} do
          guid = enter_at(zone, @beside, @exile, witness(who))
          move(zone, guid, shift(@beside, 1.0))
          at = System.monotonic_time(:millisecond)
          fall(zone, guid)
          Process.sleep(700)
          {who, at}
        end

      for who <- [:first, :second] do
        assert_receive {^who, at, {:teleport_to, location}}, 3_000
        assert_near(location.position, @landing)
        assert (at - fell_in[who]) in 1_390..2_000, "#{who}: #{at - fell_in[who]} ms"
      end

      refute_receive {_who, _at, {:teleport_to, _}}, 800
    end

    test "who is in the hole as it closes, or signs in there, is carried too", %{zone: zone} do
      {unit, _} = sinkhole(zone)
      refute open?(zone, unit)
      enter_at(zone, @bottom, @exile) |> then(&move(zone, &1, shift(@bottom, 0.5)))
      assert_carried(@landing, @lab)
    end

    test "closes 30 s after its last use, not after an earlier one", %{zone: zone} do
      {unit, _} = sinkhole(zone)
      hold_timers(zone, script(zone, "UnstableGround").id)
      assert UnstableGround.open_ms() == 30_000
      guid = arrive(zone, @on_the_disc, @exile)

      for uses <- 1..2 do
        Instance.activate_unit(zone, guid, unit, :cast, uses)
        assert wait_until(fn -> script_state(zone, "UnstableGround").uses == uses end, 8_000)
      end

      trigger(zone, "UnstableGround", :on_timer, [:close, 1])
      assert open?(zone, unit), "the first use's timer closed the floor under the second"
      trigger(zone, "UnstableGround", :on_timer, [:close, 2])
      assert wait_until(fn -> not open?(zone, unit) end, 2_000)
    end
  end

  test "the fall into the hole takes no health" do
    guid = 7
    {x, bottom, z} = @bottom
    ground = fn _x, _z -> bottom end

    entity = %BezgelorCore.Entity{
      guid: guid,
      type: :player,
      health: 100,
      max_health: 58_600,
      level: 50
    }

    state = %{
      zone_id: @farside,
      entities: %{guid => entity},
      player_info: %{guid => %{teleporters: MapSet.new()}}
    }

    hit = fn state, _guid, amount -> send(self(), {:fall_cost, amount}) && state end

    # From a jump over the disc to the bottom, 17 m at up to 30 m/s, 100 ms a step: 2 m more than a fall may be.
    steps =
      for down <- [0.0, 1.5, 4.0, 7.0, 10.0, 13.0, 16.0, 17.0], do: {x, bottom + 17.0 - down, z}

    descend = fn exempt? ->
      steps
      |> Enum.with_index()
      |> Enum.reduce(state, fn {position, i}, acc ->
        acc = if exempt?, do: TeleporterHooks.fall_exempt(acc, guid, position), else: acc
        FallDamage.moved(acc, guid, position, 1_000 + i * 100, ground, hit)
      end)
    end

    # The same fall where no hole catches it takes more than this player has.
    descend.(false)
    assert_received {:fall_cost, cost}
    assert cost > 0

    descend.(true)
    refute_received {:fall_cost, _}
  end

  describe "the way out" do
    setup do
      {:ok, zone: farside()}
    end

    for {side, faction} <- [exile: @exile, dominion: @dominion] do
      test "#{side}: who came in by the hole walks onto the pad and stands beside the disc", %{
        zone: zone
      } do
        guid = arrive(zone, @landing, unquote(faction))
        refute_receive {:teleport_to, _}, 800

        move(zone, guid, @pad)
        assert_carried(@outside, @arid_sands)
      end
    end

    # A group's summon or a sign-in can set a player down anywhere in the lab, on the pad itself too.
    test "who came into the lab by other means leaves by it, also from on the pad", %{zone: zone} do
      guid = enter_at(zone, @pad, @dominion)
      move(zone, guid, shift(@pad, 0.5))
      refute_receive {:teleport_to, _}, 800

      move(zone, guid, shift(@pad, 9.0))
      move(zone, guid, @pad)
      assert_carried(@outside, @arid_sands)
    end
  end

  # Farside with the units round the disc laid down: an enemy near it would break the 2 s cast.
  defp farside do
    zone =
      start_zone(
        world_id: @farside,
        instance_id: 860_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts: [{:creature, [@sinkhole], UnstableGround, nil}]
      )

    for %{entity: %{guid: guid, creature_id: id}} <-
          Instance.creatures_in_range(zone, @middle, 90.0),
        id != @sinkhole,
        do: :ok = Instance.update_creature(zone, guid, &lay_down/1)

    zone
  end

  defp lay_down(%{ai: %{} = ai} = creature), do: %{creature | ai: %{ai | state: :dead}}
  defp lay_down(creature), do: creature

  defp sinkhole(zone) do
    units = creatures_of(zone, @sinkhole, @middle, 5.0)

    assert length(units) == 1,
           "#{length(units)} Sinkholes stand on the disc of cracked ground, not one"

    [%{entity: %{guid: guid}} = creature] = units
    {guid, creature}
  end

  defp open?(zone, unit), do: Instance.get_creature(zone, unit)[:door_open] == true

  defp enter_at(zone, position, faction, conn \\ connection()) do
    enter(zone, conn,
      id: 76_000 + System.unique_integer([:positive]),
      position: position,
      character: [level: 33, faction_id: faction],
      health: 100_000
    )
  end

  # A connection of its own, which says who was told to go, and when.
  defp witness(who) do
    test = self()

    spawn_link(fn ->
      Stream.repeatedly(fn -> receive(do: (message -> message)) end)
      |> Enum.each(&send(test, {who, System.monotonic_time(:millisecond), &1}))
    end)
  end

  defp health(zone, guid) do
    {:ok, %{health: health}} = Instance.get_entity(zone, guid)
    health
  end

  # (A pad never fires at a player's first step in the zone: a player walks before they reach one.)
  defp arrive(zone, position, faction) do
    guid = enter_at(zone, position, faction)
    move(zone, guid, shift(position, 1.0))
    guid
  end

  # Down through the open floor, as the client reports it.
  defp fall(zone, guid),
    do:
      for(
        y <- [-952.0, -955.0, -959.0, -964.0, -966.2],
        do: move(zone, guid, put_elem(@bottom, 1, y))
      )

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
  end

  defp assert_carried(to, world_zone) do
    assert_receive {:teleport_to, location}, 3_000
    assert location.world_id == @farside and location.world_zone == world_zone
    assert_near(location.position, to)
  end

  defp assert_near({x, y, z} = at, {ex, ey, ez} = expected) do
    assert abs(x - ex) < 0.1 and abs(y - ey) < 0.1 and abs(z - ez) < 0.1,
           "#{inspect(at)} is not #{inspect(expected)}"
  end

  defp shift({x, y, z}, d), do: {x + d, y, z}

  defp read(file) do
    :code.priv_dir(:bezgelor_data)
    |> Path.join("data/" <> file)
    |> File.read!()
    |> Jason.decode!()
  end
end
