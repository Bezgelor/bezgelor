defmodule BezgelorWorld.Quest.SomeTestingRequiredTest do
  @moduledoc """
  "Some Testing Required" (5057, Whitevale, Exile; GitHub #2465): the four test animals stood in the tree in the middle of
  the camp, and Avra Darkos never came. As `BezgelorWorld.Scripts.SomeTestingRequired` plays it after a recording of the
  live game: each player has Vikmos, Avra and the four animals of their own, from the talk to the hand-in.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorProtocol.Packets.World.{
    ServerEntityDeathState,
    ServerStoryPanelCustomShow,
    ServerUnitInUse
  }

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.SomeTestingRequired
  alias BezgelorWorld.Zone.Instance

  @quest 5057
  @vikmos_at {5240.362, -970.842, -113.272}
  @bench {5239.5, -970.84, -109.5}
  @away {4900.0, -960.0, -300.0}
  @first_vikmos 19_921
  @vikmos 20_803
  @avra 20_540
  @bait 20_489
  @flavor [20_034, 20_037, 20_038, 20_039, 20_559, 20_560]
  @own_emitters [20_804, 20_805]
  # Creature2 => its step
  @animals %{20_480 => 1, 20_478 => 2, 20_481 => 3, 20_479 => 4}
  @warm [20_478, 20_479]
  @lines [177_534, 177_535, 177_695, 177_696]
  # The snare the captures show on each "Flavor" animal (by its effect), and the emitter on its side.
  @snares %{
    20_038 => {28_542, 20_559},
    20_034 => {28_541, 20_559},
    20_039 => {28_535, 20_560},
    20_037 => {28_539, 20_560}
  }
  @snowfade_grounds 5305

  setup tags do
    id = 75_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, quest(5056, tags[:volunteers] || 3, [1, 1, 1, 1]))

    if tags[:snowfade], do: MemoryStore.save_quest(id, quest(@snowfade_grounds, 2, []))

    if state = tags[:state],
      do: MemoryStore.save_quest(id, quest(@quest, state, tags[:objectives] || [0, 0, 0, 0, 0]))

    zone =
      start_zone(
        world_id: 51,
        instance_id: 860_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [51], SomeTestingRequired, nil},
          {:creature, [@first_vikmos], SomeTestingRequired.Camp, nil}
        ],
        load_timeout: 240_000
      )

    zone_pid = pid(zone)

    on_exit(fn ->
      # (A crashed zone comes back by itself, empty.)
      assert pid(zone) in [zone_pid, nil]
    end)

    {:ok, id: id, zone: zone, zone_pid: zone_pid, guid: player(zone, id)}
  end

  test "before the quest the four animals stand in their snares round Vikmos, on the ground",
       ctx do
    assert eventually(fn -> Enum.all?(@flavor, &(own(ctx, &1) != [])) end, 5_000)

    for creature <- @flavor do
      assert [%{entity: %{position: {_, y, _}}}] = own(ctx, creature)
      assert_in_delta y, -970.85, 0.1
    end

    # Each in its snare, held by the emitter beside it.
    for {twin, {spell, emitter}} <- @snares do
      assert_action(
        ctx.zone,
        {:cast, {:spawned, {^twin, _}}, ^spell, {:spawned, {^emitter, _}}, _},
        2_000
      )
    end

    assert first_seen?(ctx)

    # Nothing for the feeding yet, and nobody in the tree. (The old place of one of them is 32 m from Vikmos.)
    for creature <- [@vikmos, @avra | Map.keys(@animals)],
        do: assert(creatures_of(ctx.zone, creature, @vikmos_at, 45.0) == [])

    assert script_errors(ctx.zone) == []
  end

  @tag volunteers: 2
  test "the animals come with the hand-in of Obligatory Volunteers", ctx do
    assert_action(ctx.zone, {:signal, :map, :near, _}, 5_000)
    for creature <- @flavor, do: assert(own(ctx, creature) == [])
    Instance.quest_command(ctx.zone, ctx.guid, {:finish, 5056})
    assert eventually(fn -> Enum.all?(@flavor, &(own(ctx, &1) != [])) end, 5_000)
  end

  test "a server runs the scene on map 51 and hears of who comes from the first Vikmos" do
    assert Enum.any?(Registry.lookup(:map, 51), &(elem(&1, 0) == SomeTestingRequired))

    assert Enum.any?(
             Registry.lookup(:creature, @first_vikmos),
             &(elem(&1, 0) == SomeTestingRequired.Camp)
           )
  end

  test "Avra comes with the accepting, and her last word brings the player's own animals", ctx do
    accept(ctx)

    assert [first] = near(ctx.zone, @first_vikmos)

    assert eventually(
             fn ->
               MapSet.member?(Instance.hidden_units(ctx.zone, ctx.guid), first.entity.guid)
             end,
             3_000
           )

    assert [_] = own(ctx, @vikmos)

    # The script's own timers, held: what it asked for is read from its log and run in its order.
    beats = beats(ctx, :talk)
    assert for({_, {:line, _, text}} <- beats, do: text) == @lines
    ms = Map.new(beats, fn {ms, beat} -> {beat, ms} end)
    assert ms[:heard] == ms[{:line, @avra, 177_695}]
    # She has walked up to Vikmos and turned to him before she speaks (3.3 m at 2.2 m/s).
    assert ms[:avra_turns] >= ms[:avra_comes] + 1_500
    assert ms[:avra_turns] < ms[{:line, @avra, 177_534}]

    run(ctx, :talk, beats, &(&1 != :heard))
    assert [_] = own(ctx, @avra)
    assert progress(ctx) == [0, 0, 0, 0, 0]
    for animal <- Map.keys(@animals), do: assert(own(ctx, animal) == [])

    fire(ctx, {:busy, ctx.guid}, nil)
    assert in_use(ctx) == [true]
    run_beat(ctx, :talk, beats, :heard)
    assert eventually(fn -> progress(ctx) == [1, 0, 0, 0, 0] end, 3_000)
    for unit <- Map.keys(@animals) ++ @own_emitters, do: assert([_] = own(ctx, unit))

    for creature <- @flavor, do: assert(own(ctx, creature) == [])

    assert length(said(ctx)) == 4
    refute Enum.any?(said(ctx), &String.contains?(&1, "$("))
    assert script_errors(ctx.zone) == []
  end

  @tag state: 1, objectives: [1, 0, 0, 0, 0]
  test "a fed animal stays; the two of warm weather lose their snare and die", ctx do
    assert eventually(fn -> own(ctx, @avra) != [] end, 5_000)

    assert eventually(fn -> in_use(ctx) == [true] end, 3_000)

    # In another order than the quest's list, as in the recording.
    for {animal, step} <- Enum.sort_by(@animals, &(-elem(&1, 1))) do
      [%{entity: %{guid: unit}}] = own(ctx, animal)
      feed(ctx, unit)
      assert eventually(fn -> Enum.at(progress(ctx), step) == 1 end, 5_000)
      assert eventually(fn -> baits(ctx, animal) == 1 end, 2_000)
      text = SomeTestingRequired.animals()[animal].text
      assert_action(ctx.zone, {:packet, _, %ServerStoryPanelCustomShow{text_id: ^text}}, 6_000)

      dead? =
        Enum.any?(
          actions(ctx.zone),
          &match?({_, {:packet, _, %ServerEntityDeathState{unit_id: ^unit}}}, &1)
        )

      assert dead? == animal in @warm
      loose? = Enum.any?(actions(ctx.zone), &match?({_, {:remove_aura, ^unit, _, :any}}, &1))
      assert loose? == animal in @warm
      assert [%{entity: %{guid: ^unit}}] = own(ctx, animal)
      refute MapSet.member?(Instance.hidden_units(ctx.zone, ctx.guid), unit)
      assert eventually(fn -> own(ctx, @bait) == [] end, 2_000)
    end

    assert %{state: 2} = MemoryStore.dump(ctx.id).quests[@quest]

    # In use until the last feeding, then free to take the quest in.
    assert List.last(in_use(ctx)) == false

    # Used again, a fed animal does nothing.
    [%{entity: %{guid: jabbit}}] = own(ctx, 20_480)
    feed(ctx, jabbit)
    refute eventually(fn -> own(ctx, @bait) != [] end, 2_500)
    assert script_errors(ctx.zone) == []
  end

  @tag state: 2, objectives: [1, 1, 1, 1, 1]
  test "back with all fed: Vikmos takes the quest in, alone of the two, and the scene ends it",
       ctx do
    assert eventually(fn -> own(ctx, @vikmos) != [] and own(ctx, @avra) != [] end, 5_000)
    assert [first] = near(ctx.zone, @first_vikmos)
    assert MapSet.member?(Instance.hidden_units(ctx.zone, ctx.guid), first.entity.guid)

    # The two that died lie there again.
    for animal <- @warm do
      [%{entity: %{guid: unit}}] = own(ctx, animal)
      assert_action(ctx.zone, {:packet, _, %ServerEntityDeathState{unit_id: ^unit}}, 2_000)
    end

    hold(ctx)
    Instance.quest_command(ctx.zone, ctx.guid, {:finish, @quest})
    assert eventually(fn -> MemoryStore.dump(ctx.id).quests[@quest].state == 3 end, 3_000)

    for unit <- Map.keys(@animals) ++ @own_emitters, do: assert(own(ctx, unit) == [])

    beats = asked(ctx, :conclusion)

    assert for({_, {:line, who, text}} <- beats, do: {who, text}) ==
             [{@vikmos, 177_697}, {@avra, 177_698}, {@vikmos, 177_699}]

    run(ctx, :conclusion, beats, fn _ -> true end)
    # (No offer of the next quest until Avra is gone.)
    assert Enum.take(in_use(ctx), -2) == [true, false]
    assert own(ctx, @avra) == []
    # He stays: he gives the next quests.
    assert [_] = own(ctx, @vikmos)
    assert length(said(ctx)) == 3
    assert script_errors(ctx.zone) == []
  end

  @tag state: 1
  test "who leaves the camp in the middle of the talk hears it from the start when they are back",
       ctx do
    assert eventually(fn -> own(ctx, @vikmos) != [] end, 5_000)
    assert eventually(fn -> own(ctx, @avra) != [] end, 8_000)
    assert in_use(ctx) == [true]

    go(ctx, @away)
    assert eventually(fn -> own(ctx, @vikmos) == [] and own(ctx, @avra) == [] end, 5_000)
    assert progress(ctx) == [0, 0, 0, 0, 0]

    go(ctx, @bench)
    # She comes in her smoke anew, and the step is still to be done.
    assert eventually(fn -> length(own(ctx, @avra)) == 1 end, 5_000)
    assert length(own(ctx, @vikmos)) == 1
    assert progress(ctx) == [0, 0, 0, 0, 0]
  end

  @tag state: 1, objectives: [1, 0, 0, 0, 0]
  test "who steps over the edge of the range by a hand's breadth has left", ctx do
    assert eventually(fn -> own(ctx, @vikmos) != [] end, 5_000)
    # 130.03 m from the captured Vikmos, 129.96 m from his marker.
    go(ctx, {5353.089, -970.842, -48.593})
    assert eventually(fn -> own(ctx, @vikmos) == [] end, 5_000)
  end

  @tag state: 1
  test "completed by a command in the middle of the talk, the talk ends", ctx do
    assert_action(ctx.zone, {:timer, {:talk, 0, _}, _, :smoke_in}, 8_000)
    assert eventually(fn -> own(ctx, @avra) != [] end, 3_000)
    Instance.quest_command(ctx.zone, ctx.guid, {:finish, @quest})
    assert eventually(fn -> MemoryStore.dump(ctx.id).quests[@quest].state == 3 end, 3_000)

    left =
      for {:talk, _, _} = name <- script(ctx.zone, "SomeTestingRequired").timers,
          do: name

    assert left == []
    for unit <- @flavor, do: assert(own(ctx, unit) == [])
    assert [_] = own(ctx, @vikmos)
  end

  test "completed by a command before Avra has come, Vikmos is free", ctx do
    accept(ctx)
    fire(ctx, {:busy, ctx.guid}, nil)
    assert in_use(ctx) == [true]

    Instance.quest_command(ctx.zone, ctx.guid, {:finish, @quest})
    assert eventually(fn -> List.last(in_use(ctx)) == false end, 3_000)
    for unit <- [@avra | @flavor], do: assert(own(ctx, unit) == [])
    assert [_] = own(ctx, @vikmos)
  end

  test "who leaves before the quest takes the animals along, and has them again when back", ctx do
    all? = fn -> Enum.all?(@flavor, &(length(own(ctx, &1)) == 1)) end
    none? = fn -> Enum.all?(@flavor, &(own(ctx, &1) == [])) end

    assert eventually(all?, 5_000)
    go(ctx, @away)
    assert eventually(none?, 5_000)
    go(ctx, @bench)
    assert eventually(all?, 5_000)

    Instance.remove_entity(ctx.zone, ctx.guid)
    assert eventually(none?, 5_000)
  end

  test "completed by a command before it was taken, the second Vikmos comes at once", ctx do
    assert_action(ctx.zone, {:signal, :map, :near, _}, 5_000)
    Instance.quest_command(ctx.zone, ctx.guid, {:prep, 5058})
    assert eventually(fn -> length(own(ctx, @vikmos)) == 1 and not first_seen?(ctx) end, 5_000)
    assert own(ctx, @avra) == []
  end

  describe "The Snowfade Grounds (5305), which the first Vikmos alone takes in" do
    @describetag snowfade: true

    @tag state: 3, objectives: [1, 1, 1, 1, 1]
    test "after 5057 he stands there alone until it is handed in", ctx do
      assert_action(ctx.zone, {:signal, :map, :near, _}, 5_000)
      assert first_seen?(ctx)
      assert own(ctx, @vikmos) == []

      Instance.quest_command(ctx.zone, ctx.guid, {:finish, @snowfade_grounds})

      assert eventually(
               fn -> length(own(ctx, @vikmos)) == 1 and not first_seen?(ctx) end,
               5_000
             )
    end

    @tag state: 1, objectives: [1, 0, 0, 0, 0]
    test "during 5057 he stays in view", ctx do
      assert eventually(fn -> own(ctx, @vikmos) != [] end, 5_000)
      assert first_seen?(ctx)
    end

    @tag state: 1, objectives: [1, 0, 0, 0, 0], snowfade: false
    test "taken in the camp he is back until it is handed in", ctx do
      assert eventually(fn -> own(ctx, @vikmos) != [] and not first_seen?(ctx) end, 5_000)

      Instance.quest_command(ctx.zone, ctx.guid, {:add, @snowfade_grounds})
      assert eventually(fn -> first_seen?(ctx) end, 5_000)

      Instance.quest_command(ctx.zone, ctx.guid, {:finish, @snowfade_grounds})
      assert eventually(fn -> not first_seen?(ctx) end, 5_000)
      assert [_] = own(ctx, @vikmos)
    end
  end

  @tag state: 1, objectives: [1, 0, 0, 0, 0]
  test "dropping the quest takes it all away and brings the first Vikmos back", ctx do
    assert eventually(fn -> own(ctx, @avra) != [] end, 5_000)
    Instance.quest_abandon(ctx.zone, ctx.guid, @quest)

    assert eventually(
             fn ->
               Enum.all?(
                 [@vikmos, @avra | Map.keys(@animals)] ++ @own_emitters,
                 &(own(ctx, &1) == [])
               )
             end,
             5_000
           )

    # The animals are what they were before the quest.
    for unit <- @flavor, do: assert([_] = own(ctx, unit))

    assert [first] = near(ctx.zone, @first_vikmos)
    refute MapSet.member?(Instance.hidden_units(ctx.zone, ctx.guid), first.entity.guid)
  end

  @tag state: 1, objectives: [1, 0, 0, 0, 0]
  test "two players each feed their own", ctx do
    other_id = ctx.id + 1
    MemoryStore.reset(other_id)
    on_exit(fn -> MemoryStore.reset(other_id) end)
    MemoryStore.save_quest(other_id, quest(@quest, 1, [1, 0, 0, 0, 0]))
    other = %{ctx | id: other_id, guid: player(ctx.zone, other_id)}

    assert eventually(fn -> own(ctx, 20_478) != [] and own(other, 20_478) != [] end, 5_000)
    [%{entity: %{guid: mine}}] = own(ctx, 20_478)
    feed(ctx, mine)
    assert eventually(fn -> progress(ctx) == [1, 0, 1, 0, 0] end, 5_000)
    assert progress(other) == [1, 0, 0, 0, 0]
    assert_action(ctx.zone, {:packet, _, %ServerEntityDeathState{unit_id: ^mine}}, 6_000)

    # One logs out: the other's scene stays.
    Instance.remove_entity(ctx.zone, ctx.guid)
    assert eventually(fn -> own(ctx, @vikmos) == [] and own(ctx, 20_478) == [] end, 5_000)
    assert [_] = own(other, @vikmos)
    assert [_] = own(other, 20_478)
    assert pid(ctx.zone) == ctx.zone_pid
  end

  # -- helpers --------------------------------------------------------------------------------------

  defp quest(id, state, objectives),
    do: %{id: id, state: state, flags: 2, objectives: objectives, reset: nil}

  defp player(zone, id),
    do:
      enter(zone, connection(),
        id: id,
        position: @bench,
        character: [level: 24, faction_id: 167],
        health: 5_000
      )

  defp pid({w, i}), do: GenServer.whereis(Instance.via_tuple(w, i))
  defp progress(ctx), do: MemoryStore.dump(ctx.id).quests[@quest].objectives
  defp near(zone, creature), do: creatures_of(zone, creature, @vikmos_at, 30.0)

  defp own(ctx, creature),
    do: for(c <- near(ctx.zone, creature), c.spawn_def[:only_for] == ctx.guid, do: c)

  defp first_seen?(ctx) do
    [first] = near(ctx.zone, @first_vikmos)
    not MapSet.member?(Instance.hidden_units(ctx.zone, ctx.guid), first.entity.guid)
  end

  # What the player's client was told of the second Vikmos, in order.
  defp in_use(ctx),
    do: for({_, {:packet, _, %ServerUnitInUse{in_use: in_use}}} <- actions(ctx.zone), do: in_use)

  defp said(ctx), do: for({_, {:say, _, text}} <- actions(ctx.zone), do: text)

  defp baits(ctx, animal),
    do: Enum.count(actions(ctx.zone), fn {_, action} -> bait_of?(action, animal) end)

  defp bait_of?({:spawn, @bait, _at, opts}, animal), do: match?({@bait, ^animal, _}, opts[:tag])
  defp bait_of?(_action, _animal), do: false

  defp go(ctx, at) do
    Instance.player_moved(ctx.zone, ctx.guid, at, nil)
    _ = Instance.info(ctx.zone)
    :ok
  end

  defp accept(ctx) do
    hold(ctx)
    Instance.quest_command(ctx.zone, ctx.guid, {:add, @quest})
    assert eventually(fn -> own(ctx, @vikmos) != [] end, 5_000)
  end

  # (An activation has its cast time and wants the player within 2 m.)
  defp feed(ctx, unit) do
    %{entity: %{position: {x, y, z}}} =
      Enum.find(Map.keys(@animals), &guid_of?(ctx, &1, unit)) |> then(&hd(own(ctx, &1)))

    go(ctx, {x + 1.0, y, z + 0.5})
    :ok = Instance.activate_unit(ctx.zone, ctx.guid, unit)
  end

  defp guid_of?(ctx, animal, unit), do: match?([%{entity: %{guid: ^unit}}], own(ctx, animal))

  defp hold(ctx), do: hold_timers(ctx.zone, script(ctx.zone, "SomeTestingRequired").id, 0)

  # The talk is asked for once the player's client is through its loading screen.
  defp beats(ctx, scene) do
    fire(ctx, {scene, ctx.guid}, nil)
    asked(ctx, scene)
  end

  defp asked(ctx, scene) do
    guid = ctx.guid
    for {_, {:timer, {^scene, _n, ^guid}, ms, beat}} <- actions(ctx.zone), do: {ms, beat}
  end

  defp run(ctx, scene, beats, which) do
    for {{_ms, beat}, n} <- Enum.with_index(beats),
        which.(beat),
        do: fire(ctx, {scene, n, ctx.guid}, beat)

    _ = Instance.info(ctx.zone)
  end

  defp run_beat(ctx, scene, beats, beat), do: run(ctx, scene, beats, &(&1 == beat))

  defp fire(ctx, name, data),
    do: trigger(ctx.zone, "SomeTestingRequired", :on_timer, [name, data])
end
