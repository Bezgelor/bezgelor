defmodule BezgelorWorld.Zone.PhagelabChainTest do
  @moduledoc """
  The Phagelabs of Western Grimvault (world 1061), from "Down into the Phagelabs" (8164) to "All in the Dosage" (8161),
  in the zone that the world's own spawns, teleporters and lifts fill:

    * the chain played by one player, each quest taken, done and handed in where the client's arrows lead,
    * the two quests of the samples (8160, 8161), which stand beside the chain, and the pustules that count for them,
    * every room entered and left by its pads, and the shaft of Level 3 by its lifts,
    * death and `/c stuck` in every room,
    * "Rotten to the Core" (8355) and "A Plan For Every Contingency" (8604) in the Techno-Core, whose units the capture has.

  Every press asks the client's own gates first (`BezgelorWorld.ClientGate`). The Core's units come back a hundred times
  sooner here (`TimeScale`): its two quests ask for more units than stand there.

  Level 1 itself (its pads, the Caretaker and the enemies) is in `into_the_phagelabs_test.exs` and
  `phagelab_units_test.exs`, its lanterns and the Core's pads in `UnfinishedQuestPlacesTest`.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate, only: [assert_offered: 3, refute_offered: 3]

  alias BezgelorCore.TimeScale
  alias BezgelorData.Store
  alias BezgelorProtocol.{PacketReader, WorldZone}
  alias BezgelorWorld.{Death, DesignedSpawns, Faction, HoloCrypt, Teleporters}
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{Communicator, Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Stuck.Cooldowns
  alias BezgelorWorld.Zone.Lifts

  @moduletag timeout: 600_000

  @grimvault 1061
  @exile 167
  @dominion 166
  @accepted 1
  @achieved 2
  @completed 3

  # The Caretaker's two selves: the Divergence and Level 2, and Level 3.
  @caretaker 41_405
  @caretaker_below 42_697
  @divergence_post 34_780
  @level_2_post 34_979
  @level_3_post 40_970

  @vorion 42_874
  @vorions_event 380
  @vorions_lantern 42_547

  @vent 42_197
  @vent_spell 42_862
  @scientists [43_109, 62_251]
  @panels [42_470, 51_778, 51_779, 51_780]
  @capsule 42_225
  @canimid [50_457, 50_458]
  @pustule 50_462
  @poppin_pustules 992
  @constructs [41_977, 41_991, 52_072, 62_248, 62_249]

  @vial 42_955
  @reboot 43_164
  @protector 41_884

  # Where a player stands in each room: the marker of the pad they come in by.
  @rooms [
    divergence: 33_438,
    level_1: 33_464,
    level_2: 33_440,
    level_3: 33_442,
    shaft: 33_443,
    sanctuary: 34_669,
    way_out: 35_487
  ]

  setup_all do
    BezgelorWorld.Warmup.run()
    :ok
  end

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  describe "the chain" do
    test "one player goes from 8164 to 8159, each quest handed in where its arrow leads", %{
      id: id
    } do
      # "Down into the Phagelabs" is offered by a call after 8600.
      save(id, 8600, [], @completed)

      {zone, guid} =
        arrive(id, 33_429, @exile, public_events: [Definitions.get(@vorions_event)])

      take(zone, guid, id, 8164)
      ride(zone, guid, 33_429, 33_438)
      ride(zone, guid, 33_463, 33_464)
      assert eventually(fn -> state(id, 8164) == @achieved end, 3_000), inspect(saved(id, 8164))
      ride(zone, guid, 33_464, 33_463)
      hand_in(zone, guid, id, 8164, @caretaker, @divergence_post)

      # 8155 and 8156 in Level 1, both from the Caretaker's calls.
      take(zone, guid, id, 8155)
      take(zone, guid, id, 8156)
      ride(zone, guid, 33_463, 33_464)
      level_1 = marker(34_722)

      for unit <- units(zone, @canimid ++ @constructs, level_1, radius(34_722)),
          do: kill(zone, guid, unit)

      assert eventually(fn -> state(id, 8156) == @achieved end, 5_000), inspect(saved(id, 8156))

      for lantern <- units(zone, [41_696], level_1, radius(34_722)),
          do: use_and_count(zone, guid, id, 8155, lantern)

      assert state(id, 8155) == @achieved, inspect(saved(id, 8155))
      ride(zone, guid, 33_464, 33_463)
      hand_in(zone, guid, id, 8155, @caretaker, @divergence_post)
      hand_in(zone, guid, id, 8156, @caretaker, @divergence_post)

      # 8157 in Level 2, whose Caretaker takes it and gives 8158.
      take(zone, guid, id, 8157)
      ride(zone, guid, 33_463, 33_464)
      ride(zone, guid, 33_439, 33_440)
      vents = units(zone, [@vent], marker(34_723), radius(34_723))
      assert length(vents) == 10
      for vent <- vents, do: destroy_vent(zone, guid, id, vent)
      assert state(id, 8157) == @achieved, inspect(saved(id, 8157))
      hand_in(zone, guid, id, 8157, @caretaker, @level_2_post)

      take(zone, guid, id, 8158)
      control_room = {marker(34_724), radius(34_724)}
      scientists = units(zone, @scientists, elem(control_room, 0), elem(control_room, 1))
      assert length(scientists) == 4
      for scientist <- scientists, do: kill_and_collect(zone, guid, scientist)
      assert eventually(fn -> done(id, 8158, 0) end, 5_000), inspect(saved(id, 8158))
      panels = units(zone, @panels, elem(control_room, 0), elem(control_room, 1))
      assert length(panels) == 4

      for panel <- panels do
        use_and_count(zone, guid, id, 8158, panel)
        # Its own bit is set: this one is done, the others stay open.
        refute_offered(zone, guid, panel)
      end

      assert eventually(fn -> state(id, 8158) == @achieved end, 5_000), inspect(saved(id, 8158))

      # The Caretaker of Level 3 takes 8158 in person and gives 8159.
      ride(zone, guid, 33_441, 33_442)
      hand_in(zone, guid, id, 8158, @caretaker_below, @level_3_post)
      take(zone, guid, id, 8159)

      # Down the shaft (its lifts have a test of their own) to Vorion.
      ride(zone, guid, 33_443, 34_669)
      defeat_vorion(zone, guid)
      assert eventually(fn -> done(id, 8159, 0) end, 5_000), inspect(saved(id, 8159))
      assert state(id, 8159) == @accepted

      # Out again: the last step is done where the pad of Level 3 lands, not before.
      ride(zone, guid, 34_669, 33_443)
      assert state(id, 8159) == @accepted
      ride(zone, guid, 34_959, 35_487)
      assert eventually(fn -> state(id, 8159) == @achieved end, 3_000), inspect(saved(id, 8159))
      hand_in(zone, guid, id, 8159, @caretaker, @divergence_post)

      ride(zone, guid, 33_438, 33_429)
      assert script_errors(zone) == []
    end

    test "no quest of the chain is offered before those it needs" do
      offered = fn quest, done ->
        log =
          QuestLog.new(
            for q <- done, do: %{id: q, state: @completed, flags: 2, objectives: [], reset: nil}
          )

        Communicator.offers?(quest, caller(log, @exile))
      end

      for {quest, before} <- [
            {8155, [8164]},
            {8156, [8164]},
            {8157, [8164]},
            {8158, [8164, 8155, 8157]},
            {8161, [8160]}
          ] do
        assert offered.(quest, before), "quest #{quest} after #{inspect(before)}"
        refute offered.(quest, []), "quest #{quest} at once"
      end
    end
  end

  describe "the samples" do
    # How many samples a kill leaves is a draw (`Quest.KillDrops`), from none to two; a capsule holds one.
    test "8160: the canimid and the pustules of Level 1 and the capsules of Level 2 give all twenty",
         %{id: id} do
      save(id, 8160, [0])
      {zone, guid} = arrive(id, 33_464, @dominion)
      canimid = units(zone, @canimid, marker(34_722), radius(34_722))
      assert length(canimid) == 8
      samples = canimid |> Enum.map(&kill_and_collect(zone, guid, &1)) |> Enum.sum()

      assert eventually(fn -> objectives(id, 8160) == [samples] end, 5_000),
             inspect(saved(id, 8160))

      # The capsules give twelve, so eight have to come from the kills.
      samples =
        zone
        |> units([@pustule], marker(34_722), radius(34_722))
        |> Enum.reduce_while(samples, fn pustule, samples ->
          if samples >= 8,
            do: {:halt, samples},
            else: {:cont, samples + kill_and_collect(zone, guid, pustule)}
        end)

      assert samples >= 8

      assert eventually(fn -> objectives(id, 8160) == [samples] end, 5_000),
             inspect(saved(id, 8160))

      ride(zone, guid, 33_439, 33_440)
      capsules = units(zone, [@capsule], marker(34_723), radius(34_723))
      assert length(capsules) == 12

      # (one that is not wanted any more is not used)
      for capsule <- Enum.take(capsules, 20 - samples),
          do: use_and_count(zone, guid, id, 8160, capsule)

      assert state(id, 8160) == @achieved, inspect(saved(id, 8160))
      hand_in(zone, guid, id, 8160, @caretaker, @level_2_post)

      take(zone, guid, id, 8161)
      assert script_errors(zone) == []
    end

    # "Throw bio-phage samples at corrupted creatures" (15255, SpellSuccess4): the spell is Toss Vial of Bio-phage,
    # aimed at the ground, its damage kept to the two canimid (Prerequisite 22473). The tracker's button is the only way
    # to cast it, so the throw goes in as ClientCastObjectiveAbility does.
    for creature <- @canimid, aim <- [:ground, :unit] do
      test "8161: a vial thrown at #{creature} (#{aim}) counts, and hurts it", %{id: id} do
        save(id, 8161, [0])
        {zone, guid} = arrive(id, 33_464, @exile)

        assert [unit | _] = units(zone, [unquote(creature)], marker(34_722), radius(34_722))
        move(zone, guid, beside(unit.entity.position, 10.0))

        Instance.cast_objective_ability(zone, guid, %{
          spell4_id: @vial,
          target_id: if(unquote(aim) == :unit, do: unit.entity.guid, else: 0),
          client_cast_id: 1,
          ground_position: unit.entity.position,
          confirm_cast: true
        })

        assert eventually(fn -> hd(objectives(id, 8161)) >= 1 end, 8_000),
               "the vial counted nothing"

        assert eventually(fn -> hurt?(zone, unit.entity.guid) end, 8_000),
               "the vial did not hurt it"

        assert script_errors(zone) == []
      end
    end

    # TargetGroup 5707 of both steps names the Parasitic Pustule beside the capsule and the two canimid.
    # And the way into the lab unlocks Poppin' Pustules (992), which the first pustule starts.
    test "an Exile rides into Level 1: a pustule counts for 992 and 8160, a vial at one for 8161",
         %{id: id} do
      save(id, 8160, [0])
      save(id, 8161, [0])
      {zone, guid} = arrive(id, 33_438, @exile)
      refute unlocked?(zone, guid, @poppin_pustules)

      ride(zone, guid, 33_463, 33_464)

      assert eventually(fn -> unlocked?(zone, guid, @poppin_pustules) end, 3_000),
             "the ride into the lab did not unlock it"

      # The vial goes at the pustule furthest from a canimid, so that it hits no other unit of the group.
      canimid = units(zone, @canimid, marker(34_722), radius(34_722))
      pustules = units(zone, [@pustule], marker(34_722), radius(34_722))
      assert length(pustules) > 1

      alone =
        Enum.max_by(pustules, fn p ->
          canimid |> Enum.map(&distance(&1.entity.position, p.entity.position)) |> Enum.min()
        end)

      move(zone, guid, beside(alone.entity.position, 10.0))

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @vial,
        target_id: alone.entity.guid,
        client_cast_id: 1,
        ground_position: alone.entity.position,
        confirm_cast: true
      })

      assert eventually(fn -> hd(objectives(id, 8161)) >= 1 end, 8_000),
             "the vial at a pustule: #{inspect(saved(id, 8161))}"

      assert objectives(id, 8160) == [0]
      refute Map.has_key?(challenges(zone, guid).active, @poppin_pustules)

      [first | others] = Enum.reject(pustules, &(&1.entity.guid == alone.entity.guid))
      samples = kill_and_collect(zone, guid, first)

      assert eventually(
               fn -> match?(%{count: 1}, challenges(zone, guid).active[@poppin_pustules]) end,
               3_000
             ),
             "the first kill did not start the challenge"

      # Not every pustule leaves a sample.
      samples =
        Enum.reduce_while(others, samples, fn pustule, samples ->
          if samples > 0,
            do: {:halt, samples},
            else: {:cont, kill_and_collect(zone, guid, pustule)}
        end)

      assert samples > 0

      assert eventually(fn -> objectives(id, 8160) == [samples] end, 5_000),
             inspect(saved(id, 8160))

      assert script_errors(zone) == []
    end
  end

  describe "every room can be entered and left" do
    test "each pad carries a player in and back out", %{id: id} do
      {zone, guid} = arrive(id, 33_429, @exile)

      # {in, out}: the pad stepped on and where it leads, there and back.
      inward = [
        {33_429, 33_438},
        {33_463, 33_464},
        {33_439, 33_440},
        {33_441, 33_442},
        {33_443, 34_669}
      ]

      for {from, to} <- inward, do: ride(zone, guid, from, to)
      for {from, to} <- Enum.reverse(inward), do: ride(zone, guid, to, from)
    end

    test "Level 3 has a way out to the Divergence that needs no way back through the labs", %{
      id: id
    } do
      {zone, guid} = arrive(id, 33_442, @dominion)
      ride(zone, guid, 34_959, 35_487)
      ride(zone, guid, 33_438, 33_429)
    end

    test "the shaft: one platform waits at the top and one at the foot, and each goes to the other end",
         %{id: id} do
      {zone, _guid} = arrive(id, 33_443, @exile)
      assert length(creatures_of(zone, 41_719, marker(33_443), 60.0)) == 2

      {x, foot, z} = marker(33_443)
      {_, top, _} = marker(35_482)
      assert top - foot > 30.0

      lifts =
        for %{"creature_id" => 41_719} = record <- Lifts.for_world(@grimvault) do
          {:ok, lift} = Lifts.build(record["spline"], record)
          lift
        end

      # (`bottom` is where a lift rests, the start of its spline.)
      assert [down, up] = Enum.sort_by(lifts, &(-elem(&1.bottom, 1)))

      for {lift, from, to} <- [{down, top, foot}, {up, foot, top}] do
        assert abs(elem(lift.bottom, 1) - from) < 2.0
        assert abs(elem(lift.top, 1) - to) < 2.0
        # Both ends lie in the shaft, a few steps from its pad.
        for {lx, _, lz} <- [lift.bottom, lift.top],
            do: assert(distance({lx, 0.0, lz}, {x, 0.0, z}) < 30.0)

        # A player who stands on it goes with it, at a speed no fall has.
        aboard = %{1 => lift.bottom}
        {lift, nil} = Lifts.step(lift, 0, aboard)
        assert {_, {:go, :top}} = Lifts.step(lift, lift.board_ms, aboard)
        assert abs(top - foot) / (lift.up.cycle_ms / 1000) < 10.0
      end
    end

    # (the pad of the Divergence and that of Level 1 have other names: `into_the_phagelabs_test.exs`)
    # (the client's type of a thing that is used and never fights: the vents of 8157 are of a hostile faction)
    @thing 10
    test "both ends of every pad are free: nothing designed stands on one, no enemy within 30 m" do
      ends =
        for t <- Teleporters.list(),
            String.starts_with?(t.id, ["phagelab-", "vorions-"]),
            {at, radius} <- [
              {t.position, Map.get(t, :radius) || Teleporters.radius()},
              {t.to.position, Teleporters.radius()}
            ],
            do: {t.id, at, radius}

      assert length(ends) == 14

      close =
        for {pad, at, radius} <- ends,
            s <- DesignedSpawns.for_world(@grimvault),
            d = distance(List.to_tuple(s.position), at),
            d <= radius or (d < 30.0 and s.entity_type != @thing and enemy?(s)),
            uniq: true,
            do: {pad, s.creature_id, s.quest_id}

      assert close == []
    end

    test "the scientists are enemies of both sides and fight, the three Caretakers are of neither" do
      placed = fn ids ->
        Enum.filter(DesignedSpawns.for_world(@grimvault), &(&1.creature_id in ids))
      end

      scientists = placed.(@scientists)
      assert length(scientists) == 4
      assert Enum.all?(scientists, &enemy?/1)
      refute Enum.any?(scientists, & &1.stand_in)

      assert length(placed.([@caretaker])) == 2
      assert [below] = placed.([@caretaker_below])
      assert distance(List.to_tuple(below.position), marker(@level_3_post)) < 0.5
      refute Enum.any?(placed.([@caretaker, @caretaker_below]), &enemy?/1)
    end

    test "each Caretaker faces as his location does" do
      for {creature, post} <- [
            {@caretaker, @divergence_post},
            {@caretaker, @level_2_post},
            {@caretaker_below, @level_3_post}
          ] do
        assert [him] =
                 Enum.filter(DesignedSpawns.for_world(@grimvault), fn s ->
                   s.creature_id == creature and
                     distance(List.to_tuple(s.position), marker(post)) < 0.5
                 end)

        l = location(post)
        assert_in_delta hd(him.rotation), 2 * :math.atan2(l.facing1, l.facing3), 0.001
      end
    end
  end

  describe "death and /c stuck in every room" do
    setup do
      saved =
        for key <- [:death_penalty, :death_overrides, :stuck],
            do: {key, Application.fetch_env(:bezgelor_world, key)}

      Application.put_env(:bezgelor_world, :death_penalty, :gentle)
      Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 0})
      Application.put_env(:bezgelor_world, :stuck, wait_ms: 60)

      on_exit(fn ->
        for {key, value} <- saved do
          case value do
            {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
            :error -> Application.delete_env(:bezgelor_world, key)
          end
        end
      end)
    end

    for faction <- [@exile, @dominion] do
      test "a player of faction #{faction} who dies in any of them wakes on the surface", %{
        id: id
      } do
        zone = grimvault()

        for {{room, marker_id}, n} <- Enum.with_index(@rooms) do
          guid = stand(zone, id + n * 1_000_000, marker_id, unquote(faction))
          assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
          Instance.resurrect(zone, guid, Death.flag(:holocrypt))
          assert_receive {:teleport_to, %{source: :holocrypt} = location}, 5_000, "#{room}"
          assert_outside(location, unquote(faction))
          {:ok, _} = Instance.leave(zone, guid)
        end
      end

      test "/c stuck takes a player of faction #{faction} from any of them to the surface", %{
        id: id
      } do
        zone = grimvault()

        for {{room, marker_id}, n} <- Enum.with_index(@rooms) do
          guid = stand(zone, id + n * 1_000_000, marker_id, unquote(faction))
          Cooldowns.clear(id + n * 1_000_000)
          assert {:ok, _} = Instance.stuck_start(zone, guid, %{bind: nil}), "#{room}"
          assert_receive {:teleport_to, %{source: :stuck} = location}, 5_000, "#{room}"
          assert_outside(location, unquote(faction))
          {:ok, _} = Instance.leave(zone, guid)
        end
      end
    end

    # A few steps from the pad they came in by.
    defp stand(zone, id, marker_id, faction) do
      guid = join(zone, id, marker_id, faction)
      move(zone, guid, beside(marker(marker_id), 8.0))
      flush_teleports()
      guid
    end

    # A Holo-Crypt of the map that the player's side may use, far from the labs.
    defp assert_outside(location, faction) do
      assert location.world_id == @grimvault

      side = %{@exile => :exile, @dominion => :dominion}[faction]

      wakes =
        for crypt <- HoloCrypt.map_crypts()[@grimvault], crypt.side in [nil, side], do: crypt.wake

      assert Enum.any?(wakes, &(distance(&1, location.position) < 0.5)), inspect(location)

      for {room, marker_id} <- @rooms,
          do: assert(distance(location.position, marker(marker_id)) > 1_000.0, "#{room}")
    end
  end

  describe "the Techno-Core's two quests of the Caretaker" do
    test "8355 and 8604 are offered by his calls in the Techno-Core" do
      for {quest, faction} <- [
            {8355, @exile},
            {8355, @dominion},
            {8604, @exile},
            {8604, @dominion}
          ],
          do:
            assert(
              Communicator.offers?(quest, caller(QuestLog.new(), faction)),
              "quest #{quest}"
            )

      for quest <- [8355, 8604] do
        assert [call | _] = Communicator.delivering(quest)
        assert call.worldZoneId == 2273
        {:ok, info} = Info.get(quest)
        assert Info.communicator_received?(info)
      end

      # Floor 1, where the first pad of the Core lands, is in that zone.
      assert 2273 in WorldZone.ancestors(location(33_307).worldZoneId)
    end

    # A tougher agent is worth more of the step (`Quest.KillCredit`): 15 kills are the most it takes.
    test "8355: every agent of the Entity on Floor 4 counts, until the step is done", %{id: id} do
      come_back_soon()
      save(id, 8355, [0])
      {zone, guid} = arrive(id, 41_213, @exile)
      kinds = [41_879, 41_880, 41_881, 41_882, 41_883, 41_884, 51_743, 50_224, 50_225, 50_226]
      assert length(units(zone, kinds, marker(41_213), 200.0)) == 10

      Enum.reduce_while(1..15, [0], fn _, before ->
        unit = next_alive(zone, kinds)
        kill(zone, guid, unit)

        assert eventually(fn -> objectives(id, 8355) != before end, 5_000),
               "Creature2 #{unit.entity.creature_id} counted nothing: #{inspect(saved(id, 8355))}"

        if state(id, 8355) == @achieved, do: {:halt, []}, else: {:cont, objectives(id, 8355)}
      end)

      assert state(id, 8355) == @achieved, inspect(saved(id, 8355))
      hand_in_by_call(zone, guid, id, 8355)
      assert script_errors(zone) == []
    end

    test "8604: a Defiled Protector at full health is not rebooted; eight at half their health are, two at a time",
         %{id: id} do
      come_back_soon()
      save(id, 8604, [0])
      {zone, guid} = arrive(id, 41_213, @exile)
      assert [unit, _] = units(zone, [@protector], marker(41_213), 200.0)
      move(zone, guid, beside(unit.entity.position, 8.0))
      reboot(zone, guid, unit.entity.guid, 1)
      refute eventually(fn -> objectives(id, 8604) != [0] end, 4_000)

      # A rebooted one is spent for this player: it goes from their view and is there again after its respawn time.
      for n <- 1..8 do
        protector = next_alive(zone, [@protector], &shown?(zone, guid, &1))
        target = protector.entity.guid
        move(zone, guid, beside(protector.entity.position, 8.0))
        weaken(zone, guid, target)
        reboot(zone, guid, target, n + 1)

        assert eventually(fn -> objectives(id, 8604) == [n] end, 8_000),
               "reboot #{n} counted nothing: #{inspect(Instance.get_creature(zone, target).entity.health)}"

        assert eventually(fn -> not shown?(zone, guid, protector) end, 3_000),
               "the rebooted one stays"
      end

      assert state(id, 8604) == @achieved
      hand_in_by_call(zone, guid, id, 8604)
      assert script_errors(zone) == []
    end

    defp come_back_soon do
      TimeScale.put_factor!(100)
      on_exit(fn -> TimeScale.put_factor!(1) end)
    end

    defp shown?(zone, guid, unit),
      do: not MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid)

    # One that lives, of those on Floor 4: waits for the next to come back when none does.
    defp next_alive(zone, kinds, ready? \\ fn _ -> true end) do
      unit =
        eventually(
          fn ->
            zone
            |> units(kinds, marker(41_213), 200.0)
            |> Enum.find(&(&1.entity.health > 0 and ready?.(&1)))
          end,
          60_000
        )

      assert unit, "none of #{inspect(kinds)} came back"
      unit
    end

    # "Report to the Caretaker via your Datachron".
    defp hand_in_by_call(zone, guid, id, quest) do
      Instance.quest_complete(zone, guid, quest, 0, true)

      assert eventually(fn -> state(id, quest) == @completed end, 3_000),
             "quest #{quest} was not taken in by the call"
    end
  end

  # -- steps ---------------------------------------------------------------------------------------------------

  defp grimvault(opts \\ []),
    do:
      start_zone(
        [
          world_id: @grimvault,
          # (the scripts a live zone runs, the pustules' among them)
          scripts: nil,
          instance_id: 870_000 + System.unique_integer([:positive]),
          load_timeout: 120_000
        ] ++ opts
      )

  # The player stands 12 m from a marker of the Phagelabs or the Core.
  defp join(zone, id, marker_id, faction) do
    guid =
      enter(zone, connection(),
        id: id,
        position: beside(marker(marker_id), 12.0),
        health: 50_000_000,
        character: [level: 50, faction_id: faction]
      )

    collect_packets(200)
    guid
  end

  defp arrive(id, marker_id, faction, opts \\ []) do
    zone = grimvault(opts)
    guid = join(zone, id, marker_id, faction)

    # (the zone caps the health of `enter/3` at the character's own, and the enemies round a quest unit wear that down)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    {zone, guid}
  end

  # A player as the calls' conditions read them (`PlayerQuests`).
  defp caller(log, faction) do
    player = %{level: 50, race: 1, class: 1, faction: faction, log: log}

    Map.put(player, :deliverable?, fn quest ->
      {:ok, info} = Info.get(quest)

      QuestLog.quest_state(log, quest) == nil and
        QuestLog.meets_prerequisites?(log, info, player)
    end)
  end

  # Taken as the client does: from the giver beside the player or from the call that delivers it.
  defp take(zone, guid, id, quest) do
    Instance.quest_accept(zone, guid, quest)

    assert eventually(fn -> state(id, quest) in [@accepted, @achieved] end, 3_000),
           "quest #{quest} was not taken"
  end

  defp hand_in(zone, guid, id, quest, receiver, location) do
    assert [unit | _] = nearest(zone, receiver, marker(location), 5.0),
           "Creature2 #{receiver} does not stand at WorldLocation2 #{location}"

    move(zone, guid, beside(unit.entity.position, 2.0))
    Instance.entity_interact(zone, guid, unit.entity.guid)
    Instance.quest_complete(zone, guid, quest, 0, false)

    assert eventually(fn -> state(id, quest) == @completed end, 3_000),
           "quest #{quest} was not taken in: #{inspect(saved(id, quest))}"
  end

  # Walks onto the pad at marker `from`; the player is carried to marker `to` and stands there.
  defp ride(zone, guid, from, to) do
    flush_teleports()
    walk(zone, guid, beside(marker(from), 12.0), marker(from))

    receive do
      {:teleport_to, location} ->
        assert distance(location.position, marker(to)) < 1.3,
               "WorldLocation2 #{from} led to #{inspect(location.position)}, not to #{to}"

        land(zone, guid, location.position)
        # The connection reports the WorldZone of the landing, as the client does.
        Instance.zone_entered(zone, guid, location(to).worldZoneId)
    after
      5_000 -> flunk("the pad at WorldLocation2 #{from} carries nobody")
    end
  end

  # The player is put down on a pad, a few steps about it included: nobody is carried on.
  defp land(zone, guid, {x, y, z} = position) do
    Instance.player_relocated(zone, guid, position, {0.0, 0.0, 0.0})

    for {dx, dz} <- [{0.0, 0.0}, {2.0, 0.0}, {0.0, 3.0}, {-5.0, 0.0}, {0.0, 0.0}],
        do: move(zone, guid, {x + dx, y, z + dz})

    refute_receive {:teleport_to, _}, Teleporters.carry_delay_ms() + 300
  end

  # One at a time: a new activation replaces the one in flight, so each waits until the one before has counted.
  defp use_and_count(zone, guid, id, quest, unit) do
    before = saved(id, quest)
    move(zone, guid, beside(unit.entity.position, 2.0))
    assert_offered(zone, guid, unit)
    Instance.activate_unit(zone, guid, unit.entity.guid)

    assert eventually(fn -> saved(id, quest) != before end, 10_000),
           "Creature2 #{unit.entity.creature_id} at #{inspect(unit.entity.position)} counts nothing for #{quest}"
  end

  # The vent's spell opens a ClientSideInteraction: the client answers that it started (3) and succeeded (1).
  defp destroy_vent(zone, guid, id, vent) do
    before = saved(id, 8157)
    move(zone, guid, beside(vent.entity.position, 2.0))
    assert_offered(zone, guid, vent)
    <<cast_id::little-32, _::binary>> = start_vent(zone, guid, vent, 5)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)

    assert eventually(fn -> saved(id, 8157) != before end, 10_000),
           "the vent at #{inspect(vent.entity.position)} counts nothing"
  end

  # The press, again after the global cooldown when the one before still runs it: the cast's start packet.
  defp start_vent(_zone, _guid, vent, 0),
    do: flunk("using the vent at #{inspect(vent.entity.position)} cast nothing")

  defp start_vent(zone, guid, vent, tries) do
    collect_packets(100)
    Instance.activate_unit(zone, guid, vent.entity.guid)

    case vent_started(System.monotonic_time(:millisecond) + 1_500) do
      nil -> start_vent(zone, guid, vent, tries - 1)
      packet -> packet
    end
  end

  defp vent_started(deadline) do
    receive do
      {:sent, :server_spell_start, packet, _verdict} ->
        if started_spell(packet) == @vent_spell, do: packet, else: vent_started(deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> nil
    end
  end

  # ServerSpellStart: the cast's id (32 bits), then the Spell4 id (18).
  defp started_spell(packet) do
    {:ok, _cast, reader} = PacketReader.read_uint32(PacketReader.new(packet))
    {:ok, spell, _} = PacketReader.read_bits(reader, 18)
    spell
  end

  # The event starts when a player lands in the Sanctuary; its twelve captured lanterns, lit, bring Vorion.
  defp defeat_vorion(zone, guid) do
    assert eventually(
             fn -> match?(%{@vorions_event => %{status: :active}}, public_events(zone)) end,
             10_000
           ),
           inspect(public_events(zone))

    anchor = Definitions.get(@vorions_event).anchor
    vorions = fn -> for v <- units(zone, [@vorion], anchor, 260.0), v.entity.health > 0, do: v end
    assert vorions.() == []
    lanterns = creatures_of(zone, @vorions_lantern, anchor, 260.0)
    assert length(lanterns) == 12

    for lantern <- lanterns do
      before = public_events(zone)[@vorions_event][:objectives]
      move(zone, guid, beside(lantern.entity.position, 2.0))
      assert_offered(zone, guid, lantern)
      Instance.activate_unit(zone, guid, lantern.entity.guid)

      assert eventually(
               fn -> public_events(zone)[@vorions_event][:objectives] != before end,
               10_000
             ),
             "the lantern at #{inspect(lantern.entity.position)} counts nothing"
    end

    assert eventually(fn -> vorions.() != [] end, 10_000), inspect(public_events(zone))
    [vorion] = vorions.()
    kill(zone, guid, vorion)
  end

  defp kill(zone, guid, %{entity: %{guid: unit, position: at, health: health}}) do
    move(zone, guid, beside(at, 2.0))
    assert {:ok, :killed, _} = damage(zone, unit, guid, health * 10)
  end

  # The kill leaves what a collecting step wants on the ground (`Quest.KillDrops`), and the player picks it up. Returns
  # how many pieces lay there.
  defp kill_and_collect(zone, guid, unit) do
    kill(zone, guid, unit)
    bags = virtual_bags(zone)
    for bag <- bags, do: Instance.loot(zone, guid, {:loot_item, bag.id})
    assert eventually(fn -> virtual_bags(zone) == [] end, 5_000)
    bags |> Enum.map(& &1.drop.count) |> Enum.sum()
  end

  defp virtual_bags({world, instance}) do
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    Enum.filter(Instance.loot_list(pid).drops, &(&1.drop.kind == :virtual))
  end

  # Down to between a third and half of its health, whatever the hits in between are worth.
  defp weaken(zone, guid, unit) do
    %{health: health, max_health: max} = Instance.get_creature(zone, unit).entity

    if health > max / 2 do
      damage(zone, unit, guid, max(health - div(max, 5) * 2, 1))
      weaken(zone, guid, unit)
    end
  end

  defp reboot(zone, guid, target, cast) do
    at = Instance.get_creature(zone, target).entity.position

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @reboot,
      target_id: target,
      client_cast_id: cast,
      ground_position: at,
      confirm_cast: true
    })
  end

  defp hurt?(zone, unit) do
    case Instance.get_creature(zone, unit) do
      %{entity: e} -> e.health < e.max_health
      nil -> true
    end
  end

  defp enemy?(%{faction1: faction}) when is_integer(faction),
    do: Enum.any?([@exile, @dominion], &(Faction.disposition(faction, &1) == :hostile))

  defp enemy?(_), do: false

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

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges

  defp unlocked?(zone, guid, challenge),
    do: match?(%{unlocked: true}, challenges(zone, guid).records[challenge])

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

  defp units(zone, creatures, at, range),
    do: Enum.flat_map(creatures, &nearest(zone, &1, at, range))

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
