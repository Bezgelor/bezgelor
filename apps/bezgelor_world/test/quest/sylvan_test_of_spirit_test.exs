defmodule BezgelorWorld.Quest.SylvanTestOfSpiritTest do
  @moduledoc """
  Sylvan Test of Spirit (Quest2 7023, Celestion, level 9; GitHub #3918, #1075, #2685), after a recording of the live
  servers (https://www.youtube.com/watch?v=L5Cy1bhWilY, 1:04 to 2:46): taking the quest from Consort Yaenna turns the
  player into the Spirit Vind, a vehicle with bar 333 (Sense, Dig, Jump, Dismount) in the class bar's place. Sense
  (Spell4 36715) sends a Scent Trail along a spline of the client's to the first of three Dig Spots, Dig (38040) digs at
  one within 5 m, and the next trail sets out by itself. Both steps on the tracker are done by the third dig alone.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Terrain, ZoneMap}
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.WorldZone
  alias BezgelorWorld.Scripts.SylvanTestOfSpirit
  alias BezgelorWorld.Scripts.SylvanTestOfSpirit.Bar
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, StepForms, ZoneAbilities}
  alias BezgelorWorld.Zone.{CreatureRest, Mounts}

  @quest 7023
  @dig 38_040
  @sense 36_715
  @dig_steps [12_826, 12_827, 12_828]
  # The Dig Spots (creature_spawns.json, world 51), in the order of the dig steps; each is within
  # 1.5 m of its WorldLocation2 (25525, 25526, 25527) and over 100 m from the next.
  @spots [
    {33_216, {2628.728, -931.8564, -2618.818}},
    {33_224, {2741.186, -924.9442, -2629.61}},
    {33_225, {2840.573, -920.4353, -2600.806}}
  ]
  @exile 167
  # Spell4 36424 "Q7023 - Spirit Vind Disguise": Disguise as the Spirit Vind (33217) and
  # ActionBarSet 333 (Sense, Dig, Jump Hover). Consort Yaenna (33221), where the talk step is done.
  @vind_form 36_424
  @yaenna 33_221
  @yaenna_at {2671.258, -923.8444, -2436.083}
  @vind 33_217
  @bar 333
  @trails [33_496, 33_498, 33_499]

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{}

  test "Dig is the ability of the three dig steps and, as Sense, on the vind's bar and not on the tracker" do
    for step <- @dig_steps, do: assert(ZoneAbilities.spell_for(step) == @dig)
    assert Enum.sort(ZoneAbilities.objectives_of(@dig)) == @dig_steps
    assert ZoneAbilities.anywhere?(@dig)
    assert {7, @sense} = BezgelorData.Store.action_bar_shortcut(@bar, 0)
    assert {7, @dig} = BezgelorData.Store.action_bar_shortcut(@bar, 1)

    for progress <- [[1, 0, 0, 0, 0, 0], [1, 1, 1, 0, 0, 0]] do
      log = QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])
      assert Abilities.wanted(log) == MapSet.new()
    end
  end

  # The splines no table names: each starts where the one before ends and ends at its dig's Dig Spot.
  test "each Scent Trail's way ends at its Dig Spot" do
    ways =
      for %{way: way} <- Bar.digs() do
        {:ok, spline} = BezgelorData.Store.get_spline(way)
        for n <- spline.nodes, do: {n.position0, n.position1, n.position2}
      end

    starts = [@yaenna_at | Enum.map(@spots, &elem(&1, 1))]

    for {way, start, {_, spot}} <- Enum.zip([ways, starts, @spots]) do
      assert flat(hd(way), start) < 16.0
      assert flat(List.last(way), spot) < 4.0
    end
  end

  defp flat({x, _, z}, {ax, _, az}), do: :math.sqrt((x - ax) * (x - ax) + (z - az) * (z - az))

  # The map has no area for a 32 m square of the glade, 10 m from the first Dig Spot.
  test "over ground the map has no area for, a form on stays on and none is put on" do
    log =
      QuestLog.new([
        %{id: @quest, state: 1, flags: 2, objectives: [1, 1, 1, 0, 0, 0], reset: nil}
      ])

    hole = %{world_id: 51, position: {2600.0, -930.0, -2640.0}, area: nil, open: true}
    on = MapSet.new([@vind_form])

    assert StepForms.wanted(log, %{hole | area: 300}) == on
    assert StepForms.wanted(log, hole, on) == on
    assert StepForms.wanted(log, hole) == MapSet.new()

    # Not in another world, in an instance, or in an area the map does know.
    assert StepForms.wanted(log, %{hole | world_id: 22}, on) == MapSet.new()
    assert StepForms.wanted(log, %{hole | open: false}, on) == MapSet.new()
    assert StepForms.wanted(log, %{hole | area: 1_828}, on) == MapSet.new()
    # Nor once the quest is done.
    done =
      QuestLog.new([
        %{id: @quest, state: 2, flags: 2, objectives: [1, 1, 1, 1, 1, 1], reset: nil}
      ])

    assert StepForms.wanted(done, hole, on) == MapSet.new()
  end

  # A server without the client's zone map files knows the area by the client's report only.
  test "without the map's file the form goes by the area the client reports" do
    assert StepForms.area({:ok, 300}, 1_828) == 300
    assert StepForms.area(:none, 300) == nil
    assert StepForms.area(:unknown, 300) == 300
    for none <- [0, nil], do: assert(StepForms.area(:unknown, none) == nil)

    log =
      QuestLog.new([
        %{id: @quest, state: 1, flags: 2, objectives: [1, 1, 1, 0, 0, 0], reset: nil}
      ])

    # (at the first Dig Spot, over 100 m from Yaenna's own marker)
    {_, at} = hd(@spots)
    on = MapSet.new([@vind_form])
    place = &%{world_id: 51, position: at, area: StepForms.area(:unknown, &1), open: true}

    assert StepForms.wanted(log, place.(300)) == on
    assert StepForms.wanted(log, place.(1_828), on) == MapSet.new()
  end

  # Reports: "after Yaenna's transformation into a Vind the character's appearance does not
  # change and the tracking spell is refused". The quest text says "Speak to Yaenna to be
  # transformed"; the transformation is 36424, which nothing in the client data casts.
  test "the Spirit Vind form is the form of the steps after the talk with Yaenna" do
    assert [%{quest: @quest, index: 1, spell4_id: @vind_form, set: @bar, vehicle: @vind} = rule] =
             StepForms.rules()

    assert StepForms.rule_of(@vind) == rule
    assert Mounts.vehicle_bar(%{creature_id: @vind}) == rule.set

    log = fn state, objectives ->
      QuestLog.new([%{id: @quest, state: state, flags: 2, objectives: objectives, reset: nil}])
    end

    assert StepForms.wanted(log.(1, [0, 0, 0, 0, 0, 0])) == MapSet.new()
    assert StepForms.wanted(log.(1, [1, 0, 0, 0, 0, 0])) == MapSet.new([@vind_form])
    assert StepForms.wanted(log.(1, [1, 1, 1, 1, 0, 0])) == MapSet.new([@vind_form])
    # The digs done (Achieved): the form goes.
    assert StepForms.wanted(log.(2, [1, 1, 1, 1, 1, 1])) == MapSet.new()
  end

  describe "an Exile at Yaenna holding the quest, the talk not done" do
    setup do
      id = 74_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0, 0, 0, 0],
        reset: nil
      })

      # "Trials of a Matria", which comes before it.
      MemoryStore.save_quest(id, %{id: 7357, state: 3, flags: 0, objectives: [1], reset: nil})

      zone =
        start_zone(
          scripts: [{:quest, @quest, SylvanTestOfSpirit, %{}}, {:spell, [@sense, @dig], Bar, %{}}],
          world_id: 51,
          instance_id: 841_000 + System.unique_integer([:positive])
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: @yaenna_at,
          character: [level: 9, faction_id: @exile, race: 1]
        )

      collect_packets(200)
      {:ok, id: id, zone: zone, guid: guid}
    end

    test "the talk with Yaenna makes the player the vind, until the quest is dropped", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      refute vind?(zone, guid)
      # TalkTo (QuestObjectiveType 3) Consort Yaenna.
      Instance.quest_objective(zone, guid, 3, @yaenna)
      assert eventually(fn -> quest(id)[:objectives] == [1, 0, 0, 0, 0, 0] end, 2_000)
      assert eventually(fn -> vind?(zone, guid) end, 1_000)
      # (a vehicle, not a look the player wears: that left the class bar in place)
      refute @vind_form in auras(zone, guid)
      packets = collect_packets(300)

      assert Enum.any?(packets, &shows_bar?(&1, 0, @bar)),
             "bar 333 in the vehicle slot, the class bar's place"

      assert 309_368 in panels(packets)

      Instance.quest_abandon(zone, guid, @quest)
      assert eventually(fn -> not vind?(zone, guid) end, 2_000), "the form goes with the quest"
      assert Enum.any?(collect_packets(300), &shows_bar?(&1, 0, 0))
    end

    test "taking the quest from Yaenna does the step at once", %{id: id, zone: zone, guid: guid} do
      Instance.quest_abandon(zone, guid, @quest)
      collect_packets(300)
      Instance.quest_accept(zone, guid, @quest)
      assert eventually(fn -> quest(id)[:objectives] == [1, 0, 0, 0, 0, 0] end, 3_000)
      assert eventually(fn -> vind?(zone, guid) end, 1_000)
    end

    test "Sense sends one trail, along the way to the first Dig Spot, and leaves its step open",
         %{
           id: id,
           zone: zone,
           guid: guid
         } do
      Instance.quest_objective(zone, guid, 3, @yaenna)
      assert eventually(fn -> vind?(zone, guid) end, 2_000)
      # The client numbers the presses of this bar with the vehicle slot, 0.
      assert :cast == bar(zone, guid, 0)
      assert eventually(fn -> trails(zone, @yaenna_at) != [] end, 5_000)
      assert [33_496] = trails(zone, @yaenna_at), "one trail, not one for each dig"
      Process.sleep(2_000)
      [%{entity: %{position: at}}] = creatures_of(zone, 33_496, @yaenna_at)
      assert flat(at, @yaenna_at) > 10.0

      # (the way begins 15 m west of her; the straight line to the hole goes north and is at x 2667 by now)
      assert elem(at, 0) < 2_655.0
      assert quest(id)[:objectives] == [1, 0, 0, 0, 0, 0]
    end

    test "an ability of the class starts nothing in the form", %{zone: zone, guid: guid} do
      Instance.quest_objective(zone, guid, 3, @yaenna)
      assert eventually(fn -> vind?(zone, guid) end, 2_000)
      collect_packets(300)
      # Quick Draw's Spell4Base, as ClientCastSpell names it.
      Instance.cast_spell(zone, guid, %{
        spell4_base_id: 20_684,
        tier: 1,
        target_id: 0,
        client_cast_id: 5
      })

      _ = Instance.info(zone)
      refute Enum.any?(collect_packets(500), &match?({:server_spell_start, _}, &1))
      assert vind?(zone, guid)
    end

    test "who gets out has to ask Yaenna for the form again", %{id: id, zone: zone, guid: guid} do
      Instance.quest_objective(zone, guid, 3, @yaenna)
      assert eventually(fn -> vind?(zone, guid) end, 2_000)
      collect_packets(300)
      Instance.dismount(zone, guid)
      assert eventually(fn -> quest(id)[:objectives] == [0, 0, 0, 0, 0, 0] end, 2_000)
      refute vind?(zone, guid)
      packets = collect_packets(300)
      assert 347_862 in panels(packets)

      # The recording's "You're dismounted": the client writes it for the combat log's mount entry.
      assert Enum.any?(packets, &match?({:server_combat_log, _}, &1))

      Instance.quest_objective(zone, guid, 3, @yaenna)
      assert eventually(fn -> vind?(zone, guid) end, 2_000)
    end

    test "the screen is dark for some 2 s, and no longer for who leaves in that time", %{
      zone: zone,
      guid: guid
    } do
      Instance.quest_objective(zone, guid, 3, @yaenna)
      await_packet(:server_cinematic_white_out)
      refute_packet(:server_cinematic_end, 1_500)
      await_packet(:server_cinematic_end, 2_000)

      Instance.dismount(zone, guid)
      assert eventually(fn -> not vind?(zone, guid) end, 2_000)
      collect_packets(200)
      Instance.quest_objective(zone, guid, 3, @yaenna)
      await_packet(:server_cinematic_white_out)
      {:ok, _} = Instance.leave(zone, guid)
      await_packet(:server_cinematic_end, 500)
    end

    test "Yaenna has a line for who asks again, and none of ours for who takes the quest", %{
      zone: zone,
      guid: guid
    } do
      again = &for {_, {:say, {:creature_id, @yaenna}, {:text_id, 341_558}}} <- actions(&1), do: 1
      Instance.quest_abandon(zone, guid, @quest)
      Instance.quest_accept(zone, guid, @quest)
      assert eventually(fn -> vind?(zone, guid) end, 3_000)
      assert again.(zone) == []
      Instance.dismount(zone, guid)
      assert eventually(fn -> not vind?(zone, guid) end, 2_000)
      Instance.quest_objective(zone, guid, 3, @yaenna)
      assert eventually(fn -> again.(zone) == [1] end, 2_000)
    end

    test "who takes the quest far from Yaenna has to ask her", %{id: id, zone: zone, guid: guid} do
      Instance.quest_abandon(zone, guid, @quest)
      {x, y, z} = @yaenna_at
      Instance.player_moved(zone, guid, {x + 12.0, y, z}, nil)
      Instance.quest_accept(zone, guid, @quest)
      assert eventually(fn -> quest(id)[:state] == 1 end, 2_000)
      refute eventually(fn -> vind?(zone, guid) end, 500)
      assert quest(id)[:objectives] == [0, 0, 0, 0, 0, 0]
    end

    test "a trail is its player's alone", %{zone: zone, guid: guid} do
      test = self()
      other = spawn_link(fn -> other_connection(test) end)
      enter(zone, other, id: 74_000 + System.unique_integer([:positive]), position: @yaenna_at)
      Instance.quest_objective(zone, guid, 3, @yaenna)
      assert eventually(fn -> vind?(zone, guid) end, 2_000)
      collect_packets(300)
      assert :cast == bar(zone, guid, 0)
      assert eventually(fn -> trails(zone, @yaenna_at) != [] end, 5_000)
      [%{entity: %{guid: trail}}] = creatures_of(zone, 33_496, @yaenna_at)
      assert created?(collect_packets(500), trail)
      refute_received {:other, :server_entity_create, <<^trail::little-32, _::bits>>}
    end

    # The form comes on as any mount does, and who mounts loses their duel.
    test "a duel goes on, and the form waits for its end", %{zone: zone, guid: guid} do
      {x, y, z} = @yaenna_at

      foe =
        enter(zone, connection(),
          id: 74_000 + System.unique_integer([:positive]),
          position: {x + 2.0, y, z}
        )

      pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
      duel = fn -> BezgelorWorld.Zone.Duels.duel_of(:sys.get_state(pid).duels, guid) end
      Instance.set_target(zone, guid, foe)
      Instance.duel(zone, guid, :initiate)
      assert eventually(fn -> duel.() != nil end, 2_000)
      Instance.duel(zone, foe, :accept)
      assert eventually(fn -> match?(%{phase: :countdown}, duel.()) end, 2_000)

      assert eventually(fn -> match?(%{phase: :active}, duel.()) end, 7_000)

      Instance.quest_objective(zone, guid, 3, @yaenna)
      refute eventually(fn -> vind?(zone, guid) end, 500)
      assert %{phase: :active} = duel.()

      {:ok, _} = Instance.leave(zone, foe)
      assert eventually(fn -> vind?(zone, guid) end, 2_000)
    end

    test "an item used in the form leaves it on", %{zone: zone, guid: guid} do
      Instance.quest_objective(zone, guid, 3, @yaenna)
      assert eventually(fn -> vind?(zone, guid) end, 2_000)
      ridden = mount(zone, guid).guid
      # (any spell stands for the item's: Sprint 1316, on its user and without a cast time)
      request = %{spell4_id: 1_316, tier: 1, target_id: guid, client_cast_id: 0}
      assert :started = Instance.use_item(zone, guid, request, 0, %{})
      _ = Instance.info(zone)
      assert mount(zone, guid).guid == ridden
    end

    test "a player on a mount of their own is the vind instead", %{zone: zone, guid: guid} do
      ride(zone, guid)
      Instance.quest_objective(zone, guid, 3, @yaenna)
      assert eventually(fn -> vind?(zone, guid) end, 2_000)
    end
  end

  # GitHub #2685: a player who left the last dig undone came to another world still under the
  # Spirit Vind form (36424) with Sense and Dig on bar 333. This describe saves the state such a
  # player had (the talk, Sense and the first dig done) and enters the world twice with it.
  describe "an Exile with the talk, Sense and the first dig done, entering the world" do
    # Sylvan Glade, part of 1580 in Celestion (248), where quest 7023 is given.
    @glade 300
    # Bar 333 is the ActionBarShortcutSet 36424's ActionBarSet aura shows (Sense, Dig, Jump Hover),
    # in the FloatingSpellBar slot the spell's effect word 0 names.
    @bar_set 333
    # The glade's edge east of Yaenna: the map gives area 300 (the glade) at x 2774, z -2683 and
    # area 1828 at z -2684, the terrain level at both (-908.375 m), so the step between them is
    # walkable by the zone's own rule (`Zone.CreatureRest.walkable/3`: at most 0.85 m a metre).
    # The same pair of areas at x 2750 is 300 then 1828 too, but the ground rises 1.31 m in that
    # metre (-906.8125 to -905.5): not a step. 1828 (parents 1957, 1675, 248) is outside the glade
    # (300, parents 1738, 1580, 248) and every zone inside it (1806's parent is 300), in Celestion
    # (248) still.
    @beyond_glade 1828
    @celestion 248
    # The walk out of the glade: x 2774, a metre a step from the glade side of its edge to 1828.
    @walk_x 2774.0
    @walk_zs [-2681.0, -2682.0, -2683.0, -2684.0, -2685.0, -2686.0]

    setup do
      id = 74_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [1, 1, 1, 1, 0, 0],
        reset: nil
      })

      zone =
        start_zone(
          scripts: [{:quest, @quest, SylvanTestOfSpirit, %{}}, {:spell, [@sense, @dig], Bar, %{}}],
          world_id: 51,
          instance_id: 843_000 + System.unique_integer([:positive])
        )

      {:ok, id: id, zone: zone}
    end

    test "the saved log alone puts the form on at Yaenna, in Celestion, with bar 333", %{
      id: id,
      zone: zone
    } do
      # A new session: the entry is what reads the saved log.
      guid = enter_at_yaenna(zone, id, @yaenna_at, @glade)
      # The form's cast takes 2 s: read the packets of that window, then the form.
      packets = collect_packets_for(form_window())

      assert eventually(fn -> vind?(zone, guid) end, form_window()),
             "the entry put no #{@vind_form} on the player of 7023 with the talk done " <>
               "(world #{elem(zone, 0)}, step entry)"

      # Its ActionBarSet: a real ServerShowActionBar of bar 333, and the bar the zone's own info
      # holds (`Zone.PlayerAuras.bar_slots/1`, the reader the bar buttons use).
      assert Enum.any?(packets, &show_bar?(&1, @bar_set)),
             "the entry put #{@vind_form} on without a ServerShowActionBar of bar #{@bar_set} " <>
               "(world #{elem(zone, 0)}, step entry, bars #{inspect(bar_sets(zone, guid))})"

      assert @bar_set in bar_sets(zone, guid),
             "the player holds no bar #{@bar_set} (world #{elem(zone, 0)}, step entry, " <>
               "bars #{inspect(bar_sets(zone, guid))})"

      # The saved progress is as it was: the two digs are still open.
      assert %{state: 1, objectives: [1, 1, 1, 1, 0, 0]} = quest(id)
    end

    test "the same saved log in another world puts nothing on the player nor bar 333", %{
      id: id
    } do
      # A world of its own, outside 51 (`ScriptCase.start_zone/1`): its entry is the ordinary one of
      # a player coming into a world, and the zone the client last reported is deliberately the one
      # in Celestion.
      zone = start_zone(instance_id: 843_500 + System.unique_integer([:positive]))

      guid = enter_at_yaenna(zone, id, @yaenna_at, @glade)

      # The player and the quest are loaded: the absence below is about the form, not about a
      # player or a log that never arrived.
      assert {:ok, %{log: log}} = Instance.command_snapshot(zone, guid)
      assert %{state: 1, objectives: [1, 1, 1, 1, 0, 0]} = log.quests[@quest]
      assert %{state: 1, objectives: [1, 1, 1, 1, 0, 0]} = quest(id)

      # The entry's own effects have resolved (the entry call returned, and `Instance.info/1` is
      # answered after it), so a cast the entry started has its whole 2 s to land here.
      packets = collect_packets_for(form_window())

      refute eventually(fn -> vind?(zone, guid) end, form_window()),
             "the player outside the quest's world got #{@vind_form} " <>
               "(world #{elem(zone, 0)}, step entry, quest #{@quest})"

      refute @bar_set in bar_sets(zone, guid),
             "the player outside the quest's world got bar #{@bar_set} " <>
               "(world #{elem(zone, 0)}, step entry, quest #{@quest})"

      refute Enum.any?(packets, &show_bar?(&1, @bar_set)),
             "the player outside the quest's world was sent bar #{@bar_set} " <>
               "(world #{elem(zone, 0)}, step entry, quest #{@quest})"
    end

    # The same saved log on the glade side, then a walk out of the glade within world 51: the form
    # must go by itself, as an abandon's does, and the bar with it. Then the same points back into
    # the glade: the form comes back once, and walking on inside grants no second one. Nothing is
    # injected: the player walks over ground the terrain has, and the server works the area out from
    # its map, enters the new area and processes the log (the connection's own path,
    # `WorldZone.moved/2` -> `Zone.Instance.zone_entered/3`).
    @tag :terrain
    @tag :zone_map
    test "the form goes when the player walks out of the glade, still in world 51", %{
      id: id,
      zone: zone
    } do
      {world, _instance} = zone

      # Quest 7023 is given in Celestion's Sylvan Glade, in world 51: the walk stays in it.
      assert world == 51, "the zone is not world 51: #{world}"

      # The walk, on the glade side and across its edge: the map's area at each point and the
      # terrain's height there (the height a client on the ground reports), checked before they are
      # used. The walk is walkable by the zone's own rule (`Zone.CreatureRest.walkable/3`: no step
      # rises more than 0.85 m a metre, and no more than 3 m overall).
      points = walk_points(world)
      start = hd(points)
      destination = List.last(points)
      {x, _, start_z} = start
      {^x, _, destination_z} = destination

      assert for({_, _, z} <- points, do: z) == @walk_zs

      assert Enum.map(points, fn point -> ZoneMap.zone_at(world, point) end) ==
               List.duplicate({:ok, @glade}, 3) ++ List.duplicate({:ok, @beyond_glade}, 3)

      assert CreatureRest.walkable(start, {x, destination_z}, &Terrain.height_at(world, &1, &2)),
             "the walk from #{inspect(start)} to {#{x}, #{destination_z}} is not walkable " <>
               "(world #{world}, heights #{inspect(for({_, _, z} <- points, do: Terrain.height_at(world, x, z)))})"

      # A new session in the quest's own world, on the glade side of that walk: the entry reads the
      # saved log, and the form lands there. The player has not been outside the glade before.
      guid = enter_at_yaenna(zone, id, start, @glade)

      assert eventually(fn -> vind?(zone, guid) end, form_window()),
             "the player did not get #{@vind_form} on the glade side to begin with " <>
               "(world #{world}, area #{@glade}, position #{inspect(start)}, quest #{@quest})"

      assert @bar_set in bar_sets(zone, guid),
             "the player on the glade side holds no bar #{@bar_set} to lose " <>
               "(world #{world}, area #{@glade}, spell #{@vind_form})"

      # The quest and its progress before the move; the test shows them unchanged after it.
      assert %{state: 1, objectives: [1, 1, 1, 1, 0, 0]} = quest(id)

      # The player walks: the zone takes each position (`Instance.player_moved/4`, what a client's
      # accepted SetPosition does) and the connection works out the area at it (`WorldZone.moved/2`,
      # on the session's shape as the zone tests' walking ones build it), which enters the area in
      # the zone. The area the session names is the map's, worked out there; nothing here passes an
      # area to it. `Instance.info/1` then answers after the casts, the barrier this file uses.
      session =
        Enum.reduce(points, session(zone, guid, start, @glade), fn position, session ->
          Instance.player_moved(zone, guid, position, nil)
          WorldZone.moved(session, position)
        end)

      _ = Instance.info(zone)

      # The server's area change: the session moved, and the zone's own unit is in the new area.
      assert session.session_data.zone_id == @beyond_glade,
             "the server kept area #{session.session_data.zone_id} at " <>
               "#{inspect(destination)} (world #{world}, wanted #{@beyond_glade})"

      assert {:ok, %{zone_id: @beyond_glade}} = Instance.command_snapshot(zone, guid),
             "the zone's unit is not in #{@beyond_glade} after the move " <>
               "(world #{world}, position #{inspect(destination)})"

      # The move itself took: the zone has the player at the last position the walk sent.
      position = Instance.player_position(zone, guid)

      assert position == destination,
             "the player did not move: it is at #{inspect(position)}, wanted #{inspect(destination)} " <>
               "(world #{world}, area #{@beyond_glade}, spell #{@vind_form})"

      # The destination is outside the glade and every zone inside it, and still in Celestion.
      assert @glade not in [@beyond_glade | WorldZone.ancestors(@beyond_glade)],
             "#{@beyond_glade} is the glade or inside it (world #{world})"

      assert @celestion in [@beyond_glade | WorldZone.ancestors(@beyond_glade)],
             "#{@beyond_glade} is not in Celestion (world #{world})"

      # The same quest, the same progress, still Accepted, in the live log and in the store.
      assert %{state: 1, objectives: [1, 1, 1, 1, 0, 0]} = quest(id)
      assert {:ok, %{log: log}} = Instance.command_snapshot(zone, guid)
      assert %{state: 1, objectives: [1, 1, 1, 1, 0, 0]} = log.quests[@quest]

      # The form goes by itself once the area change has been processed: nothing is removed by
      # hand. A bounded wait, so an absence read too early is not taken for it. (The player was in
      # the glade, a child of 1580 (Celestion) where the quest is given; the walk left it for 1828,
      # another part of Celestion, still world 51.)
      # (`StepForms.leave_ms/0` under the client's own warning)
      assert vind?(zone, guid)

      assert eventually(fn -> not vind?(zone, guid) end, StepForms.leave_ms() + 2_000),
             "the player still has #{@vind_form} after walking out of the glade into " <>
               "#{@beyond_glade} (world #{world}, areas #{@glade} at z #{start_z} -> " <>
               "#{@beyond_glade} at z #{destination_z}, position #{inspect(position)}, " <>
               "spell #{@vind_form})"

      refute @bar_set in bar_sets(zone, guid),
             "the player still holds bar #{@bar_set} after walking out of the glade into " <>
               "#{@beyond_glade} (world #{world}, areas #{@glade} at z #{start_z} -> " <>
               "#{@beyond_glade} at z #{destination_z}, position #{inspect(position)}, " <>
               "spell #{@vind_form})"

      # The way out's own packets, read off before the return's, so the entry's one grant of the
      # form and its bar is not read as the return's: a barrier through the player's connection
      # says every packet of the way out has arrived. (A hide of the bar, sent as the form went,
      # names set 0 and is no grant.)
      outward = flush_connection(zone, guid)

      assert 494_859 in panels(outward)

      assert Enum.count(outward, &show_bar?(&1, @bar_set)) == 1,
             "the way out holds #{Enum.count(outward, &show_bar?(&1, @bar_set))} " <>
               "ServerShowActionBar of bar #{@bar_set}, not the entry's one " <>
               "(world #{world}, areas #{@glade} -> #{@beyond_glade})"

      # The same terrain points back, the current endpoint left out, through the same calls as on
      # the way out: the zone takes each position (`Instance.player_moved/4`) and the connection
      # works out the area at it (`WorldZone.moved/2`). The walk crosses 1828 -> 300 at z -2683 and
      # goes on inside the glade.
      back = points |> Enum.reverse() |> tl()
      {_, _, back_z} = hd(back)
      {_, _, back_last_z} = List.last(back)

      assert for({_, _, z} <- back, do: z) == [-2685.0, -2684.0, -2683.0, -2682.0, -2681.0]

      assert Enum.map(back, &ZoneMap.zone_at(world, &1)) ==
               [{:ok, @beyond_glade}, {:ok, @beyond_glade} | List.duplicate({:ok, @glade}, 3)]

      session =
        Enum.reduce(back, session, fn position, session ->
          Instance.player_moved(zone, guid, position, nil)
          WorldZone.moved(session, position)
        end)

      _ = Instance.info(zone)

      # The return's own packets, in one form window: the form's cast (2 s) and the bar it shows.
      packets = collect_packets_for(form_window())

      # The crossing back took, in the session and in the zone's own unit, and the player stands at
      # the walk's last step.
      assert session.session_data.zone_id == @glade,
             "the server kept area #{session.session_data.zone_id} at " <>
               "#{inspect(List.last(back))} (world #{world}, wanted #{@glade})"

      assert {:ok, %{zone_id: @glade}} = Instance.command_snapshot(zone, guid),
             "the zone's unit is not in #{@glade} after the walk back " <>
               "(world #{world}, position #{inspect(List.last(back))})"

      position = Instance.player_position(zone, guid)

      assert position == List.last(back),
             "the player is at #{inspect(position)}, not #{inspect(List.last(back))} " <>
               "(world #{world}, area #{@glade}, spell #{@vind_form})"

      # The form comes back by itself, and once: over the whole return, the crossing and the steps
      # inside after it, the packets hold exactly one ServerShowActionBar of bar 333 and one cast of
      # the form's own spell, so walking further inside grants no second one.
      assert Enum.count(packets, &show_bar?(&1, @bar_set)) == 1,
             "the walk back was sent #{Enum.count(packets, &show_bar?(&1, @bar_set))} " <>
               "ServerShowActionBar of bar #{@bar_set}, not one (world #{world}, areas " <>
               "#{@beyond_glade} at z #{back_z} -> #{@glade} at z #{back_last_z}, " <>
               "position #{inspect(position)}, spell #{@vind_form})"

      ridden = mount(zone, guid)
      assert %{creature_id: @vind} = ridden
      assert bar_sets(zone, guid) == [@bar_set]

      # Nothing further was granted after that window either.
      refute Enum.any?(flush_connection(zone, guid), &show_bar?(&1, @bar_set))
      assert mount(zone, guid).guid == ridden.guid

      # The same quest, the same accepted progress, in the live log and in the store.
      assert %{state: 1, objectives: [1, 1, 1, 1, 0, 0]} = quest(id)
      assert {:ok, %{log: log}} = Instance.command_snapshot(zone, guid)
      assert %{state: 1, objectives: [1, 1, 1, 1, 0, 0]} = log.quests[@quest]
    end

    # The form's own cast takes 2 s and movement interrupts it (36424, propertyFlags 0x200): a player who
    # runs back in and does not stop had Dig on the tracker, but no form and no bar.
    @tag :terrain
    @tag :zone_map
    test "a player who runs back into the glade and does not stop has the form", %{
      id: id,
      zone: zone
    } do
      {world, _instance} = zone
      points = walk_points(world)
      {x, _, last_z} = outside = List.last(points)

      guid = enter_at_yaenna(zone, id, outside, @beyond_glade)
      refute eventually(fn -> vind?(zone, guid) end, 500), "not in the glade yet"

      # Half a metre every 50 ms, 4 s of it: longer than the spell's own cast.
      start = {session(zone, guid, outside, @beyond_glade), 0}

      {_session, seen} =
        Enum.reduce(1..80, start, fn n, {session, seen} ->
          z = last_z + n * 0.5
          position = {x, Terrain.height_at(world, x, z), z}
          Instance.player_moved(zone, guid, position, nil)
          session = WorldZone.moved(session, position)
          Process.sleep(50)
          {session, seen + if(vind?(zone, guid), do: 1, else: 0)}
        end)

      assert seen > 0, "the form was not put on while the player ran on"
      assert vind?(zone, guid), "the form went again"
      assert @bar_set in bar_sets(zone, guid)
    end

    # A step back of less than the 2 m after which the connection works the area out again.
    @tag :terrain
    @tag :zone_map
    test "who is back in the glade as the form's time is up keeps it", %{id: id, zone: zone} do
      {world, _} = zone
      points = walk_points(world)
      guid = enter_at_yaenna(zone, id, hd(points), @glade)
      assert eventually(fn -> vind?(zone, guid) end, 2_000)
      ridden = mount(zone, guid).guid

      Enum.reduce(points, session(zone, guid, hd(points), @glade), fn position, session ->
        Instance.player_moved(zone, guid, position, nil)
        WorldZone.moved(session, position)
      end)

      assert eventually(fn -> player_info(zone, guid)[:form_leaving] != nil end, 2_000)
      Instance.player_moved(zone, guid, hd(points), nil)

      assert eventually(
               fn -> player_info(zone, guid)[:form_leaving] == nil end,
               StepForms.leave_ms() + 2_000
             )

      assert mount(zone, guid).guid == ridden
    end

    test "a player who lost the form while dead in the glade has it again when they wake", %{
      id: id,
      zone: zone
    } do
      guid = enter_at_yaenna(zone, id, @yaenna_at, @glade)
      assert eventually(fn -> vind?(zone, guid) end, form_window())
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)

      assert eventually(fn -> not vind?(zone, guid) end, 1_000), "a dead player rides nothing"
      refute @bar_set in bar_sets(zone, guid)
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)

      assert eventually(fn -> vind?(zone, guid) end, form_window()),
             "no form after the wake"

      assert @bar_set in bar_sets(zone, guid)
    end

    # The positions of the walk out of the glade: a metre apart at x 2774, each at the terrain's
    # height there (a client on the ground). The first three are the glade (300), the last three
    # 1828 (see the constants above).
    defp walk_points(world) do
      for z <- @walk_zs do
        case Terrain.height_at(world, @walk_x, z) do
          y when is_number(y) ->
            {@walk_x, y, z}

          nil ->
            flunk("no terrain height at {#{@walk_x}, #{z}} in world #{world}")
        end
      end
    end

    # A connection's session as `WorldZone.moved/2` reads it (the fields the area change needs:
    # the world, the instance, the player's unit and position, and the area it has).
    defp session(zone, guid, position, world_zone_id) do
      {world, instance} = zone

      %{
        session_data: %{
          world_id: world,
          instance_id: instance,
          entity_guid: guid,
          entity: %{position: position},
          zone_id: world_zone_id,
          zone_reported: false,
          character_name: "Scripted"
        }
      }
    end

    # The Exile enters at `position`, its client reporting WorldZone `world_zone_id`;
    # `Instance.info/1` then answers after the entry call has been handled, the barrier this file's
    # casts use. (Named for Yaenna, where the saved-log entries are; the walk out of the glade
    # enters at its own start.)
    defp enter_at_yaenna(zone, id, position, world_zone_id) do
      guid =
        enter(zone, connection(),
          id: id,
          position: position,
          character: [level: 9, faction_id: @exile, race: 1, world_zone_id: world_zone_id]
        )

      _ = Instance.info(zone)
      guid
    end

    # How long a form's own cast may take, plus a margin: the window in which its aura lands.
    defp form_window do
      {:ok, spell4} = BezgelorData.Store.get(:spells, @vind_form)
      BezgelorWorld.Spell.CastMethod.duration(spell4) + 2_000
    end

    # The ActionBarShortcutSets the player's ride shows, as the zone's own info holds them (`bar_button/3` reads it).
    defp bar_sets(zone, guid) do
      info = player_info(zone, guid)
      for slot <- Mounts.bar_slots(info), do: Mounts.ride_bar(info, slot)
    end

    # The ServerShowActionBar payload of a set: ShortcutSet (4 bits), ActionBarShortcutSetId (14).
    defp show_bar?({:server_show_action_bar, data}, set) do
      {:ok, _slot, r} = PacketReader.read_bits(PacketReader.new(data), 4)
      {:ok, id, _} = PacketReader.read_bits(r, 14)
      id == set
    end

    defp show_bar?(_packet, _set), do: false

    # Every packet the zone has sent to the player's connection so far, and none it sends after: a
    # barrier message goes round `ScriptCase`'s fake connection behind the packets already cast to
    # it (a call through the zone has had them all sent), and the loop ends at the barrier.
    defp flush_connection(zone, guid) do
      ref = make_ref()
      send(player_info(zone, guid).connection, {:barrier, ref})
      drain_sent(ref, [])
    end

    defp drain_sent(ref, acc) do
      receive do
        {:sent, opcode, data, verdict} ->
          assert verdict == :ok, "#{opcode} rejected by the client: #{inspect(verdict)}"
          drain_sent(ref, [{opcode, data} | acc])

        {:connection_message, {:barrier, ^ref}} ->
          Enum.reverse(acc)
      after
        form_window() ->
          flunk("the connection never answered the barrier: #{inspect(Enum.reverse(acc))}")
      end
    end
  end

  describe "a log or an order the recordings do not have" do
    setup %{progress: progress} do
      id = 74_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: progress,
        reset: nil
      })

      zone =
        start_zone(
          scripts: [{:quest, @quest, SylvanTestOfSpirit, %{}}, {:spell, [@sense, @dig], Bar, %{}}],
          world_id: 51,
          instance_id: 846_000 + System.unique_integer([:positive])
        )

      {_, second} = Enum.at(@spots, 1)

      guid =
        enter(zone, connection(),
          id: id,
          position: second,
          character: [level: 9, faction_id: @exile, race: 1]
        )

      assert eventually(fn -> vind?(zone, guid) end, 3_000)
      {:ok, id: id, zone: zone, guid: guid, at: second}
    end

    # Dig was on the tracker from the accept on, and only the cast of Sense did its step.
    @tag progress: [1, 0, 1, 1, 1, 1]
    test "a log with all three digs done and Sense open is finished by Sense", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      assert :cast == bar(zone, guid, 0)
      assert eventually(fn -> quest(id)[:state] == QuestLog.state(:achieved) end, 5_000)
      assert eventually(fn -> not vind?(zone, guid) end, 1_000)
    end

    # The next way begins 92 m off, and the straight line to its hole would go under the hill between the two.
    @tag :terrain
    @tag progress: [1, 0, 0, 1, 0, 0]
    test "after a dig at the third hole before the second the trail runs over the hill", %{
      zone: zone,
      guid: guid
    } do
      {_, {x, y, z} = third} = List.last(@spots)
      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
      dig(zone, guid)
      assert [_] = creatures_of(zone, 33_498, third, 20.0)
      Process.sleep(1_500)
      [%{entity: %{position: {tx, ty, tz}}}] = creatures_of(zone, 33_498, third)
      assert ty > Terrain.height_at(51, tx, tz) - 1.0
    end

    @tag progress: [1, 0, 0, 0, 0, 0]
    test "after a dig at the second hole first the trail runs from there to the first", %{
      zone: zone,
      guid: guid,
      at: at
    } do
      dig(zone, guid)
      # (creatures near the player: the default range takes in the whole glade)
      assert [%{entity: %{position: here}}] = creatures_of(zone, 33_496, at, 20.0)
      {_, first} = hd(@spots)
      Process.sleep(1_500)
      [%{entity: %{position: there}}] = creatures_of(zone, 33_496, at)
      assert flat(there, first) < flat(here, first) - 10.0
    end
  end

  test "/why names the vind's action bar at a hole, and what the two steps wait for" do
    log =
      QuestLog.new([
        %{id: @quest, state: 1, flags: 2, objectives: [1, 0, 0, 0, 0, 0], reset: nil}
      ])

    hole = %{
      guid: 2,
      type: :creature,
      creature_id: 33_216,
      name: "Dig Spot",
      level: 9,
      faction: 219,
      dead?: false,
      ai_state: :idle,
      distance: 2.0,
      loot: nil,
      tag: nil
    }

    snap = BezgelorWorld.WhyFixtures.snap(%{level: 9, log: log, target: hole})

    assert inspect(BezgelorWorld.Why.Target.explain(snap).findings) =~
             "press Dig on your action bar"

    assert Abilities.on_the_forms_bar(log) |> Enum.map(&elem(&1, 1)) |> Enum.sort() ==
             @dig_steps ++ [12_879]

    for index <- [1, 2] do
      why = inspect(BezgelorWorld.Why.Objective.explain(@quest, index, snap))
      assert why =~ "the third dig does it"
      refute why =~ "I can't tell"
    end
  end

  # [1, 0, 0, 0, 0, 0]: a player of today. [1, 1, 1, 0, 0, 0]: one from before #3918 was mended, when Sense and a map marker
  # did the two steps of the tracker.
  for {name, progress} <- [
        {"today", [1, 0, 0, 0, 0, 0]},
        {"before the change", [1, 1, 1, 0, 0, 0]}
      ] do
    describe "the three digs of a log of #{name}" do
      setup do
        id = 74_000 + System.unique_integer([:positive])
        MemoryStore.reset(id)
        on_exit(fn -> MemoryStore.reset(id) end)

        MemoryStore.save_quest(id, %{
          id: @quest,
          state: 1,
          flags: 2,
          objectives: unquote(progress),
          reset: nil
        })

        zone =
          start_zone(
            scripts: [
              {:quest, @quest, SylvanTestOfSpirit, %{}},
              {:spell, [@sense, @dig], Bar, %{}}
            ],
            world_id: 51,
            instance_id: 840_000 + System.unique_integer([:positive])
          )

        {:ok, id: id, zone: zone}
      end

      @tag timeout: 180_000
      test "each does its step, the trail goes on by itself, and the third ends the form", %{
        id: id,
        zone: zone
      } do
        [{_, first} | _] = @spots

        guid =
          enter(zone, connection(),
            id: id,
            position: first,
            character: [level: 9, faction_id: @exile, race: 1]
          )

        assert eventually(fn -> vind?(zone, guid) end, 3_000)
        collect_packets(200)

        # Out of reach of all three: the dig runs, finds nothing and does nothing.
        {x, y, z} = first
        Instance.player_moved(zone, guid, {x + 10.0, y, z}, nil)
        dig(zone, guid)
        assert panels(collect_packets(300)) == [303_785]
        assert quest(id)[:objectives] == unquote(progress)

        for {{creature_id, {ux, uy, uz} = at}, n} <- Enum.with_index(@spots) do
          assert [_] = creatures_of(zone, creature_id, at, 2.0),
                 "Dig Spot #{creature_id} is spawned"

          Instance.player_moved(zone, guid, {ux + 3.0, uy, uz}, nil)
          # Dig's 5 s cooldown from the last cast.
          Process.sleep(5_100)
          collect_packets(100)
          dig(zone, guid)

          if n < 2 do
            [asked | digs] = [
              Enum.at(unquote(progress), 1) | Enum.drop(quest(id)[:objectives], 3)
            ]

            assert digs == List.duplicate(1, n + 1) ++ List.duplicate(0, 2 - n)

            assert Enum.at(quest(id)[:objectives], 1) == asked,
                   "the step on the tracker waits for the last dig"

            assert trails(zone, at) == [Enum.at(@trails, n + 1)], "the next trail, and it alone"
            assert panels(collect_packets(300)) == [303_817]
            assert vind?(zone, guid)
          end
        end

        assert quest(id)[:objectives] == [1, 1, 1, 1, 1, 1]
        assert quest(id)[:state] == QuestLog.state(:achieved)
        refute vind?(zone, guid)
        assert trails(zone, first) == []
        assert panels(collect_packets(300)) == []
      end
    end
  end

  defp mount(zone, guid), do: player_info(zone, guid)[:mount]
  defp vind?(zone, guid), do: match?(%{creature_id: @vind}, mount(zone, guid))

  defp ride(zone, guid) do
    # Any mount of the player's own: the Grinder.
    Instance.cast_spell(zone, guid, %{spell4_id: 18_990, target_id: guid, client_cast_id: 3})

    assert eventually(
             fn -> match?(%{creature_id: c} when c != @vind, mount(zone, guid)) end,
             5_000
           )
  end

  defp player_info(zone, guid) do
    {world, instance} = zone
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    :sys.get_state(pid).player_info[guid] || %{}
  end

  defp created?(packets, unit),
    do: Enum.any?(packets, &match?({:server_entity_create, <<^unit::little-32, _::bits>>}, &1))

  # Another player's connection: what it is sent comes to the test apart from the first one's.
  defp other_connection(test) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:other, opcode, data})
      _ -> :ok
    end

    other_connection(test)
  end

  defp trails(zone, at),
    do: Enum.flat_map(@trails, fn t -> for _ <- creatures_of(zone, t, at), do: t end)

  # Button `index` of the vind's bar, as the client sends it.
  defp bar(zone, guid, index),
    do:
      Instance.bar_button(zone, guid, %{
        set: 0,
        index: index,
        target: guid,
        position: nil,
        client_cast_id: 20 + index
      })

  # A press of Dig and its 5 s cast.
  defp dig(zone, guid) do
    assert :cast == bar(zone, guid, 1)
    Process.sleep(5_600)
    _ = Instance.info(zone)
  end

  # ServerShowActionBar: the ShortcutSet slot (4 bits) and the ActionBarShortcutSet in it (14), 0 for none.
  defp shows_bar?({:server_show_action_bar, data}, slot, set) do
    {:ok, s, r} = PacketReader.read_bits(PacketReader.new(data), 4)
    {:ok, id, _} = PacketReader.read_bits(r, 14)
    {s, id} == {slot, set}
  end

  defp shows_bar?(_packet, _slot, _set), do: false

  # The texts of the message windows (ServerStoryPanelCustomShow starts with the LocalizedText id).
  defp panels(packets),
    do: for({:server_story_panel_custom_show, <<text::little-32, _::bits>>} <- packets, do: text)

  defp auras(zone, guid),
    do: ((Instance.spell_state(zone, guid) || %{})[:auras] || []) |> Enum.map(& &1.spell4_id)
end
