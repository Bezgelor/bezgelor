defmodule BezgelorWorld.Zone.UnfinishedQuestPlacesTest do
  @moduledoc """
  Quests that players hold and nobody could finish because a pad or a unit stood nowhere. Each test walks the step the
  holders are stuck on, in the zone that the world's own spawns and teleporters fill.

    * Pads (`eldan_teleporters.json`, rule `designed`): the floors of the Outer and Inner Core Chambers ("Shades of the
      Entity" 8354, Grimvault). The two pads before them are of `into_the_phagelabs_test.exs`.
    * Units: Commander Durek and Avra Darkos ("Gathering Support", 9707 and 9710, `designed_spawns.json`) and fifteen of the
      sixteen lanterns of "Protected Light" (8155, `designed_scenery.json`).

  Nothing we placed may stand on a pad.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.{DesignedSpawns, Faction, Teleporters}
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}

  @moduletag timeout: 300_000

  @exile 167
  @dominion 166
  @accepted 1
  @achieved 2
  @completed 3

  @grimvault 1061
  @alizar 51

  # The five pad pairs of 8354, by the name before ":in" and ":out" of their records.
  @pads ~w(outer-core-1 outer-core-2 outer-core-3 outer-core-4 inner-core)

  # A server builds its lookup tables when it starts (`BezgelorWorld.Warmup`; config/test.exs turns that off). Left
  # lazy, the zone builds them at the player's first zone report: Grimvault's challenges 658, 992, 994 and 995
  # ask for three indexes that each read every Creature2 row, and the quest step waits behind them.
  setup_all do
    BezgelorWorld.Warmup.run()
    :ok
  end

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  describe "the Outer and the Inner Core" do
    test "8354: the pads lead through the four floors to the Inner Core, and the six shades fall",
         %{
           id: id
         } do
      save(id, 8354, [0, 0, 0, 0, 0, 0])
      {zone, guid} = arrive(id, @grimvault, 33_429, @exile, 50)
      ride(zone, guid, 33_429, 33_438)
      ride(zone, guid, 33_437, 33_307)
      shade(zone, guid, id, 0, 41_867, 33_579)
      shade(zone, guid, id, 1, 41_874, 33_580)
      ride(zone, guid, 33_308, 33_446)
      shade(zone, guid, id, 2, 41_875, 33_581)
      shade(zone, guid, id, 3, 41_876, 33_582)
      ride(zone, guid, 33_447, 33_358)
      ride(zone, guid, 33_366, 33_431)
      ride(zone, guid, 33_432, 33_435)
      shade(zone, guid, id, 4, 41_877, 33_583)
      shade(zone, guid, id, 5, 41_878, 33_584)

      assert eventually(fn -> state(id, 8354) == @achieved end, 3_000),
             inspect(objectives(id, 8354))

      # The way out.
      for {from, to} <- [
            {33_435, 33_432},
            {33_431, 33_366},
            {33_358, 33_447},
            {33_446, 33_308},
            {33_307, 33_437}
          ],
          do: ride_back(zone, guid, from, to)
    end
  end

  describe "the pit under Floor 2's stepping stones" do
    @pit "outer-core-2-pit:up"
    @controls Path.expand("../../../../../tools/placement_check/controls.json", __DIR__)

    test "its teleporter lands on the floor at the start of Floor 2, off every pad" do
      pad = Teleporters.get(@pit)
      assert distance(pad.position, marker(40_334)) < 0.05
      assert {pad.provenance, pad.to.world_id, pad.reverse} == {"guess", @grimvault, nil}

      # Clear of every trigger, with the margin a pad needs to fire again: nobody is carried on.
      for {id, at, radius} <- pad_ends(@grimvault), id != @pit do
        assert distance(pad.to.position, at) > radius + Teleporters.rearm_margin(), id
      end

      # The way back to Floor 1 is a few steps off, and both of the floor's shades are still ahead.
      assert distance(pad.to.position, marker(33_446)) < 20.0

      for ahead <- [33_581, 33_582, 33_447],
          do: assert(distance(pad.to.position, marker(ahead)) > 30.0)

      # The floor under it is the client's: the placement check holds the spot as a control point.
      controls = @controls |> File.read!() |> Jason.decode!() |> Map.fetch!("controls")
      spot = Tuple.to_list(pad.to.position)

      assert Enum.any?(
               controls,
               &match?(%{"world" => 1061, "position" => ^spot, "expect" => "fine"}, &1)
             )
    end

    test "a player who fell in is carried out once and can go back to Floor 1", %{id: id} do
      {zone, guid} = arrive(id, @grimvault, 40_334, @exile, 50)
      flush_teleports()
      walk(zone, guid, beside(marker(40_334), 12.0), marker(40_334))
      assert_receive {:teleport_to, landing}, 5_000
      assert landing.position == Teleporters.get(@pit).to.position

      land(zone, guid, landing.position)
      ride_back(zone, guid, 33_446, 33_308)
    end
  end

  describe "what stands on the pads" do
    test "no designed unit stands on a teleporter pad, where players step on and land" do
      on_pads =
        for world <- Map.keys(DesignedSpawns.all()),
            {pad, at, radius} <- pad_ends(world),
            s <- DesignedSpawns.for_world(world),
            distance(List.to_tuple(s.position), at) <= radius,
            uniq: true,
            do: {pad, s.creature_id, s.quest_id}

      assert on_pads == []
    end

    test "both ends of the five pads of 8354 are known, no enemy of its players stands within 30 m of one, and nothing " <>
           "within reach of one attacks either side" do
      ends =
        for {pad, at, _radius} <- pad_ends(@grimvault),
            pad |> String.split(":") |> hd() |> Kernel.in(@pads),
            do: {pad, @grimvault, at}

      assert ends |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> length() == 10

      near = fn metres, sides ->
        for {pad, world, at} <- ends,
            s <- DesignedSpawns.for_world(world),
            enemy?(s, sides.(pad)),
            distance(List.to_tuple(s.position), at) < metres,
            do: {pad, s.creature_id, s.quest_id}
      end

      assert near.(30.0, &travellers/1) == []
      # (an aggressive creature notices a player at 15 m)
      assert near.(15.0 + Teleporters.radius(), fn _pad -> [@exile, @dominion] end) == []
    end

    test "nothing attacks a player who comes back out of the Divergence", %{id: id} do
      {zone, guid} = arrive(id, @grimvault, 33_429, @exile, 50)
      ride(zone, guid, 33_429, 33_438)
      ride_back(zone, guid, 33_438, 33_429)

      enemies =
        zone
        |> Instance.creatures_in_range(marker(33_429), 30.0, true)
        |> Enum.filter(&enemy?(&1.spawn_def, [@exile, @dominion]))

      assert Enum.map(enemies, & &1.entity.creature_id) == []
    end
  end

  describe "the Phagelabs" do
    test "8155: sixteen lanterns stand in Phagelab Level 1, and lighting them all is enough", %{
      id: id
    } do
      save(id, 8155, [0])
      {zone, guid} = arrive(id, @grimvault, 33_464, @exile, 50)
      lanterns = nearest(zone, 41_696, marker(34_722), radius(34_722))
      assert length(lanterns) == 16

      # Each lantern has a bit of its own: every one of them moves the step on.
      for lantern <- lanterns do
        before = saved(id, 8155)
        use_unit(zone, guid, lantern)

        assert eventually(fn -> saved(id, 8155) != before end, 10_000),
               "the lantern at #{inspect(lantern.entity.position)} counts nothing"
      end

      assert state(id, 8155) == @achieved
    end
  end

  describe "Gathering Support" do
    test "9707: Commander Durek takes the quest in, in Thayd", %{id: id} do
      save(id, 9707, [], @achieved)
      {zone, guid} = arrive(id, @alizar, 47_673, @exile, 50)
      hand_in(zone, guid, id, 9707, 66_066, 47_673)
    end

    test "9710: Avra Darkos takes the quest in, in the Lair of the Black Hoods", %{id: id} do
      for before <- [9707, 9708, 9709], do: save(id, before, [], @completed)
      save(id, 9710, [], @achieved)
      {zone, guid} = arrive(id, @alizar, 47_674, @exile, 50)
      hand_in(zone, guid, id, 9710, 66_072, 47_674)
    end
  end

  # -- steps ---------------------------------------------------------------------------------------------------

  # {pad, place, trigger radius} of both ends of every teleporter that starts or lands in `world`.
  defp pad_ends(world) do
    for t <- Teleporters.list(),
        {end_world, at} <- [{t.world_id, t.position}, {t.to && t.to.world_id, t.to_pad}],
        end_world == world and at != nil,
        do: {t.id, at, (Map.get(t, :radius) || Teleporters.radius()) / 1}
  end

  # Would the unit of this spawn definition start a fight with a player of one of these sides?
  defp enemy?(%{faction1: faction}, sides) when is_integer(faction),
    do: Enum.any?(sides, &(Faction.disposition(faction, &1) == :hostile))

  defp enemy?(_, _sides), do: false

  # The sides whose quests send a player to this pad.
  defp travellers(pad) do
    for quest <- Teleporters.get(pad).quests,
        {:ok, info} = Info.get(quest),
        faction <-
          ObjectiveRules.quest_factions(%{
            questPlayerFactionEnum: Info.field(info, :questPlayerFactionEnum)
          }),
        uniq: true,
        do: faction
  end

  # The player stands 12 m from a marker, in the world its units and pads fill.
  defp arrive(id, world, marker_id, faction, level) do
    zone =
      start_zone(
        world_id: world,
        instance_id: 860_000 + System.unique_integer([:positive]),
        load_timeout: 120_000
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: beside(marker(marker_id), 12.0),
        health: 5_000_000,
        character: [level: level, faction_id: faction]
      )

    collect_packets(200)
    {zone, guid}
  end

  # Walks onto the pad at marker `from`; the player is carried to marker `to` and stands there.
  defp ride(zone, guid, from, to) do
    flush_teleports()
    walk(zone, guid, beside(marker(from), 12.0), marker(from))

    receive do
      {:teleport_to, location} ->
        # (on the pod's floor: marker 33307 hangs 1.2 m over it)
        assert distance(location.position, marker(to)) < 1.3,
               "WorldLocation2 #{from} led to #{inspect(location.position)}, not to #{to}"

        land(zone, guid, location.position)
        location
    after
      5_000 -> flunk("the pad at WorldLocation2 #{from} carries nobody")
    end
  end

  defp ride_back(zone, guid, from, to), do: ride(zone, guid, from, to)

  # The teleport puts the player down (`BezgelorProtocol.Teleport`, the move within a world, tells the zone so): on a
  # pad, a few steps about it included, nobody is carried on. A pad's carry comes after `carry_delay_ms/0`.
  defp land(zone, guid, {x, y, z} = position) do
    Instance.player_relocated(zone, guid, position, {0.0, 0.0, 0.0})

    for {dx, dz} <- [{0.0, 0.0}, {2.0, 0.0}, {0.0, 3.0}, {-5.0, 0.0}, {0.0, 0.0}],
        do: move(zone, guid, {x + dx, y, z + dz})

    refute_receive {:teleport_to, _}, Teleporters.carry_delay_ms() + 300
  end

  defp hand_in(zone, guid, id, quest, receiver, location) do
    assert [unit | _] = nearest(zone, receiver, marker(location), 15.0),
           "Creature2 #{receiver} does not stand at WorldLocation2 #{location}"

    move(zone, guid, beside(unit.entity.position, 2.0))
    Instance.entity_interact(zone, guid, unit.entity.guid)
    Instance.quest_complete(zone, guid, quest, 0, false)

    assert eventually(fn -> state(id, quest) == @completed end, 3_000),
           "quest #{quest} was not taken in"
  end

  defp shade(zone, guid, id, index, creature, location) do
    assert [unit | _] = nearest(zone, creature, marker(location), 40.0),
           "no Creature2 #{creature}"

    kill(zone, guid, unit)
    collect(zone, guid)

    assert eventually(fn -> done(id, 8354, index) end, 5_000),
           "Creature2 #{creature} gave no essence: #{inspect(objectives(id, 8354))}"
  end

  defp use_unit(zone, guid, %{entity: %{guid: unit, position: at}}) do
    move(zone, guid, beside(at, 2.0))
    Instance.activate_unit(zone, guid, unit)
  end

  defp kill(zone, guid, %{entity: %{guid: unit, position: at, health: health}}) do
    move(zone, guid, beside(at, 2.0))
    assert {:ok, :killed, _} = damage(zone, unit, guid, health * 10)
  end

  # The kill leaves the essence on the ground (`Quest.KillDrops`), and the player picks it up.
  defp collect({world, instance} = zone, guid) do
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    for %{drop: %{kind: :virtual}} = bag <- Instance.loot_list(pid).drops,
        do: Instance.loot(zone, guid, {:loot_item, bag.id})
  end

  # -- the player's quests -------------------------------------------------------------------------------------

  defp save(id, quest, objectives, state \\ @accepted),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp saved(id, quest), do: id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{}
  defp objectives(id, quest), do: saved(id, quest)[:objectives] || []
  defp state(id, quest), do: saved(id, quest)[:state]
  defp done(id, quest, index), do: Enum.at(objectives(id, quest), index, 0) > 0

  # -- places --------------------------------------------------------------------------------------------------

  defp location(id) do
    {:ok, l} = Store.get_world_location(id)
    l
  end

  defp marker(id) do
    l = location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp radius(id), do: location(id).radius / 1

  defp nearest(zone, creature, at, range) do
    zone
    |> creatures_of(creature, at, range)
    |> Enum.sort_by(&distance(&1.entity.position, at))
  end

  defp beside({x, y, z}, metres), do: {x + metres, y, z}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
    :ok
  end

  defp walk(zone, guid, {x1, y1, z1} = from, {x2, y2, z2} = to) do
    steps = max(ceil(distance(from, to) / 1.5), 1)

    for i <- 0..steps, f = i / steps do
      move(zone, guid, {x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, z1 + (z2 - z1) * f})
    end

    :ok
  end

  defp flush_teleports do
    receive do
      {:teleport_to, _} -> flush_teleports()
    after
      0 -> :ok
    end
  end
end
