defmodule BezgelorWorld.Quest.SylvanTestOfSpiritTest do
  @moduledoc """
  Sylvan Test of Spirit (Quest2 7023, Celestion, level 9): nobody had finished it. After the talk
  with Yaenna, the Sense step (12879, SpellSuccess on Spell4 36715, already on the quest tracker)
  and the step done at its three markers (12896), the quest asks for three digs: QuestObjectives
  12826, 12827 and 12828, SucceedCSI on the Dig Spots 33216, 33224 and 33225. A Dig Spot has no
  activate spell, so a right-click on it sends nothing (`Quest.ClientActivation`).

  Retail dug with Spell4 38040 "Q7023 Dig" (tooltip, a 5 s cast): it sits in ActionBarShortcutSet
  333 with Sense, the bar the quest's Spirit Vind disguise (36424) sets, and nothing casts the
  disguise. Its effects are four RavelSignals: one per Dig Spot, each behind a caster prerequisite
  "within 5 m of" the spot's WorldLocation2 (type 16, 25525-25527), and one for "beyond 5 m of
  all three". So Dig is the dig steps' ability on the tracker (`tools/quest_zone_abilities.py`,
  fifth rule), a cast within 5 m of a Dig Spot uses it, and a press farther away is refused.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Terrain, ZoneMap}
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.WorldZone
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, StepForms, ZoneAbilities}
  alias BezgelorWorld.Zone.CreatureRest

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
  @yaenna_at {2671.258, -923.8444, -2436.083}
  # CastResult SpellPreRequisites.
  @prerequisites 0x11

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{}

  test "Dig is the ability of the three dig steps, with a 5 m reach" do
    for step <- @dig_steps, do: assert(ZoneAbilities.spell_for(step) == @dig)
    assert Enum.sort(ZoneAbilities.objectives_of(@dig)) == @dig_steps
    assert ZoneAbilities.radius(@dig) == 5.0

    # Talk, Sense and the marker step done: Dig is on the tracker for the three digs.
    sensed =
      QuestLog.new([
        %{id: @quest, state: 1, flags: 2, objectives: [1, 1, 1, 0, 0, 0], reset: nil}
      ])

    for step <- @dig_steps, do: assert({@dig, step} in Abilities.wanted(sensed))

    # Sense stays the Sense step's ability (SpellSuccess), as before.
    talked =
      QuestLog.new([
        %{id: @quest, state: 1, flags: 2, objectives: [1, 0, 0, 0, 0, 0], reset: nil}
      ])

    assert {@sense, 12_879} in Abilities.wanted(talked)

    dug =
      QuestLog.new([
        %{id: @quest, state: 2, flags: 2, objectives: [1, 1, 1, 1, 1, 1], reset: nil}
      ])

    refute Abilities.allowed?(dug, @dig)
  end

  # Sense's three SummonCreature rows are each behind "objective 3, 4 or 5 of 7023 is active"
  # (prerequisites 12683-12685): each puts the Scent Trail of one dig, and that trail runs to the
  # dig's Dig Spot (designed, `Spell.Summons` "A trail to the step it is for").
  test "each of Sense's Scent Trails has its dig's Dig Spot as its goal" do
    goals =
      for e <- BezgelorData.Store.get_spell4_effects(@sense),
          Map.get(e, :effectType) == BezgelorWorld.Spell.Summons.type(),
          into: %{},
          do: {e.dataBits00, BezgelorWorld.Spell.Summons.goal_creature_id(e)}

    assert goals == %{33_496 => 33_216, 33_498 => 33_224, 33_499 => 33_225}

    # A row with no such prerequisite has no goal: it stays where it is put.
    refute BezgelorWorld.Spell.Summons.goal_creature_id(%{dataBits00: 33_496})
  end

  # The dig steps are hidden objectives (QuestObjective flag 0x08, no full text): the client's
  # QuestTracker draws an objective's ability button only on the rows
  # `Quest:GetVisibleObjectiveData()` returns, so a shortcut on 12826 (reason 2) is never drawn.
  # It goes on the quest (reason 1, `DrawQuestSpell`: "Use quest ability" under the quest), once.
  test "Dig goes on the quest in the tracker, since the dig steps are hidden" do
    sensed =
      QuestLog.new([
        %{id: @quest, state: 1, flags: 2, objectives: [1, 1, 1, 0, 0, 0], reset: nil}
      ])

    assert [%{spell4_id: @dig, reason: 1, source_id: @quest, add: true}] =
             shortcuts(Abilities.packets(MapSet.new(), Abilities.wanted(sensed)))

    # One dig done: nothing changes on the tracker.
    one_dug =
      QuestLog.new([
        %{id: @quest, state: 1, flags: 2, objectives: [1, 1, 1, 1, 0, 0], reset: nil}
      ])

    assert Abilities.packets(Abilities.wanted(sensed), Abilities.wanted(one_dug)) == []

    # The last dig removes it.
    dug =
      QuestLog.new([
        %{id: @quest, state: 2, flags: 2, objectives: [1, 1, 1, 1, 1, 1], reset: nil}
      ])

    assert [%{spell4_id: @dig, reason: 1, source_id: @quest, add: false}] =
             shortcuts(Abilities.packets(Abilities.wanted(one_dug), Abilities.wanted(dug)))

    # Sense's step is visible: its button stays on the objective.
    talked =
      QuestLog.new([
        %{id: @quest, state: 1, flags: 2, objectives: [1, 0, 0, 0, 0, 0], reset: nil}
      ])

    assert %{spell4_id: @sense, reason: 2, source_id: 12_879, add: true} in shortcuts(
             Abilities.packets(MapSet.new(), Abilities.wanted(talked))
           )
  end

  defp shortcuts(packets) do
    for {:player, :server_quest_spell_shortcut, data} <- packets do
      {:ok, spell, r} = PacketReader.read_bits(PacketReader.new(data), 18)
      {:ok, reason, r} = PacketReader.read_bits(r, 3)
      {:ok, source, r} = PacketReader.read_uint32(r)
      {:ok, add, _} = PacketReader.read_bits(r, 1)
      %{spell4_id: spell, reason: reason, source_id: source, add: add == 1}
    end
  end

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
    assert [%{quest: @quest, index: 1, spell4_id: @vind_form, set: 333}] = StepForms.rules()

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

      zone =
        start_zone(world_id: 51, instance_id: 841_000 + System.unique_integer([:positive]))

      guid =
        enter(zone, connection(),
          id: id,
          position: @yaenna_at,
          character: [level: 9, faction_id: @exile, race: 1]
        )

      collect_packets(200)
      {:ok, id: id, zone: zone, guid: guid}
    end

    test "the talk with Yaenna puts the player in vind form with its bar, until the quest is dropped",
         %{id: id, zone: zone, guid: guid} do
      refute @vind_form in auras(zone, guid)

      # TalkTo (QuestObjectiveType 3) Consort Yaenna.
      Instance.quest_objective(zone, guid, 3, 33_221)

      assert eventually(fn -> quest(id)[:objectives] == [1, 0, 0, 0, 0, 0] end, 2_000)

      assert eventually(fn -> @vind_form in auras(zone, guid) end, 4_000),
             "the talk step done puts the player under 36424"

      # Its ActionBarSet: Sense, Dig and Jump Hover on the player's bar.
      assert Enum.any?(collect_packets(300), &match?({:server_show_action_bar, _}, &1))

      # Sense, the first button of the floating bar (slot 7, index 0), casts and does the Sense step; its
      # SummonCreature row for the first open dig puts that dig's Scent Trail unit (33496).
      assert :cast ==
               Instance.bar_button(zone, guid, %{
                 set: 7,
                 index: 0,
                 target: 0,
                 position: @yaenna_at,
                 client_cast_id: 21
               })

      assert eventually(fn -> Enum.at(quest(id)[:objectives], 1) == 1 end, 5_000),
             "Sense from the vind bar does the Sense step"

      assert [trail] = creatures_of(zone, 33_496, @yaenna_at, 30.0),
             "the Scent Trail of the first dig is put by the player"

      # It runs to the first Dig Spot, about 190 m away, and the player is told so.
      [{_, {sx, _, sz}} | _] = @spots
      assert %{to: {tx, _, tz}} = trail[:move], "the Scent Trail runs off"

      assert :math.sqrt((tx - sx) * (tx - sx) + (tz - sz) * (tz - sz)) < 1.0,
             "the Scent Trail runs to the first Dig Spot, not elsewhere"

      trail_guid = trail.entity.guid

      assert Enum.any?(collect_packets(300), fn
               {:server_entity_command, data} -> entity_command_for?(data, trail_guid)
               _ -> false
             end),
             "the player sees the Scent Trail move"

      Instance.quest_abandon(zone, guid, @quest)

      assert eventually(fn -> @vind_form not in auras(zone, guid) end, 2_000),
             "the form goes with the quest"
    end

    # The client check of the 1.2.4 candidate (vm1 log): the three buttons of the vind bar arrived as
    # ClientGameCommand with set 0 and index 0, 1, 2, and nothing came of them. The bar is shown in the
    # floating slot (7); the client numbers the press 0, the vehicle slot, which no bar holds here. A
    # press of a slot nothing shows is read against the floating bar.
    test "a button press the client numbers set 0 casts the vind bar's spell",
         %{id: id, zone: zone, guid: guid} do
      Instance.quest_objective(zone, guid, 3, 33_221)
      assert eventually(fn -> @vind_form in auras(zone, guid) end, 4_000)
      collect_packets(300)

      assert :cast ==
               Instance.bar_button(zone, guid, %{
                 set: 0,
                 index: 0,
                 target: guid,
                 position: nil,
                 client_cast_id: 1_017
               })

      assert eventually(fn -> Enum.at(quest(id)[:objectives], 1) == 1 end, 5_000),
             "Sense from a set-0 press does the Sense step"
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
        start_zone(world_id: 51, instance_id: 843_000 + System.unique_integer([:positive]))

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

      assert eventually(fn -> @vind_form in auras(zone, guid) end, form_window()),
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

      refute eventually(fn -> @vind_form in auras(zone, guid) end, form_window()),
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

      assert eventually(fn -> @vind_form in auras(zone, guid) end, form_window()),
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
      assert eventually(fn -> @vind_form not in auras(zone, guid) end, form_window()),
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

      assert Enum.count(packets, &spell_start?(&1, @vind_form)) == 1,
             "the walk back started #{Enum.count(packets, &spell_start?(&1, @vind_form))} casts " <>
               "of #{@vind_form}, not one (world #{world}, areas #{@beyond_glade} at z #{back_z} " <>
               "-> #{@glade} at z #{back_last_z}, position #{inspect(position)})"

      # The form is back on, and once: one aura, one bar shown, no second cast of it left under way.
      assert eventually(fn -> @vind_form in auras(zone, guid) end, form_window()),
             "the walk back into #{@glade} did not put #{@vind_form} back on " <>
               "(world #{world}, area #{@glade}, position #{inspect(position)}, quest #{@quest})"

      # Its two rows (Disguise 0x1F and ActionBarSet 0x17) are the form: one of each, and one bar.
      assert form_row_types(zone, guid) == [0x17, 0x1F],
             "the player wears #{@vind_form} as the row types " <>
               "#{inspect(form_row_types(zone, guid))}, not its one Disguise and one ActionBarSet " <>
               "(world #{world}, area #{@glade}, position #{inspect(position)})"

      # (the spell's two rows, its Disguise and its ActionBarSet, land together from the one cast:
      # the rows the player wears are all of the cast the packets showed, and there is one cast id)
      assert [cast_id] =
               for(
                 {:server_spell_start, data} <- packets,
                 spell_start?({:server_spell_start, data}, @vind_form),
                 do: spell_cast_id(data)
               )

      assert form_grants(zone, guid) == [cast_id],
             "the player wears #{@vind_form} from casts #{inspect(form_grants(zone, guid))}, " <>
               "not the one the walk back announced, #{cast_id} (world #{world}, " <>
               "area #{@glade}, position #{inspect(position)})"

      assert @bar_set in bar_sets(zone, guid),
             "the player shows no bar #{@bar_set} after the walk back " <>
               "(world #{world}, area #{@glade}, bars #{inspect(bar_sets(zone, guid))})"

      assert bar_auras(zone, guid, @bar_set) == 1,
             "#{bar_auras(zone, guid, @bar_set)} auras show bar #{@bar_set}, not one " <>
               "(world #{world}, area #{@glade}, spell #{@vind_form})"

      assert pending_casts(zone, guid, @vind_form) == 0,
             "the player still has #{pending_casts(zone, guid, @vind_form)} casts of " <>
               "#{@vind_form} under way after it landed (world #{world}, area #{@glade})"

      # Nothing further was granted after that window either: a second barrier, then a drain.
      later = flush_connection(zone, guid)

      refute Enum.any?(later, &show_bar?(&1, @bar_set)),
             "another ServerShowActionBar of bar #{@bar_set} followed the one grant " <>
               "(world #{world}, area #{@glade}, spell #{@vind_form})"

      refute Enum.any?(later, &spell_start?(&1, @vind_form)),
             "another cast of #{@vind_form} followed the one grant " <>
               "(world #{world}, area #{@glade}, spell #{@vind_form})"

      # (a later grant that replaced the aura rather than adding one would show here)
      assert form_grants(zone, guid) == [cast_id],
             "the player now wears #{@vind_form} from casts #{inspect(form_grants(zone, guid))}, " <>
               "not still the one the walk back announced, #{cast_id} " <>
               "(world #{world}, area #{@glade})"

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
      refute eventually(fn -> @vind_form in auras(zone, guid) end, 500), "not in the glade yet"

      # Half a metre every 50 ms, 4 s of it: longer than the spell's own cast.
      start = {session(zone, guid, outside, @beyond_glade), 0}

      {_session, seen} =
        Enum.reduce(1..80, start, fn n, {session, seen} ->
          z = last_z + n * 0.5
          position = {x, Terrain.height_at(world, x, z), z}
          Instance.player_moved(zone, guid, position, nil)
          session = WorldZone.moved(session, position)
          Process.sleep(50)
          {session, seen + if(@vind_form in auras(zone, guid), do: 1, else: 0)}
        end)

      assert seen > 0, "the form was not put on while the player ran on"
      assert @vind_form in auras(zone, guid), "the form went again"
      assert @bar_set in bar_sets(zone, guid)
    end

    test "a player who lost the form while dead in the glade has it again when they wake", %{
      id: id,
      zone: zone
    } do
      guid = enter_at_yaenna(zone, id, @yaenna_at, @glade)
      assert eventually(fn -> @vind_form in auras(zone, guid) end, form_window())
      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)

      # (death leaves an aura without an end; this takes it off as a right-click on the buff does)
      for cast_id <- form_grants(zone, guid), do: Instance.cancel_effect(zone, guid, cast_id)
      assert eventually(fn -> @vind_form not in auras(zone, guid) end, 1_000), "still on"
      refute @bar_set in bar_sets(zone, guid)
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)

      assert eventually(fn -> @vind_form in auras(zone, guid) end, form_window()),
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

    # The ActionBarShortcutSets the player's ActionBarSet auras show, as the zone's own info holds
    # them (`Zone.PlayerAuras.bar_slots/1` and `shown_bar/2`, the reader `bar_button/3` uses).
    defp bar_sets(zone, guid) do
      info = player_info(zone, guid)

      for slot <- BezgelorWorld.Zone.PlayerAuras.bar_slots(info),
          set = BezgelorWorld.Zone.PlayerAuras.shown_bar(info, slot),
          set != nil,
          do: set
    end

    # The ServerShowActionBar payload of a set: ShortcutSet (4 bits), ActionBarShortcutSetId (14).
    defp show_bar?({:server_show_action_bar, data}, set) do
      {:ok, _slot, r} = PacketReader.read_bits(PacketReader.new(data), 4)
      {:ok, id, _} = PacketReader.read_bits(r, 14)
      id == set
    end

    defp show_bar?(_packet, _set), do: false

    # The Spell4 id a ServerSpellStart names: its cast id (32 bits), then the spell (18).
    defp spell_start?({:server_spell_start, data}, spell4_id) do
      {:ok, _cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, id, _} = PacketReader.read_bits(r, 18)
      id == spell4_id
    end

    defp spell_start?(_packet, _spell4_id), do: false

    # The cast id a ServerSpellStart names (its first 32 bits).
    defp spell_cast_id(data) do
      {:ok, cast_id, _} = PacketReader.read_uint32(PacketReader.new(data))
      cast_id
    end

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

    # The effect types of the form's rows on the player, sorted: its Disguise and its ActionBarSet.
    defp form_row_types(zone, guid) do
      (player_info(zone, guid)[:auras] || %{})
      |> Map.values()
      |> Enum.filter(&(&1.spell4_id == @vind_form))
      |> Enum.map(&Map.get(&1, :type))
      |> Enum.sort()
    end

    # The casts the player's form rows come from, one per grant: the spell's rows (its Disguise
    # and its ActionBarSet) are one cast, so a second grant would be a second id here.
    defp form_grants(zone, guid) do
      (player_info(zone, guid)[:auras] || %{})
      |> Map.values()
      |> Enum.filter(&(&1.spell4_id == @vind_form))
      |> Enum.map(&Map.get(&1, :cast_id))
      |> Enum.uniq()
    end

    # The auras that show bar `set`, counted one by one: a second grant would put a second.
    defp bar_auras(zone, guid, set) do
      (player_info(zone, guid)[:auras] || %{})
      |> Map.values()
      |> Enum.count(&match?(%{action_bar: %{set_id: ^set}}, &1))
    end

    # The casts of `spell4_id` the player still has under way, from the zone's own caster.
    defp pending_casts(zone, guid, spell4_id) do
      case player_info(zone, guid)[:caster] do
        %{pending: pending} ->
          Enum.count(pending, fn {_id, cast} -> get_in(cast, [:spell4, :id]) == spell4_id end)

        _ ->
          0
      end
    end

    defp player_info(zone, guid) do
      {world, instance} = zone
      pid = GenServer.whereis(Instance.via_tuple(world, instance))
      :sys.get_state(pid).player_info[guid] || %{}
    end
  end

  describe "an Exile holding the quest with the three digs left" do
    setup do
      id = 74_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [1, 1, 1, 0, 0, 0],
        reset: nil
      })

      zone =
        start_zone(world_id: 51, instance_id: 840_000 + System.unique_integer([:positive]))

      {:ok, id: id, zone: zone}
    end

    test "a Dig within 5 m of each Dig Spot does its step, and the quest is achieved", %{
      id: id,
      zone: zone
    } do
      [{_, {x, y, z}} | _] = @spots

      guid =
        enter(zone, connection(),
          id: id,
          position: {x, y, z - 60.0},
          character: [level: 9, faction_id: @exile, race: 1]
        )

      collect_packets(200)

      for {{creature_id, {ux, uy, uz} = at}, n} <- Enum.with_index(@spots) do
        assert [_] = creatures_of(zone, creature_id, at, 2.0),
               "Dig Spot #{creature_id} is spawned"

        Instance.player_moved(zone, guid, {ux + 3.0, uy, uz}, nil)
        # Dig's 5 s cooldown from the last cast.
        if n > 0, do: Process.sleep(5_100)
        cast_dig(zone, guid, 10 + n)

        assert Enum.drop(quest(id)[:objectives], 3) ==
                 List.duplicate(1, n + 1) ++ List.duplicate(0, 2 - n),
               "a Dig 3 m from Dig Spot #{creature_id} does its step"
      end

      assert quest(id)[:state] == QuestLog.state(:achieved)
    end

    test "a press 10 m from a Dig Spot is refused and does nothing", %{id: id, zone: zone} do
      [{_, {x, y, z}} | _] = @spots

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 10.0, y, z},
          character: [level: 9, faction_id: @exile, race: 1]
        )

      collect_packets(200)
      press(zone, guid, 7)
      assert {7, @dig, @prerequisites} in cast_results(collect_packets(300))
      Process.sleep(5_600)
      assert quest(id)[:objectives] == [1, 1, 1, 0, 0, 0]
    end
  end

  # ServerEntityCommand starts with the unit's guid (32 bits).
  defp entity_command_for?(<<guid::little-32, _::bits>>, guid), do: true
  defp entity_command_for?(_data, _guid), do: false

  defp auras(zone, guid),
    do: ((Instance.spell_state(zone, guid) || %{})[:auras] || []) |> Enum.map(& &1.spell4_id)

  defp press(zone, guid, client_cast_id) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @dig,
      target_id: 0,
      client_cast_id: client_cast_id
    })

    _ = Instance.info(zone)
  end

  # A press and its 5 s cast.
  defp cast_dig(zone, guid, client_cast_id) do
    press(zone, guid, client_cast_id)
    Process.sleep(5_600)
    _ = Instance.info(zone)
  end

  defp cast_results(packets) do
    for {:server_spell_cast_result, data} <- packets do
      {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      {cast_id, spell4_id, result}
    end
  end
end
