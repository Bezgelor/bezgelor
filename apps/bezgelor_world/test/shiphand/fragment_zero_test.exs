defmodule BezgelorWorld.Shiphand.FragmentZeroTest do
  @moduledoc """
  They Came from Fragment Zero! in a real zone instance (ScriptCase), every packet checked by the client oracle when it is
  available: the event runs from the first search to Captain Hugo's last word, each wing's creatures appear as their step
  begins, the three prototypes, Project "Matron" and the Life-Overseer are the objectives' kills, the optional objectives make
  the medal, and the end is reported to the group finder.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorData.Instances
  alias BezgelorWorld.Scripts.{Expedition, FragmentZero}

  @world 3180
  @event 680

  defp zone, do: shiphand_zone(FragmentZero, FragmentZero.Event, @event)
  defp map_hook(zone, hook, args), do: trigger(zone, "FragmentZero", hook, args)

  # Every packet within `ms` from now (the surface's hordes keep the zone talking, so it is never quiet for long).
  defp packets_within(ms), do: packets_until(System.monotonic_time(:millisecond) + ms)

  # ServerEntityVisualUpdate: {unit, [{slot, display, colour set, dye}]}
  defp visual_update(data) do
    alias BezgelorProtocol.PacketReader, as: R
    {:ok, unit, r} = R.read_uint32(R.new(data))

    r =
      Enum.reduce([5, 2, 18, 17, 15], r, fn n, r ->
        {:ok, _, r} = R.read_bits(r, n)
        r
      end)

    {:ok, _, r} = R.read_uint32(r)
    {:ok, _, r} = R.read_bits(r, 1)
    {:ok, count, r} = R.read_uint32(r)

    {visuals, _} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {:ok, slot, r} = R.read_bits(r, 7)
        {:ok, display, r} = R.read_bits(r, 15)
        {:ok, colour, r} = R.read_bits(r, 14)
        {:ok, dye, r} = R.read_uint32(r)
        {{slot, display, colour, dye}, r}
      end)

    {unit, visuals}
  end

  defp packets_until(deadline) do
    receive do
      {:sent, op, data, _verdict} -> [{op, data} | packets_until(deadline)]
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> []
    end
  end

  describe "the data" do
    test "the instance document is valid and every definition names known objectives" do
      doc = Instances.for_world(@world)
      assert doc["slug"] == "fragment-zero"
      assert Instances.validate(doc) == []
      assert doc["public_event_ids"] == [@event]

      definition = BezgelorWorld.PublicEvent.Definitions.get(@event)
      template = BezgelorData.PublicEvents.template(@event)
      ids = Enum.map(template.objectives, & &1.id)

      for step <- definition.sequence, id <- step, do: assert(id in ids, "objective #{id}")
      for id <- definition.bonus ++ definition.enter, do: assert(id in ids)
      for {id, _} <- definition.credit, do: assert(id in ids)

      for %{phase: p} <- definition.phase_on,
          do: assert(p in Instances.phases(doc), "phase #{p} has spawns")
    end

    test "every phase of the document spawns what the data counts" do
      doc = Instances.for_world(@world)

      for {phase, n} <- doc["phases"]["counts"], phase != "0" do
        spawns =
          Enum.count(
            Expedition.phase_actions(@world, String.to_integer(phase)),
            &match?({:spawn, _, _, _}, &1)
          )

        assert spawns == n, "phase #{phase}: #{spawns} spawns, data has #{n}"
      end
    end

    test "the Xenobite eggs spawn at their Creature2 level 1, not the shiphand's 6 (retail: about 70 health)" do
      eggs =
        for {:spawn, cid, _pos, opts} <- Expedition.phase_actions(@world, 3), cid in [68_811, 68_812], do: opts.level

      assert length(eggs) == 31
      assert Enum.all?(eggs, &(&1 == 1))

      # (and the eggs that hatch: Creature2 69132 / 69133, level 1 as well)
      hatching = for {:spawn, cid, _pos, opts} <- Expedition.phase_actions(@world, 3), cid in [69_132, 69_133], do: opts.level
      assert hatching != [] and Enum.all?(hatching, &(&1 == 1))

      # the rest of the phase keeps the instance's level
      others =
        for {:spawn, cid, _pos, opts} <- Expedition.phase_actions(@world, 3), cid not in [68_811, 68_812, 69_132, 69_133], do: opts[:level]
      assert others != [] and Enum.all?(others, &(&1 == 6))
    end

    test "an egg has 73 health at level 1 (no Stamina part), others of its profile keep 101" do
      assert BezgelorWorld.CreatureProperties.max_health(68_811, 1) == 73
      assert BezgelorWorld.CreatureProperties.max_health(68_812, 1) == 73
      # Ripjaw Egg: archetype 29, difficulty 1, tier 1, captured at level 1 with 101 health
      assert BezgelorWorld.CreatureProperties.max_health(26_400, 1) == 101
    end

    test "the Cargo Crates spawn as CollectableUnits, as their Creature2 says; the other spawns keep their kind" do
      doc = Instances.for_world(@world)
      spawns = Instances.spawns(doc, :normal)
      crates = Enum.filter(spawns, &(&1.creature_id == 67_965))
      assert length(crates) == 10
      assert Enum.all?(crates, &(&1.entity_type == 8))

      # (the airlocks' iris doors are doors: entity type 4, given by the data)
      doors = Enum.filter(spawns, &(&1.creature_id == 65_769))
      assert length(doors) == 6 and Enum.all?(doors, &(&1.entity_type == 4))

      assert spawns
             |> Enum.reject(&(&1.creature_id in [67_965, 65_769]))
             |> Enum.all?(&(&1.entity_type == nil))

      # (they come with their objective when the first wing is done: phase 4, not the start)
      assert for({:spawn, 67_965, _, _} <- Expedition.phase_actions(@world, 0), do: 1) == []

      phase4 =
        for {:spawn, 67_965, _, opts} <- Expedition.phase_actions(@world, 4), do: opts.entity_type

      assert phase4 == List.duplicate(8, 10)
    end

    test "the friendly Skeech that leads the group is the one phase 1 spawns, and it walks from its anchor to the ambush" do
      guide = Instances.for_world(@world)["shiphand"]["guide"]
      assert guide["creature"] == 67_991
      assert guide["adopt"] == true
      assert guide["path"] == [48_709, 49_225]
      assert guide["start"] == %{"event" => @event, "objective" => 4_422, "status" => "active"}

      assert [{:spawn, 67_991, _, _}] =
               for({:spawn, _, _, _} = a <- Expedition.phase_actions(@world, 1), do: a)
    end

    test "the three defence panels stand on the places objective 4635's quest direction points at, facing the room" do
      # QuestDirection 2346 of objective 4635: WorldLocation2 49354, 49355, 49356 (and the wing's door 49230)
      panels = for {:spawn, 68_856, pos, _} <- Expedition.phase_actions(@world, 4), do: pos
      assert length(panels) == 3

      # (the first and third stand where they were measured in game: the third's anchor lies in the wall)
      for {anchor, pos} <- Enum.zip([{10_245.36, -824.38, -6_270.26}, 49_355, {10_437.25, -839.6, -6_220.31}], panels) do
        {ax, ay, az} = if is_tuple(anchor), do: anchor, else: wl(anchor)
        {x, y, z} = pos
        assert abs(x - ax) < 0.01 and abs(y - ay) < 0.01 and abs(z - az) < 0.01, "panel at #{inspect(pos)}, anchor #{inspect(anchor)}"
      end

      doc = Instances.for_world(@world)
      yaws = for s <- doc["spawns"], s["creature_id"] == 68_856, do: s["yaw"]
      assert yaws == [125.27, 83.8, -139.56]
    end

    test "the X-825 Exploders and L-768 Looters stand only in the veteran document (the client has no normal row)" do
      normal = for p <- 0..7, {:spawn, id, _, _} <- Expedition.phase_actions(@world, p), do: id
      veteran = for p <- 0..7, {:spawn, id, _, _} <- Expedition.phase_actions(@world, p, :veteran), do: id

      assert 69_794 not in normal and 69_767 not in normal and nil not in normal
      assert Enum.count(veteran, &(&1 == 69_794)) == 10
      assert Enum.count(veteran, &(&1 == 69_767)) == 4
    end

    test "the veteran document spawns the veteran rows of the bosses" do
      veteran = for {:spawn, id, _, _} <- Expedition.phase_actions(@world, 3, :veteran), do: id
      assert 69_672 in veteran and 69_673 in veteran and 69_674 in veteran
      assert 67_526 not in veteran
      assert [{:spawn, 69_664, _, _}] = Expedition.phase_actions(@world, 8, :veteran)
    end
  end

  describe "the run" do
    test "from the first search to Captain Hugo: gold when every optional objective is done" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()

      assert eventually(fn -> event(zone, @event) end, 3_000)
      assert %{status: :active} = objective(zone, @event, 4397)

      for id <- [4416, 4690],
          do: assert(%{status: :active} = objective(zone, @event, id))

      # the wings' optional objectives come with their wing (phase 3: recordings, eggs; phase 4: crates, defences)
      for id <- [4448, 4632, 4635], do: assert(%{status: :inactive} = objective(zone, @event, id))

      assert %{status: :inactive} = objective(zone, @event, 4422)
      # the Cargo Crates and their objective come when the first wing is done (phase 4)
      assert %{status: :inactive} = objective(zone, @event, 4431)
      assert count_of(zone, 67_965) == 0

      # The first search is done by standing at its anchor; the friendly Skeech waits there (phase 1).
      move(zone, player, wl(48_709))
      await_status(zone, @event, 4397, :succeeded)
      await_status(zone, @event, 4422, :active)
      assert eventually(fn -> count_of(zone, 67_991) == 1 end, 10_000)

      # Following it to the ambush opens the ambush (phase 2): eight Skeech come out of the anchors round it.
      move(zone, player, wl(49_225))
      await_status(zone, @event, 4422, :succeeded)
      await_status(zone, @event, 4425, :active)
      assert eventually(fn -> count_of(zone, 67_999) + count_of(zone, 68_000) == 8 end, 10_000)
      kill_all(zone, [67_999, 68_000])
      await_status(zone, @event, 4425, :succeeded)

      # The Pell projections lead to the Incubation Complex; its creatures come in with the step (phase 3).
      await_status(zone, @event, 4426, :active)

      assert eventually(
               fn -> count_of(zone, 67_966) == 1 and count_of(zone, 67_526) == 1 end,
               10_000
             )

      assert count_of(zone, 68_811) + count_of(zone, 68_812) == 31
      move(zone, player, wl(48_711))
      await_status(zone, @event, 4426, :succeeded)
      move(zone, player, wl(48_521))
      await_status(zone, @event, 4421, :succeeded)

      # The three prototypes in any order, Crewmate Jo's corpse, the eggs.
      for id <- [4423, 4449, 4450, 4424],
          do: assert(%{status: :active} = objective(zone, @event, id))

      kill_all(zone, [67_527, 67_528, 67_526])
      for id <- [4423, 4449, 4450], do: await_status(zone, @event, id, :succeeded)
      kill_all(zone, [68_811, 68_812])
      await_status(zone, @event, 4632, :succeeded)
      advance(zone, @event, 4424)
      await_status(zone, @event, 4424, :succeeded)
      move(zone, player, wl(48_717))
      await_status(zone, @event, 4427, :succeeded)

      # The Biomatics Chamber (phase 4): three panels, Crewmate Syrus; the Cargo Crates on the surface.
      await_status(zone, @event, 4429, :active)

      assert eventually(
               fn ->
                 count_of(zone, 68_856) == 3 and count_of(zone, 67_931) == 1 and
                   count_of(zone, 67_965) == 10
               end,
               10_000
             )

      await_status(zone, @event, 4431, :active)

      move(zone, player, wl(48_712))
      await_status(zone, @event, 4420, :active)
      assert %{status: :inactive, count: 0} = objective(zone, @event, 4417)

      # Reports 2273 and 2296: killing an already-present Matron here used to strand 4417.
      early_matrons = alive_of(zone, 69_088)
      kill_all(zone, [69_088])
      assert alive_of(zone, 69_088) == 0

      move(zone, player, wl(48_732))
      await_status(zone, @event, 4417, :active)

      assert eventually(fn -> alive_of(zone, 69_088) == 1 end, 3_000),
             "Matron is missing when 4417 opens (#{early_matrons} present before it opened)"

      assert early_matrons == 0
      kill_all(zone, [69_088])
      await_status(zone, @event, 4417, :succeeded)
      assert %{status: :active, count: 0} = objective(zone, @event, 4432)
      advance(zone, @event, 4432)
      advance(zone, @event, 4635, 3)
      await_status(zone, @event, 4635, :succeeded)
      move(zone, player, wl(48_657))
      await_status(zone, @event, 4418, :succeeded)

      # The Creche (phase 5): the Life-Overseer and Captain Hugo.
      await_status(zone, @event, 4430, :active)

      assert eventually(
               fn -> count_of(zone, 67_522) == 1 and count_of(zone, 67_961) == 1 end,
               10_000
             )

      move(zone, player, wl(48_713))
      await_status(zone, @event, 4430, :succeeded)
      move(zone, player, wl(48_680))
      await_status(zone, @event, 4443, :succeeded)
      kill_all(zone, [67_522])
      await_status(zone, @event, 4444, :succeeded)
      advance(zone, @event, 4445)
      await_status(zone, @event, 4445, :succeeded)
      move(zone, player, wl(48_682))
      await_status(zone, @event, 4446, :succeeded)

      # Hugo has a way out (phase 6); the way back is watched by Skeech (phase 7); the ship is the last place.
      assert eventually(fn -> count_of(zone, 68_886) == 1 end, 10_000)
      advance(zone, @event, 4641)
      await_status(zone, @event, 4447, :active)
      assert eventually(fn -> count_of(zone, 68_854) == 1 end, 10_000)
      move(zone, player, wl(48_683))
      await_status(zone, @event, 4447, :succeeded)
      await_status(zone, @event, 4642, :active)

      # The optional objectives: hordes, crates, recordings.
      advance(zone, @event, 4416, 20)
      advance(zone, @event, 4431, 10)
      advance(zone, @event, 4448, 2)

      advance(zone, @event, 4642)
      assert %{status: :success} = event(zone, @event)
      assert event(zone, @event).medals == %{7_701 => 3}
      assert_action(zone, {:match, :finish, :success})
      assert_packets_accepted()
    end

    test "when the event finishes the map script reports the match as over" do
      zone = zone()
      enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      assert :ok = activity(zone, {:stop, @event, :success})
      assert_action(zone, {:match, :finish, :success})
    end

    test "a failed event is reported as a failure" do
      zone = zone()
      enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      assert :ok = activity(zone, {:stop, @event, :failure})
      assert_action(zone, {:match, :finish, :failure})
    end
  end

  describe "the way out" do
    @exit_ship 69_013
    @ship 69_362

    test "the client's exit object, Creature2 69013 on InstancePortal 185 (an exit), is the instance's exit portal" do
      doc = Instances.for_world(@world)
      assert [entrance] = Enum.filter(doc["entrances"], &(&1["kind"] == "exit_portal"))
      assert entrance["creature_id"] == @exit_ship
      assert entrance["instance_portal_id"] == 185

      assert {:ok, %{direction: :exit, instance_portal_id: 185}} =
               BezgelorWorld.Instances.portal(@exit_ship)
    end

    # A retail run shows both from the arrival on (https://www.youtube.com/watch?v=y4g3YVf3_Eo, 0:45 to 1:03).
    test "the ship and its ladder, the way out, wait beside the arrival from the start (#2584)" do
      zone = zone()
      enter_sturdy(zone, connection(), position: wl(48_725), id: 7_710)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      assert [ship] = creatures_of(zone, @ship, {0.0, 0.0, 0.0}, 100_000.0),
             "no ship waits for the group"

      assert [ladder] = creatures_of(zone, @exit_ship, {0.0, 0.0, 0.0}, 100_000.0), "no ladder"

      # (a SimpleCollidable, as its Creature2 row says, and the InstancePortal of the client's exit)
      assert ship.spawn_def.entity_type == 32
      assert ladder.spawn_def.entity_type == 14

      # Both stand on the big rock south of the arrival, 30 m from it, the ladder under the ship.
      {ax, _, az} = wl(48_725)

      for {name, unit} <- [ship: ship, ladder: ladder] do
        {x, y, z} = unit.entity.position
        assert_in_delta y, -760.2, 0.5, "#{name} is not on the rock"

        assert :math.sqrt((x - ax) ** 2 + (z - az) ** 2) < 35.0,
               "#{name} is away from the arrival"

        assert z > az, "#{name} is not south of the arrival"
      end

      {sx, _, sz} = ship.entity.position
      {lx, _, lz} = ladder.entity.position
      assert :math.sqrt((sx - lx) ** 2 + (sz - lz) ** 2) < 4.0
      assert script_errors(zone) == []
    end

    test "one exit ladder stands once the event has finished, in success and in failure" do
      for {result, id} <- [{:success, 7_711}, {:failure, 7_712}] do
        zone = zone()
        enter_sturdy(zone, connection(), position: wl(48_725), id: id)
        flush()
        assert eventually(fn -> event(zone, @event) end, 3_000)
        assert :ok = activity(zone, {:stop, @event, result})
        assert_action(zone, {:match, :finish, result})

        # (the one from the start; the end puts up no second one)
        assert count_of(zone, @exit_ship) == 1,
               "after #{result}: #{count_of(zone, @exit_ship)} exit ladders"

        assert count_of(zone, @ship) == 1, "after #{result}: #{count_of(zone, @ship)} ships"

        assert [ship] = creatures_of(zone, @exit_ship, {0.0, 0.0, 0.0}, 100_000.0)
        {x, _y, z} = ship.entity.position
        assert_in_delta x, 9_861.5, 0.5
        assert_in_delta z, -5_809.5, 0.5
      end
    end

    test "the exit ship is not put up while fragment_zero_exit is off" do
      Application.put_env(:bezgelor_world, :fragment_zero_exit, false)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :fragment_zero_exit) end)

      zone = zone()
      enter_sturdy(zone, connection(), position: wl(48_725), id: 7_713)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      assert :ok = activity(zone, {:stop, @event, :success})
      assert_action(zone, {:match, :finish, :success})
      refute eventually(fn -> count_of(zone, @exit_ship) > 0 end, 1_500)
    end
  end

  describe "the friendly Skeech leads the group" do
    test "once Follow the friendly Skeech is active, the Skeech walks ahead toward the ambush" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      move(zone, player, wl(48_709))
      await_status(zone, @event, 4397, :succeeded)
      await_status(zone, @event, 4422, :active)
      assert eventually(fn -> count_of(zone, 67_991) == 1 end, 10_000)

      distance = fn -> skeech_distance_to(zone, wl(49_225)) end
      start = distance.()
      assert start > 100.0

      # the group is near it, so it walks (its route is the instance document's: 48709 to 49225)
      assert eventually(fn -> distance.() < start - 10.0 end, 15_000),
             "the Skeech stands at #{inspect(distance.())} m from the ambush"

      assert count_of(zone, 67_991) == 1,
             "the phase's Skeech is the one that walks, not a second one"
    end
  end

  # Reports 1017 and 1249: after the ambush nothing leads on. The friendly Skeech's only step is 4422; the next three moves
  # (4426, 4429, 4430) say "follow the Life-Overseer projections", and the client has one projection for each place
  # (Creature2 69061 DURINGAMBUSH, 69058 OUTSIDEXENO, 69059 OUTSIDEGRONYX, 69060 OUTSIDEPELL) with a visibility
  # prerequisite on the event's objectives (36625-36628). Each stands while its condition holds.
  describe "the Life-Overseer's projections lead on after the ambush" do
    test "the data: four projections, each shown and hidden by the objectives of its visibility prerequisite" do
      projections = Instances.for_world(@world)["shiphand"]["projections"]

      shown =
        for p <- projections,
            into: %{},
            do:
              {p["creature"],
               {p["at"], p["start"]["objective"], p["start"]["status"], p["stop"]["objective"]}}

      assert shown == %{
               69_061 => {[9894.12, -783.82, -6047.37], 4425, "active", 4426},
               69_058 => {[9747.32, -769.07, -6081.8], 4425, "succeeded", 4426},
               69_059 => {[10062.82, -765.96, -6131.3], 4427, "succeeded", 4417},
               69_060 => {[9849.89, -779.64, -6103.77], 4417, "succeeded", 4444}
             }

      for p <- projections do
        assert p["stop"]["status"] == "succeeded"
        assert p["provenance"] in ["derived", "guess"] and is_binary(p["basis"])
      end
    end

    test "from the ambush to the Creche, a projection stands at the next place while its step is ahead" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      shown = fn -> for id <- [69_061, 69_058, 69_059, 69_060], count_of(zone, id) > 0, do: id end
      assert shown.() == []

      move(zone, player, wl(48_709))
      await_status(zone, @event, 4422, :active)
      move(zone, player, wl(49_225))
      await_status(zone, @event, 4425, :active)

      assert eventually(fn -> shown.() == [69_061] end, 10_000),
             "during the ambush: #{inspect(shown.())}"

      kill_all(zone, [67_999, 68_000])
      await_status(zone, @event, 4425, :succeeded)

      assert eventually(fn -> shown.() == [69_061, 69_058] end, 10_000),
             "after the ambush: #{inspect(shown.())}"

      assert [_] = creatures_of(zone, 69_058, {9747.32, -769.07, -6081.8}, 3.0),
             "the projection waits on its pedestal outside the Incubation Complex"

      move(zone, player, wl(48_711))
      await_status(zone, @event, 4426, :succeeded)
      assert eventually(fn -> shown.() == [] end, 10_000), "at the airlock: #{inspect(shown.())}"

      for id <- [4421, 4423, 4449, 4450, 4424, 4427], do: advance(zone, @event, id)
      await_status(zone, @event, 4427, :succeeded)

      assert eventually(fn -> shown.() == [69_059] end, 10_000),
             "out of the Incubation Complex: #{inspect(shown.())}"

      assert [_] = creatures_of(zone, 69_059, {10062.82, -765.96, -6131.3}, 3.0)

      for id <- [4429, 4420, 4417], do: advance(zone, @event, id)
      await_status(zone, @event, 4417, :succeeded)

      assert eventually(fn -> shown.() == [69_060] end, 10_000),
             "Matron defeated: #{inspect(shown.())}"

      assert [_] = creatures_of(zone, 69_060, {9849.89, -779.64, -6103.77}, 3.0)

      for id <- [4432, 4418, 4430, 4443, 4444], do: advance(zone, @event, id)
      await_status(zone, @event, 4444, :succeeded)

      assert eventually(fn -> shown.() == [] end, 10_000),
             "the Life-Overseer defeated: #{inspect(shown.())}"
    end

    # Retest A27 (1.1.4): "a huge green hologram with 5 copies on top of each other", then one that never appeared and one
    # that never vanished. The ambush objective 4425 reports `active` again on every kill it counts, and each report
    # started the projection once more.
    test "each projection stands once: the ambush's kills, one at a time, do not stack copies of it" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_702)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      move(zone, player, wl(48_709))
      await_status(zone, @event, 4422, :active)
      move(zone, player, wl(49_225))
      await_status(zone, @event, 4425, :active)
      assert eventually(fn -> count_of(zone, 69_061) > 0 end, 10_000)

      ambushers = fn ->
        for id <- [67_999, 68_000],
            c <- creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0),
            c.ai.state != :dead,
            do: c
      end

      assert length(ambushers.()) == 8

      for n <- 1..7 do
        [c | _] = ambushers.()
        damage(zone, c.entity.guid, player_guid(), 100_000_000)
        assert eventually(fn -> length(ambushers.()) == 8 - n end, 5_000)
        assert eventually(fn -> objective(zone, @event, 4425).count == n end, 5_000)

        assert count_of(zone, 69_061) == 1,
               "after #{n} of the eight ambushers: #{count_of(zone, 69_061)} copies of the ambush projection"
      end

      [last] = ambushers.()
      damage(zone, last.entity.guid, player_guid(), 100_000_000)
      await_status(zone, @event, 4425, :succeeded)

      assert eventually(fn -> count_of(zone, 69_058) == 1 end, 10_000)

      assert count_of(zone, 69_061) == 1,
             "the ambush projection: #{count_of(zone, 69_061)} copies"

      assert count_of(zone, 69_058) == 1,
             "the Incubation Complex projection: #{count_of(zone, 69_058)} copies"

      move(zone, player, wl(48_711))
      await_status(zone, @event, 4426, :succeeded)

      assert eventually(fn -> count_of(zone, 69_061) + count_of(zone, 69_058) == 0 end, 10_000),
             "at the airlock: #{count_of(zone, 69_061)} + #{count_of(zone, 69_058)} still stand"

      assert script_errors(zone) == []
    end

    test "the event's end takes a standing projection away (a failed or reset run leaves none behind)" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_703)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      move(zone, player, wl(48_709))
      await_status(zone, @event, 4422, :active)
      move(zone, player, wl(49_225))
      await_status(zone, @event, 4425, :active)
      assert eventually(fn -> count_of(zone, 69_061) == 1 end, 10_000)

      assert :ok = activity(zone, {:stop, @event, :failure})

      assert eventually(fn -> count_of(zone, 69_061) == 0 end, 10_000),
             "after the event failed: #{count_of(zone, 69_061)} ambush projections still stand"
    end
  end

  describe "Level 2: what else the mission does" do
    # (Spell4 77905 / 78215: DisguiseOutfit, Creature2OutfitInfo 9286 = ItemDisplay 3038 AMR_Helm_ShipHand_Bubble_Head, whose
    # Item2Type 186 is ArmorHead, ItemSlot 3)
    test "the space helmet is seen: the player's visuals carry the bubble helmet in the head slot" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      assert_action(zone, {:apply_aura, ^player, 78_215})

      updates =
        for {:server_entity_visual_update, data} <- packets_within(1_500),
            {unit, visuals} = visual_update(data),
            unit == player,
            do: visuals

      assert updates != [], "no visual update for the player"
      assert Enum.any?(updates, &({3, 3_038, 0, 0} in &1)), "visuals sent: #{inspect(updates)}"
    end

    # (the low gravity is the surface's own, `Zone.ZoneAuras`: it ends at the door of a closed wing, GitHub #1459)
    test "the low gravity holds on the surface and not in the Incubation Complex; the space helmet stays on" do
      zone = zone()

      player =
        enter_sturdy(zone, connection(),
          position: wl(48_725),
          id: 7_701,
          character: [world_zone_id: 4619]
        )

      assert_action(zone, {:apply_aura, ^player, 78_215})
      on = fn spell -> Enum.any?(Instance.spell_state(zone, player)[:auras], &(&1.spell4_id == spell)) end
      assert eventually(fn -> on.(77_905) and on.(78_215) end, 5_000), "no low gravity or no helmet at the landing"

      Instance.zone_entered(zone, player, 4625)
      assert eventually(fn -> not on.(77_905) end, 5_000), "the low gravity stays on indoors"
      assert on.(78_215)

      Instance.zone_entered(zone, player, 4620)
      assert eventually(fn -> on.(77_905) end, 5_000), "no low gravity back outside"
    end

    # (retail: https://youtu.be/bHhX3veSBsM?t=103; a player's own cast of the root would not land, it is a crowd control)
    test "the ambush's Bone Trap appears at each player and roots them, and the Skeech come out of the anchors round it" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      move(zone, player, wl(48_709))
      await_status(zone, @event, 4422, :active)
      move(zone, player, wl(49_225))
      await_status(zone, @event, 4425, :active)
      assert eventually(fn -> count_of(zone, 68_969) == 1 end, 3_000), "no Bone Trap"
      assert_action(zone, {:apply_aura, ^player, 76_786, {:spawned, {:trap, 68_969, ^player}}})
      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, :players, 76_786}}, &1))
      assert eventually(fn -> count_of(zone, 67_999) + count_of(zone, 68_000) == 8 end, 10_000)
      assert script_errors(zone) == []
      # the trap goes when its root is over
      assert eventually(fn -> count_of(zone, 68_969) == 0 end, 10_000), "the Bone Trap stays"
    end

    # (the client's "Objective Ring - Shiphand Level 6" units: each one's visibility prerequisite is one objective being active)
    test "the trigger-volume objectives have their rings while they are active" do
      rings = Instances.for_world(@world)["shiphand"]["rings"]

      assert Enum.map(rings, &{&1["start"]["objective"], &1["creature"], &1["at"]}) ==
               [{4418, 67_976, 48_657}, {4420, 67_979, 48_732}, {4421, 68_035, 48_521}, {4422, 67_998, 49_225}, {4426, 68_006, 48_711}, {4427, 67_973, 48_717}, {4429, 68_007, 48_712}, {4430, 68_008, 48_713}]

      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      assert eventually(fn -> event(zone, @event) end, 3_000)
      assert count_of(zone, 67_998) == 0

      # the friendly Skeech's step: its ring stands at the ambush, an entity type 10 unit raised over the anchor
      move(zone, player, wl(48_709))
      await_status(zone, @event, 4422, :active)
      assert eventually(fn -> count_of(zone, 67_998) == 1 end, 3_000), "no ring at the ambush"
      [ring] = creatures_of(zone, 67_998, wl(49_225), 10.0)
      {_, ay, _} = wl(49_225)
      {_, ry, _} = ring.entity.position
      assert_in_delta ry - ay, 2.52, 0.01
      assert ring.spawn_def[:entity_type] == 10

      # done, it goes; the next one is not up before its objective is
      move(zone, player, wl(49_225))
      await_status(zone, @event, 4422, :succeeded)
      assert eventually(fn -> count_of(zone, 67_998) == 0 end, 3_000), "the ring stays"
      assert count_of(zone, 68_006) == 0
      assert script_errors(zone) == []
    end

    # (shiphand beams: Spell4 78327 held by the beam itself, Creature2 69317, along its Jabbithole track, with a projector 32601
    # above each, until objective 4635)
    test "the defence beams come with the Biomatics Chamber and go when the panels are off" do
      beams = Instances.for_world(@world)["shiphand"]["beams"]
      assert length(beams["points"]) == 13 and length(beams["tracks"]) == 13 and beams["spell"] == 78_327

      zone = zone()
      _player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      assert eventually(fn -> event(zone, @event) end, 3_000)
      assert count_of(zone, 69_317) == 0

      activity(zone, {:activate, @event, 4429})
      # (the last beam's: the script log keeps the last 100 actions, and the 13 beams and their projectors fill it)
      assert_action(zone, {:cast, {:spawned, {:beam, 12}}, 78_327, :self, _})
      assert eventually(fn -> count_of(zone, 69_317) == 13 and count_of(zone, 68_960) == 2 and count_of(zone, 32_601) == 13 end, 10_000),
             "no beams"

      # a beam walks to one of the ground points of its track
      track = for p <- hd(beams["tracks"]), do: List.to_tuple(Enum.map(p, &(&1 / 1)))
      map_hook(zone, :on_timer, [{:beam, 0}, nil])
      moved = fn -> for {_, {:move_to, {:spawned, {:beam, 0}}, to, _}} <- actions(zone), do: to end
      assert eventually(fn -> Enum.any?(moved.(), &(&1 in track)) end, 3_000), "the beam does not walk its track"

      advance(zone, @event, 4635, 3)
      await_status(zone, @event, 4635, :succeeded)
      assert eventually(fn -> count_of(zone, 69_317) == 0 and count_of(zone, 68_960) == 0 and count_of(zone, 32_601) == 0 end, 10_000),
             "the beams stay"
      assert script_errors(zone) == []
    end

    # (creature_pre_fight_look.json: the barrier and the green glow are his look before the fight)
    test "the Life-Overseer loses his barrier and green glow when the fight begins" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_663), id: 7_701)
      assert eventually(fn -> event(zone, @event) end, 3_000)
      flush()
      activity(zone, {:activate, @event, 4430})
      assert eventually(fn -> count_of(zone, 67_522) == 1 end, 10_000), "no Life-Overseer"
      [lo] = creatures_of(zone, 67_522, wl(48_663), 50.0)
      guid = lo.entity.guid

      damage(zone, guid, player, 1)
      sent = packets_within(1_500)
      assert {:server_unit_entered_combat, <<guid::little-32, 1::8>>} in sent

      removed =
        for {:server_spell_visual_effect_remove_list, <<n::little-32, ids::binary>>} <- sent,
            do: {n, for(<<h::little-32 <- ids>>, do: h)}

      [{:server_spell_visual_effect_remove_list, expected}] =
        BezgelorProtocol.CreatureView.visual_effects_remove_packet(guid, 67_522)

      assert removed != [], "his effects were not taken off"
      assert {:server_spell_visual_effect_remove_list, expected} in sent
      assert script_errors(zone) == []
    end

    test "a smashed Xenobite egg of the objective lets nothing out (only the eggs that spawn Xenobites hatch)" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      # (the run to the Incubation Complex; the eggs are phase 3)
      :ok = activity(zone, {:advance, @event, 4397, 1})
      move(zone, player, wl(49_225))
      kill_all(zone, [])
      :ok = activity(zone, {:advance, @event, 4422, 1})
      await_status(zone, @event, 4425, :active)
      kill_all(zone, [67_999, 68_000])
      await_status(zone, @event, 4426, :active)
      assert eventually(fn -> count_of(zone, 68_811) + count_of(zone, 68_812) == 31 end, 10_000)
      assert count_of(zone, 69_134) == 0

      [egg | _] =
        creatures_of(zone, 68_811, {0.0, 0.0, 0.0}, 100_000.0) ++
          creatures_of(zone, 68_812, {0.0, 0.0, 0.0}, 100_000.0)

      damage(zone, egg.entity.guid, player_guid(), 100_000_000)
      assert eventually(fn -> alive_of(zone, 68_811) + alive_of(zone, 68_812) == 30 end, 10_000)
      Process.sleep(500)
      assert count_of(zone, 69_134) == 0
      assert script_errors(zone) == []
    end

    # GitHub #1458: they broke by damage alone.
    test "walking over a Xenobite egg of the objective smashes it, once the objective is open" do
      eggs = [68_811, 68_812]

      # (the script as the server finds it)
      egg_scripts =
        for {module, args} <- BezgelorWorld.Script.Registry.lookup(:creature, 68_811),
            do: {:creature, eggs, module, args}

      zone =
        start_zone(
          scripts:
            [
              {:map, :all, FragmentZero, nil},
              {:public_event, [@event], FragmentZero.Event, nil}
            ] ++ egg_scripts
        )

      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_702)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      :ok = activity(zone, {:advance, @event, 4397, 1})
      move(zone, player, wl(49_225))
      kill_all(zone, [])
      :ok = activity(zone, {:advance, @event, 4422, 1})
      await_status(zone, @event, 4425, :active)
      kill_all(zone, [67_999, 68_000])
      await_status(zone, @event, 4426, :active)

      alive = fn -> Enum.sum(for id <- eggs, do: alive_of(zone, id)) end
      assert eventually(fn -> alive.() == 31 end, 10_000)

      # (away from the marker that ends the search, 4421, which opens the objective)
      {mx, _, mz} = wl(48_521)

      [first, second | _] =
        zone
        |> creatures_of(68_811, {0.0, 0.0, 0.0}, 100_000.0)
        |> Enum.sort_by(fn %{entity: %{position: {x, _, z}}} -> -abs(x - mx) - abs(z - mz) end)

      # The player cannot see the eggs yet.
      assert %{status: :inactive} = objective(zone, @event, 4632)
      move(zone, player, first.entity.position)
      Process.sleep(1_000)
      assert alive.() == 31

      advance(zone, @event, 4421)
      await_status(zone, @event, 4632, :active)
      move(zone, player, second.entity.position)
      assert eventually(fn -> alive.() < 31 end, 5_000), "the egg stands"
      assert eventually(fn -> objective(zone, @event, 4632).count == 31 - alive.() end, 5_000)
      assert script_errors(zone) == []
    end

    test "the surface refills while the hordes are the optional goal, up to twelve, and stops when it is done" do
      zone = zone()
      enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      hordes = fn ->
        Enum.sum(for id <- [67_516, 67_518, 67_519, 67_520], do: alive_of(zone, id))
      end

      assert hordes.() == 0

      for _ <- 1..4, do: map_hook(zone, :on_timer, [{:wave, "hordes"}, nil])
      assert eventually(fn -> hordes.() == 12 end, 5_000)
      map_hook(zone, :on_timer, [{:wave, "hordes"}, nil])
      Process.sleep(300)
      assert hordes.() == 12, "the cap holds"

      advance(zone, @event, 4416, 20)
      await_status(zone, @event, 4416, :succeeded)
      kill_all(zone, [67_516, 67_518, 67_519, 67_520])
      assert eventually(fn -> hordes.() == 0 end, 5_000)
      map_hook(zone, :on_timer, [{:wave, "hordes"}, nil])
      Process.sleep(300)
      assert hordes.() == 0, "done: no more"
    end

    test "Captain Hugo runs for the ship once the way back begins, and waits when nobody is near" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(49_299), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      # the way back is the step after "see if Hugo has a way out": advance the earlier steps through the GM interface
      for id <- [
            4397,
            4422,
            4425,
            4426,
            4421,
            4423,
            4449,
            4450,
            4424,
            4427,
            4429,
            4420,
            4417,
            4432,
            4418,
            4430,
            4443,
            4444,
            4445,
            4446,
            4641
          ] do
        :ok = activity(zone, {:advance, @event, id, 60})
      end

      await_status(zone, @event, 4447, :active)
      assert eventually(fn -> count_of(zone, 68_860) == 1 end, 10_000)
      move(zone, player, wl(49_299))
      map_hook(zone, :on_timer, [:escort, nil])
      # (the first point of the way Jabbithole saw him run)
      assert_action(zone, {:move_to, {:spawned, :escort}, {9_870.0, -783.5, -6_168.0}, 7.0})

      move(zone, player, wl(48_683))
      map_hook(zone, :on_timer, [:escort, nil])
      assert_action(zone, {:stop, {:spawned, :escort}})
    end

    # Reports 2901 and 3129: Hugo set off for the ship and a second Hugo stayed at the door. The one who is talked to
    # there (68886, 4641) and the one who runs (68860) are two Creature2 rows of one man.
    test "Captain Hugo leaves nobody behind at the Creche's door when he runs for the ship" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(49_299), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      for id <- [
            4397,
            4422,
            4425,
            4426,
            4421,
            4423,
            4449,
            4450,
            4424,
            4427,
            4429,
            4420,
            4417,
            4432,
            4418,
            4430,
            4443,
            4444,
            4445
          ] do
        :ok = activity(zone, {:advance, @event, id, 60})
      end

      # The step before Hugo's is done by the group being there, not by a count.
      await_status(zone, @event, 4446, :active)
      move(zone, player, wl(48_682))
      await_status(zone, @event, 4446, :succeeded)
      await_status(zone, @event, 4641, :active)

      assert eventually(fn -> count_of(zone, 68_886) == 1 end, 10_000),
             "Hugo is not at the door to be talked to"

      assert count_of(zone, 68_860) == 0
      [at_the_door] = creatures_of(zone, 68_886, wl(49_299), 5.0)

      move(zone, player, at_the_door.entity.position)
      Instance.entity_interact(zone, player, at_the_door.entity.guid)
      await_status(zone, @event, 4641, :succeeded, 5_000)
      await_status(zone, @event, 4447, :active)

      assert eventually(fn -> count_of(zone, 68_860) == 1 end, 10_000), "Hugo does not set off"

      assert eventually(fn -> count_of(zone, 68_886) == 0 end, 5_000),
             "Hugo runs for the ship and also stays at the door"

      # the one who runs is the one Hugo at the door, and he is still there to run
      assert [_runner] = creatures_of(zone, 68_860, wl(49_299), 100.0)
      assert count_of(zone, 68_854) == 1, "Hugo at the ship, who ends the mission"
      assert script_errors(zone) == []
      assert_packets_accepted()
    end
  end

  defp skeech_distance_to(zone, point) do
    [skeech] = creatures_of(zone, 67_991, point, 500.0)
    BezgelorWorld.Script.Context.distance(skeech.entity.position, point)
  end
end
