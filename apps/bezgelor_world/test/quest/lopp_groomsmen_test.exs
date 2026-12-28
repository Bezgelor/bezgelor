defmodule BezgelorWorld.Quest.LoppGroomsmenTest do
  @moduledoc """
  "Where Have All the Groomsmen Gone?" (5539) as `BezgelorWorld.Scripts.LoppGroomsmen` plays it (GitHub #2905, #2564):
  each holder of the quest has their own groomsmen, a talk counts one and he runs off after his lines, the snoglug on the
  first of them does not count, and a player whose count came from kills can still finish.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.LoppGroomsmen
  alias BezgelorWorld.Zone.Instance

  @caravan {3793.674, -955.021, -719.848}
  @far {3760.0, -950.0, -700.0}
  @snoglug 25_644
  @snoglug_at {3906.4, -956.1, -742.5}

  setup tags do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    save(id, tags[:objectives] || [0, 0, 0, 0, 0, 0])

    zone =
      start_zone(
        world_id: 51,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [51], LoppGroomsmen, nil},
          {:creature, [25_637], LoppGroomsmen.Pumera, nil},
          {:creature, [24_218], LoppGroomsmen.Lookout, nil},
          {:creature, [25_632], LoppGroomsmen.GranokWoman, nil}
        ],
        load_timeout: 240_000
      )

    guid = holder(zone, id)
    {:ok, id: id, zone: zone, guid: guid}
  end

  defp save(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: 5539,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp holder(zone, id, conn \\ connection(), class \\ 1),
    do:
      enter(zone, conn,
        id: id,
        position: @far,
        character: [level: 27, faction_id: 166, class: class],
        health: 5_000
      )

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, 5539])

  defp go(zone, guid, at) do
    Instance.player_moved(zone, guid, at, nil)
    _ = Instance.info(zone)
    :ok
  end

  defp unit(zone, creature, at), do: creatures_of(zone, creature, at, 2.0)

  defp talk(zone, guid, creature) do
    {_index, at, _yaw} = LoppGroomsmen.groomsmen()[creature]
    go(zone, guid, at)
    [groomsman] = unit(zone, creature, at)
    Instance.entity_interact(zone, guid, groomsman.entity.guid)
    _ = Instance.info(zone)
    groomsman.entity.guid
  end

  # The player's own copy of `creature`, where several players' stand.
  defp own(zone, player, creature, at),
    do: Enum.find(unit(zone, creature, at), &(&1.spawn_def.only_for == player))

  defp run(zone), do: script(zone, "LoppGroomsmen").id
  defp actions_of(zone), do: Enum.map(actions(zone), &elem(&1, 1))

  defp timers(zone),
    do: for({:timer, name, ms} <- actions_of(zone), do: {name, ms}) ++ data_timers(zone)

  defp data_timers(zone), do: for({:timer, name, ms, _data} <- actions_of(zone), do: {name, ms})
  defp fire(zone, name, data \\ nil), do: trigger(zone, "LoppGroomsmen", :on_timer, [name, data])

  defp said(zone, unit, player),
    do: for({:say, {:spawned, {^unit, ^player}}, text} <- actions_of(zone), do: text)

  defp free_first(zone, guid) do
    go(zone, guid, @snoglug_at)
    [snoglug] = unit(zone, @snoglug, @snoglug_at)
    Instance.activate_unit(zone, guid, snoglug.entity.guid)
    {_index, at, _yaw} = LoppGroomsmen.groomsmen()[24_119]
    assert eventually(fn -> unit(zone, 24_119, at) != [] end, 5_000)
  end

  test "the caravan, the snoglug and the four talks do the quest", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    go(zone, guid, @caravan)
    assert eventually(fn -> quest(id).objectives == [1, 0, 0, 0, 0, 0] end, 5_000)

    free_first(zone, guid)
    assert quest(id).objectives == [1, 0, 0, 0, 0, 0], "the snoglug counted as a groomsman"

    talk(zone, guid, 24_119)
    assert quest(id).objectives == [1, 1, 1, 0, 0, 0]
    for g <- [24_120, 24_121, 24_122], do: talk(zone, guid, g)
    assert %{objectives: [1, 4, 1, 1, 1, 1], state: 2} = quest(id)
  end

  @tag objectives: [1, 0, 0, 0, 0, 0]
  test "a groomsman counts once, and is gone after his lines", %{id: id, zone: zone, guid: guid} do
    speaker = talk(zone, guid, 24_121)
    assert Map.has_key?(script_state(zone, "LoppGroomsmen"), speaker)
    talk(zone, guid, 24_121)
    assert quest(id).objectives == [1, 1, 0, 0, 1, 0]
    assert Enum.count(timers(zone), &match?({{:line, 24_121, ^guid, 0}, _}, &1)) == 1

    {_index, at, _yaw} = LoppGroomsmen.groomsmen()[24_121]
    ms = 4 * LoppGroomsmen.line_ms() + 6_000
    assert eventually(fn -> creatures_of(zone, 24_121, at, 80.0) == [] end, ms)
    refute Map.has_key?(script_state(zone, "LoppGroomsmen"), speaker)
  end

  @tag objectives: [1, 0, 0, 0, 0, 0]
  test "he gets up and looks at who talks to him", %{zone: zone, guid: guid} do
    {_index, {x, _, z} = at, _yaw} = LoppGroomsmen.groomsmen()[24_121]
    [groomsman] = unit(zone, 24_121, at)
    cowers = groomsman.entity.guid
    # (he is seen: the effects he is created with end for those who see him)
    BezgelorWorld.CreatureViewers.add(cowers, connection())
    go(zone, guid, {x + 2.0, -921.7, z})
    Instance.entity_interact(zone, guid, cowers)

    assert await_packet(:server_spell_visual_effect_remove_list, 5_000)
    assert_action(zone, {:creation_effects_end, ^cowers})
    # Yaw 0 looks to -z: who stands at +x is seen at -pi/2.
    {yaw, _, _} = Instance.get_creature(zone, cowers).entity.rotation
    assert_in_delta :math.sin(yaw), -1.0, 0.05
  end

  @tag objectives: [1, 0, 0, 0, 0, 0]
  test "the hearts over the one in love last until his third line", %{zone: zone, guid: guid} do
    loves = talk(zone, guid, 24_122)
    refute Enum.any?(actions(zone), &match?({_, {:creation_effects_end, ^loves}}, &1))

    assert_action(
      zone,
      {:creation_effects_end, {:spawned, {24_122, _}}},
      2 * LoppGroomsmen.line_ms() + 4_000
    )
  end

  test "the Granok women beside him lie", %{zone: zone} do
    women = creatures_of(zone, 25_632, {3675.0, -921.7, -846.5}, 5.0)
    assert length(women) == 2
    assert Enum.all?(women, &(&1.held_stand == {7, 46}))
  end

  test "a name goes out without the client's plural markup", %{zone: zone} do
    {_index, at, _yaw} = LoppGroomsmen.groomsmen()[24_121]
    assert [%{entity: %{name: "Lopp Groomsman"}}] = unit(zone, 24_121, at)
  end

  @tag objectives: [0, 0, 1, 1, 1, 1]
  test "who talked to all four first is done at the caravan", %{id: id, zone: zone, guid: guid} do
    go(zone, guid, @caravan)

    assert eventually(
             fn -> match?(%{objectives: [1, 4, 1, 1, 1, 1], state: 2}, quest(id)) end,
             5_000
           )

    assert eventually(fn -> creatures_of(zone, 25_637, @caravan, 200.0) == [] end, 8_000)
  end

  @tag objectives: [1, 4, 1, 1, 0, 1]
  test "a count from kills: the groomsman not yet talked to stands there and finishes the quest",
       ctx do
    talk(ctx.zone, ctx.guid, 24_121)
    assert %{objectives: [1, 4, 1, 1, 1, 1], state: 2} = quest(ctx.id)
  end

  @tag objectives: [1, 0, 0, 0, 0, 0]
  test "one player's talk takes the groomsman from nobody else", %{id: id, zone: zone, guid: guid} do
    other = 70_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(other) end)
    save(other, [1, 0, 0, 0, 0, 0])
    second = holder(zone, other)
    {_index, at, _yaw} = LoppGroomsmen.groomsmen()[24_122]

    assert length(unit(zone, 24_122, at)) == 2
    go(zone, guid, at)
    go(zone, second, at)

    for c <- unit(zone, 24_122, at), do: Instance.entity_interact(zone, second, c.entity.guid)
    _ = Instance.info(zone)
    assert quest(other).objectives == [1, 1, 0, 0, 0, 1]
    assert quest(id).objectives == [1, 0, 0, 0, 0, 0]

    Instance.entity_interact(zone, guid, own(zone, guid, 24_122, at).entity.guid)
    _ = Instance.info(zone)
    assert quest(id).objectives == [1, 1, 0, 0, 0, 1]
    assert Enum.any?(timers(zone), &match?({{:line, 24_122, ^guid, 0}, _}, &1))
  end

  test "the caravan found in the same step as the pumera is met: it runs off all the same", ctx do
    # From 42 m to 3.7 m of the lookout, over both borders at once.
    go(ctx.zone, ctx.guid, {3796.9, -957.0, -717.2})
    assert eventually(fn -> quest(ctx.id).objectives == [1, 0, 0, 0, 0, 0] end, 5_000)
    assert eventually(fn -> creatures_of(ctx.zone, 25_637, @caravan, 200.0) == [] end, 8_000)
  end

  test "he turns to a player below him and does not tilt", %{zone: zone, guid: guid} do
    go(zone, guid, {3796.5, -957.0, -714.5})

    assert_action(zone, {:face, _, {_, -955.021, _}})
    [lookout] = unit(zone, 24_218, @caravan)
    assert_in_delta elem(lookout.entity.rotation, 1), 0.0, 0.001
  end

  @tag objectives: [1, 0, 1, 1, 1, 1]
  test "talks made before the caravan was found count when the player comes into the world",
       ctx do
    assert eventually(
             fn -> match?(%{objectives: [1, 4, 1, 1, 1, 1], state: 2}, quest(ctx.id)) end,
             5_000
           )
  end

  @tag objectives: [1, 0, 0, 0, 0, 0]
  test "the sick one: his lines, cries and run, and when", %{zone: zone, guid: guid} do
    hold_timers(zone, run(zone), 0)
    talk(zone, guid, 24_120)
    armed = Map.new(timers(zone))

    for {n, ms} <- [{0, 0}, {1, 6_000}, {2, 12_000}, {3, 18_000}],
        do: assert(armed[{:line, 24_120, guid, n}] == ms, "line #{n}")

    assert armed[{:sick, 24_120, guid}] == 5_000
    assert armed[{:run, 24_120, guid}] == 24_000

    fire(zone, {:sick, 24_120, guid}, 0)
    assert said(zone, 24_120, guid) == ["BLAARGG!!!"]
    assert Enum.any?(actions_of(zone), &match?({:visual_effect, _, 13_161}, &1))
    assert Map.new(timers(zone))[{:sick, 24_120, guid}] == 6_000

    fire(zone, {:run, 24_120, guid})
    assert Enum.any?(actions_of(zone), &match?({:move_to, _, _, _}, &1))
    assert Map.new(timers(zone))[{:gone, 24_120, guid}] == 3_000
    fire(zone, {:gone, 24_120, guid})
    assert creatures_of(zone, 24_120, {3801.313, -925.805, -542.383}, 80.0) == []
  end

  test "what each of the five says", %{zone: zone, guid: guid} do
    hold_timers(zone, run(zone), 0)

    for {unit, lines} <- [
          {24_218,
           [
             "Is it gone?! You scared it away! Lopp need your help!",
             "Caravan attacked! Was having bachelor party. Granok drink made things fuzzy.",
             "Woke up, groomsmen lost. Pumera thinking Lopp food. Unpleasant.",
             "You find groomsmen yes? Meet you back in town. Much luck."
           ]},
          {24_119,
           [
             "You save Lopp! Uh, so many drunky-drinks. How Lopp get here again?",
             "Oh yeah! Lopp remembers Groom dared Lopp to put salt on Snoglug. Bad idea.",
             "Lopp no see it under slime, but Lopp heard caravan get attacked!",
             "Lopp hop to village now. Lopp needs shower before big unity festival."
           ]},
          {24_120,
           [
             "Huh? No care... Yoush don't know me.",
             "Groom ish in trouble? Groom ish sshtupid.",
             "Princess Kamala should marry Lopp! This Lopp! Lopp got shiny too.",
             "*hic* Lopp go home. Shmells like puke round here."
           ]},
          {24_121,
           [
             "What have Lopp done... What have Lopp done...",
             "Lopp mean... nothing! Not doing anything wrong.",
             "Nothing to see here. Hopping to village now.",
             "Tell no one!"
           ]},
          {24_122,
           [
             "Lopp am thinking yoush be my Lopp friend. You sho pretty.",
             "Lopp give you many shiny. Make you happy Lopp lady. Why you don't like Lopp?",
             "Go away Warrior! Lopp putting shome moves on lovely Lopp lady.",
             "Why you gots to be sho cold girl? Never mind. Lopp outta here."
           ]}
        ] do
      for n <- 0..3, do: fire(zone, {:line, unit, guid, n})
      assert said(zone, unit, guid) == lines
    end
  end

  test "the one in love calls each class by its name", %{zone: zone} do
    hold_timers(zone, run(zone), 0)

    for {class, name} <- [
          {1, "Warrior"},
          {2, "Engineer"},
          {3, "Esper"},
          {4, "Medic"},
          {5, "Stalker"},
          {7, "Spellslinger"}
        ] do
      id = 70_000 + System.unique_integer([:positive])
      on_exit(fn -> MemoryStore.reset(id) end)
      save(id, [1, 0, 0, 0, 0, 0])
      player = holder(zone, id, connection(), class)
      fire(zone, {:line, 24_122, player, 2})
      assert ["Go away " <> rest] = said(zone, 24_122, player)
      assert String.starts_with?(rest, name <> "!")
    end
  end

  @tag objectives: [1, 0, 0, 0, 0, 0]
  test "another player in the world is sent nothing of the scene", %{zone: zone, guid: guid} do
    # (what this one is sent stays in the mailbox of a process of its own)
    inbox = spawn_link(fn -> Process.sleep(:infinity) end)
    other = 70_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(other) end)
    MemoryStore.reset(other)
    their_connection = connection(inbox)
    holder(zone, other, their_connection)
    talk(zone, guid, 24_121)
    assert_action(zone, {:visual_effect, {:spawned, {24_121, ^guid}}, 131})
    assert await_packet(:server_cinematic_visual_effect_add, 5_000)
    _ = Instance.info(zone)

    # (their connection hands on in order what it gets, each packet after the client oracle's verdict where there is one)
    send(their_connection, :all_before_this)

    assert eventually(
             fn ->
               {:messages, sent} = Process.info(inbox, :messages)
               {:connection_message, :all_before_this} in sent
             end,
             30_000
           )

    {:messages, sent} = Process.info(inbox, :messages)
    opcodes = for {:sent, opcode, _data, _verdict} <- sent, do: opcode
    assert opcodes != []
    refute :server_cinematic_visual_effect_add in opcodes
    refute :server_cinematic_complete in opcodes
  end

  test "who leaves without the quest leaves no trace in the script log", %{zone: zone} do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    passer_by = holder(zone, id)
    before = Enum.count(actions_of(zone), &match?({:cancel_timer, _}, &1))
    Instance.remove_entity(zone, passer_by)
    _ = Instance.info(zone)
    assert Enum.count(actions_of(zone), &match?({:cancel_timer, _}, &1)) == before
  end

  @tag objectives: [1, 0, 0, 0, 0, 0]
  test "who leaves while a groomsman speaks takes the units and the scene along", ctx do
    speaker = talk(ctx.zone, ctx.guid, 24_121)
    assert Map.has_key?(script_state(ctx.zone, "LoppGroomsmen"), speaker)
    Instance.remove_entity(ctx.zone, ctx.guid)
    _ = Instance.info(ctx.zone)

    for {creature, {_index, at, _yaw}} <- LoppGroomsmen.groomsmen(),
        do: assert(unit(ctx.zone, creature, at) == [])

    assert unit(ctx.zone, @snoglug, @snoglug_at) == []
    assert_action(ctx.zone, {:cancel_timer, {:line, 24_121, _, 3}})
    refute Map.has_key?(script_state(ctx.zone, "LoppGroomsmen"), speaker)
  end

  test "the scripts are bound to their world and units" do
    for {type, id, module} <- [
          {:map, 51, LoppGroomsmen},
          {:creature, 25_637, LoppGroomsmen.Pumera},
          {:creature, 24_218, LoppGroomsmen.Lookout},
          {:creature, 25_632, LoppGroomsmen.GranokWoman}
        ],
        do: assert({module, nil} in Registry.lookup(type, id))
  end
end
