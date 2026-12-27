defmodule BezgelorWorld.Quest.CaretakerShowdownTest do
  @moduledoc """
  "Caretaker Showdown" (6972) as `BezgelorWorld.Scripts.CaretakerShowdown` plays it (GitHub #2502): each player has their
  own Avatars, the talk or the first hit on a core opens the fight, two waves come, and the green Avatar ends the red one.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.CaretakerShowdown
  alias BezgelorWorld.Zone.Instance

  @script "CaretakerShowdown"
  @core 33_721
  @west_core {3180.07, -880.95, -1606.85}
  @east_core {3272.28, -881.24, -1588.59}
  @roof {3224.0, -880.5, -1592.0}

  setup tags do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    save(id, tags[:objectives] || [1, 1, 0, 0, 0, 0])

    zone =
      start_zone(
        world_id: 51,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [51], CaretakerShowdown, nil},
          {:creature, [@core], CaretakerShowdown.Core, nil}
        ],
        load_timeout: 240_000
      )

    {:ok, id: id, zone: zone, guid: holder(zone, id)}
  end

  defp save(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: 6972,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp holder(zone, id, conn \\ connection()),
    do:
      enter(zone, conn,
        id: id,
        position: @roof,
        character: [level: 13, faction_id: 167, class: 7],
        health: 500_000
      )

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, 6972])

  defp own(zone, player, {creature, at}),
    do: Enum.find(creatures_of(zone, creature, at, 3.0), &(&1.spawn_def[:only_for] == player))

  defp red(zone, player), do: own(zone, player, CaretakerShowdown.red())
  defp green(zone, player), do: own(zone, player, CaretakerShowdown.green())

  defp talk(zone, player, unit) do
    Instance.entity_interact(zone, player, unit.entity.guid)
    _ = Instance.info(zone)
    :ok
  end

  defp core(zone, at), do: zone |> creatures_of(@core, at, 4.0) |> hd()

  defp hit(zone, player, at, amount \\ 1),
    do: damage(zone, core(zone, at).entity.guid, player, amount)

  defp fire(zone, name, data \\ nil), do: trigger(zone, @script, :on_timer, [name, data])
  defp actions_of(zone), do: Enum.map(actions(zone), &elem(&1, 1))
  defp said(zone), do: for({:say, _who, text} <- actions_of(zone), do: text)
  defp timers(zone), do: for({:timer, name, ms} <- actions_of(zone), do: {name, ms})

  defp line_timers(zone),
    do: for({:timer, {:line, _p, unit}, ms, n} <- actions_of(zone), do: {unit, ms, n})

  # A text of the client's without the tag of its gesture.
  defp words(text_id) do
    {:ok, text} = BezgelorData.get_text(text_id)
    text |> String.replace(~r/\$\([^)]*\)/, "") |> String.trim()
  end

  defp waves(zone),
    do:
      for(
        {:timer, {:arrive, p, left}, _ms, wave} <- actions_of(zone),
        do: {p, left, Enum.map(wave, &elem(&1, 0))}
      )

  defp spoken(zone, who), do: for({:say, ^who, {:text_id, id}} <- actions_of(zone), do: id)

  # The script's own timers stand still, so that a test calls each beat itself.
  defp hold(zone, min_ms \\ 1_000), do: hold_timers(zone, script(zone, @script).id, min_ms)

  defp players({world, instance}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance))).player_info

  test "each player has a red Avatar of their own, and no green one", %{zone: zone, guid: guid} do
    other_id = 80_000 + System.unique_integer([:positive])
    save(other_id, [1, 1, 0, 0, 0, 0])
    on_exit(fn -> MemoryStore.reset(other_id) end)
    other = holder(zone, other_id)

    assert %{spawn_def: %{only_for: ^guid}} = mine = red(zone, guid)
    assert %{spawn_def: %{only_for: ^other}} = theirs = red(zone, other)
    assert mine.entity.guid != theirs.entity.guid
    {creature, at} = CaretakerShowdown.green()
    assert creatures_of(zone, creature, at, 5.0) == []
    {creature, at} = CaretakerShowdown.red()

    assert length(creatures_of(zone, creature, at, 5.0)) == 2,
           "somebody stands there for everybody"
  end

  @tag objectives: [1, 0, 0, 0, 0, 0]
  test "nobody stands there before the silo is reached", %{zone: zone, guid: guid} do
    refute red(zone, guid)
  end

  test "the talk does the optional step, and the waves come with his second line and after it", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    hold(zone)
    talk(zone, guid, red(zone, guid))
    assert quest(id).objectives == [1, 1, 1, 0, 0, 0]
    assert said(zone) == [words(302_624)]
    # (the times of the recordings)
    assert timers(zone) == [{{:prepare, guid}, 6_000}]
    assert waves(zone) == []

    fire(zone, {:prepare, guid})
    assert said(zone) == [words(302_624), words(302_625)]
    assert [{^guid, 1, [33_786, 33_785]}] = waves(zone)
    assert {{:again, guid}, 11_000} in timers(zone)
    assert line_timers(zone) == [{33_786, 3_400, 0}, {33_785, 5_400, 0}]

    fire(zone, {:again, guid})

    assert [{^guid, 1, _}, {^guid, 0, [33_788, 33_788]}] =
             Enum.sort_by(waves(zone), &(-elem(&1, 1)))

    # (a third call finds none left)
    fire(zone, {:again, guid})
    assert length(waves(zone)) == 2
  end

  test "the first hit on a core opens the scene and calls a wave at once, the next hits call none",
       %{
         id: id,
         zone: zone,
         guid: guid
       } do
    hold(zone)
    hit(zone, guid, @west_core)
    assert eventually(fn -> quest(id).objectives == [1, 1, 1, 0, 0, 0] end, 5_000)
    assert [{^guid, 1, [33_786, 33_785]}] = waves(zone)
    hit(zone, guid, @west_core)
    hit(zone, guid, @east_core)
    _ = Instance.info(zone)
    assert length(waves(zone)) == 1

    fire(zone, {:prepare, guid})
    assert length(waves(zone)) == 2
  end

  test "the clones fight the player, speak in turn and are silent once dead", %{
    zone: zone,
    guid: guid
  } do
    hold(zone, 2_000)
    hit(zone, guid, @west_core)

    for {unit, pause, texts} <- [
          {33_786, 8_000, [485_498, 485_499, 485_502, 485_513]},
          {33_785, 9_000, [485_524, 485_526, 485_528, 485_536, 485_540]}
        ] do
      clone = fighting(zone, unit)
      refute clone.spawn_def[:only_for]
      refute clone.spawn_def[:add_of]

      rounds = length(texts)
      for n <- 0..rounds, do: fire(zone, {:line, guid, unit}, n)
      assert spoken(zone, clone.entity.guid) == texts ++ [hd(texts)]
      assert {unit, pause, rounds + 1} in line_timers(zone)

      damage(zone, clone.entity.guid, guid, 1_000_000)
      started = length(line_timers(zone))
      fire(zone, {:line, guid, unit}, 1)
      assert length(spoken(zone, clone.entity.guid)) == rounds + 1
      assert length(line_timers(zone)) == started
    end
  end

  test "a living clone that does not fight keeps its line for later", %{zone: zone, guid: guid} do
    hold(zone, 2_000)
    hit(zone, guid, @west_core)
    clone = fighting(zone, 33_786).entity.guid

    # (beyond its leash: it gives up and goes home)
    Instance.player_moved(zone, guid, {3224.0, -880.5, -2100.0}, nil)

    assert eventually(
             fn ->
               match?(
                 %{ai: %{state: s}} when s not in [:combat, :dead],
                 Instance.get_creature(zone, clone)
               )
             end,
             10_000
           )

    fire(zone, {:line, guid, 33_786}, 2)
    assert spoken(zone, clone) == []
    assert List.last(line_timers(zone)) == {33_786, 8_000, 2}
  end

  # The living unit of `creature` on the roof, once it fights.
  defp fighting(zone, creature) do
    {_red, at} = CaretakerShowdown.red()
    find = fn -> Enum.find(creatures_of(zone, creature, at, 80.0), &(&1.ai.state == :combat)) end
    assert eventually(fn -> find.() != nil end, 5_000)
    find.()
  end

  test "a core counts once for who kills it, is back soon for a second player alone, and both finish",
       %{
         id: id,
         zone: zone,
         guid: guid
       } do
    hold(zone)
    other_id = 80_000 + System.unique_integer([:positive])
    save(other_id, [1, 1, 0, 0, 0, 0])
    on_exit(fn -> MemoryStore.reset(other_id) end)
    other = holder(zone, other_id)

    hit(zone, guid, @west_core, 1_000_000)
    assert eventually(fn -> quest(id).objectives == [1, 1, 1, 1, 0, 0] end, 5_000)
    assert words(302_626) in said(zone)
    assert Enum.at(quest(other_id).objectives, 3) == 0

    # (it is out of the zone between its decay and its respawn)
    alive = fn at -> Enum.any?(creatures_of(zone, @core, at, 4.0), &(&1.ai.state != :dead)) end
    assert eventually(fn -> alive.(@west_core) end, 20_000)

    unseen = fn player, at ->
      Instance.unseen?(players(zone)[player], core(zone, at).entity.guid)
    end

    assert eventually(fn -> unseen.(guid, @west_core) end, 5_000)
    refute unseen.(guid, @east_core)
    refute unseen.(other, @west_core)

    # The same core again, with the credit to the same player (a group mate's kill): it does not count.
    hit(zone, guid, @west_core, 1_000_000)
    _ = Instance.info(zone)
    refute alive.(@west_core)
    assert quest(id).objectives == [1, 1, 1, 1, 0, 0]

    hit(zone, guid, @east_core, 1_000_000)
    assert eventually(fn -> quest(id).objectives == [1, 1, 1, 2, 0, 0] end, 5_000)
    assert List.last(said(zone)) == words(302_627)
    assert {{:meet, guid}, 2_250} in timers(zone)
    fire(zone, {:meet, guid})
    assert {:talking_head, guid, 3348} in actions_of(zone)

    assert eventually(fn -> alive.(@west_core) and alive.(@east_core) end, 20_000)
    for at <- [@west_core, @east_core], do: hit(zone, other, at, 1_000_000)
    assert eventually(fn -> quest(other_id).objectives == [1, 1, 1, 2, 0, 0] end, 5_000)
    assert quest(id).objectives == [1, 1, 1, 2, 0, 0]
  end

  @tag objectives: [1, 1, 1, 2, 0, 0]
  test "the end: the green one comes, the red one dies, the steps are done as they go", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    hold(zone)
    talk(zone, guid, red(zone, guid))
    assert quest(id).objectives == [1, 1, 1, 2, 0, 0], "the step is done before the scene"
    talk(zone, guid, red(zone, guid))

    assert Enum.count(timers(zone), &match?({{:gone, ^guid}, _}, &1)) == 1,
           "a second talk starts it again"

    # The times of the recordings, from the talk.
    assert timers(zone) == [
             {{:green_in, guid}, 4_000},
             {{:disappointed, guid}, 7_000},
             {{:delete, guid}, 13_000},
             {{:thrown_back, guid}, 14_500},
             {{:let_go, guid}, 17_800},
             {{:impossible, guid}, 18_000},
             {{:gone, guid}, 21_500}
           ]

    fire(zone, {:green_in, guid})
    assert green(zone, guid)
    for beat <- [:disappointed, :delete, :thrown_back], do: fire(zone, {beat, guid})

    assert Enum.any?(
             actions_of(zone),
             &match?({:visual_effect, {:spawned, {33_720, ^guid}}, 677}, &1)
           )

    fire(zone, {:let_go, guid})

    # What was put on them for the scene is taken off again.
    for {avatar, effect} <- [{33_887, 24_166}, {33_720, 35_074}, {33_720, 30_904}] do
      assert {:visual_effect, {:spawned, {avatar, guid}}, effect} in actions_of(zone)
      assert {:visual_effect_end, {:spawned, {avatar, guid}}, effect} in actions_of(zone)
    end

    # A death in the middle leaves the scene as it is.
    trigger(zone, @script, :on_wake, [%{guid: guid}])
    refute Enum.any?(actions_of(zone), &match?({:cancel_timer, {:impossible, _}}, &1))
    talk(zone, guid, red(zone, guid))
    assert Enum.count(timers(zone), &match?({{:gone, ^guid}, _}, &1)) == 1

    fire(zone, {:impossible, guid})
    assert said(zone) == Enum.map([317_727, 305_834, 305_835, 317_700], &words/1)
    assert %{ai: %{state: :dead}} = red(zone, guid)
    fire(zone, {:gone, guid})
    refute red(zone, guid)
    assert quest(id).objectives == [1, 1, 1, 2, 1, 0]

    talk(zone, guid, green(zone, guid))

    assert List.last(said(zone)) == words(305_853)
    assert {{:hologram_out, guid}, 6_300} in timers(zone)
    assert {{:green_out, guid}, 7_200} in timers(zone)
    assert {{:farewell, guid}, 7_750} in timers(zone)

    fire(zone, {:hologram_out, guid})
    assert {:visual_effect, {:spawned, {33_887, guid}}, 782} in actions_of(zone)
    fire(zone, {:green_out, guid})
    refute green(zone, guid)
    fire(zone, {:farewell, guid})
    assert %{objectives: [1, 1, 1, 2, 1, 1], state: 2} = quest(id)
    assert script_state(zone, @script) == %{}
  end

  @tag objectives: [1, 1, 1, 2, 1, 0]
  test "who comes back for the farewell finds the green one", %{zone: zone, guid: guid} do
    assert green(zone, guid)
    refute red(zone, guid)
  end

  test "no line prints the tag of its gesture", %{zone: zone, guid: guid} do
    hold(zone)
    talk(zone, guid, red(zone, guid))
    fire(zone, {:prepare, guid})
    refute Enum.any?(said(zone), &(&1 =~ "self.visual"))

    assert Enum.any?(
             actions_of(zone),
             &match?({:visual_effect, {:spawned, {33_720, ^guid}}, 17_005}, &1)
           )
  end

  test "leaving takes the Avatar and the foes away, and nothing fails", %{zone: zone, guid: guid} do
    hit(zone, guid, @west_core)
    {creature, at} = CaretakerShowdown.red()
    assert eventually(fn -> creatures_of(zone, 33_786, at, 80.0) != [] end, 5_000)
    Instance.leave(zone, guid)

    assert eventually(
             fn ->
               creatures_of(zone, creature, at, 5.0) == [] and
                 creatures_of(zone, 33_786, at, 80.0) == []
             end,
             5_000
           )

    assert script_state(zone, @script) == %{}
    assert script_errors(zone) == []
  end

  test "a death ends the waves, and the next hit calls them again", %{zone: zone, guid: guid} do
    hold(zone, 2_000)
    hit(zone, guid, @west_core)
    {_red, at} = CaretakerShowdown.red()

    foes = fn ->
      for id <- [33_786, 33_785],
          c <- creatures_of(zone, id, at, 80.0),
          c.ai.state != :dead,
          do: c
    end

    assert eventually(fn -> length(foes.()) == 2 end, 5_000)
    # One of them is a body when the player wakes: the clone of the next run speaks all the same.
    damage(zone, fighting(zone, 33_786).entity.guid, guid, 1_000_000)

    trigger(zone, @script, :on_wake, [%{guid: guid}])
    assert foes.() == []
    hit(zone, guid, @west_core)
    _ = Instance.info(zone)
    assert length(waves(zone)) == 2

    clone = fighting(zone, 33_786).entity.guid
    fire(zone, {:line, guid, 33_786}, 0)
    assert spoken(zone, clone) == [485_498]
  end

  test "a death after the cores takes the living foes away too", %{id: id, zone: zone, guid: guid} do
    hold(zone, 2_000)
    hit(zone, guid, @west_core)
    clone = fighting(zone, 33_786).entity.guid
    for at <- [@west_core, @east_core], do: hit(zone, guid, at, 1_000_000)
    assert eventually(fn -> Enum.at(quest(id).objectives, 3) == 2 end, 5_000)
    assert Instance.get_creature(zone, clone)

    trigger(zone, @script, :on_wake, [%{guid: guid}])
    refute Instance.get_creature(zone, clone)
  end

  @tag objectives: [1, 0, 0, 0, 0, 0]
  test "who reaches the silo finds the red Avatar there, with the call", %{zone: zone, guid: guid} do
    assert {:ok, _} = Instance.quest_command(zone, guid, {:step, 6972, 2})
    assert eventually(fn -> red(zone, guid) != nil end, 5_000)
    assert {:talking_head, guid, 3347} in actions_of(zone)
  end

  test "dropping the quest takes the Avatar and the foes away", %{zone: zone, guid: guid} do
    hold(zone, 2_000)
    hit(zone, guid, @west_core)
    clone = fighting(zone, 33_786).entity.guid
    Instance.quest_abandon(zone, guid, 6972)

    assert eventually(
             fn -> red(zone, guid) == nil and Instance.get_creature(zone, clone) == nil end,
             5_000
           )

    assert script_state(zone, @script) == %{}
  end

  @tag objectives: [1, 0, 0, 0, 0, 0]
  test "the Safety Avatar's calls come with the steps", %{id: id, zone: zone, guid: guid} do
    trigger(zone, @script, :on_objective_update, [%{guid: guid}, 6972, 0, 1])
    trigger(zone, @script, :on_objective_update, [%{guid: guid}, 6972, 1, 1])
    assert for({:talking_head, ^guid, call} <- actions_of(zone), do: call) == [3369, 3347]
    refute red(zone, guid), "the silo is not reached"
    assert quest(id).objectives == [1, 0, 0, 0, 0, 0]
  end

  test "the taxi stop, the explorers and the three in the camp show at their steps" do
    alias BezgelorWorld.Quest.QuestLog
    alias BezgelorWorld.Zone.VisibilityGates

    log = fn state, objectives ->
      %QuestLog{
        QuestLog.new()
        | quests: %{
            6972 => %{id: 6972, state: state, objectives: objectives, flags: 2, reset: nil}
          }
      }
    end

    on_the_way = log.(1, [1, 0, 0, 0, 0, 0])
    fighting = log.(1, [1, 1, 1, 0, 0, 0])
    done = log.(2, [1, 1, 1, 2, 1, 1])

    shown = fn id ->
      gate = VisibilityGates.gate(id)
      assert gate, "#{id} has no gate the server applies"
      for log <- [on_the_way, fighting, done], do: VisibilityGates.shown?(gate, log)
    end

    # The explorers who show the way up; the taxi stop; the three of the camp, and whose place they take.
    for id <- 34_335..34_338, do: assert(shown.(id) == [true, false, false], "#{id}")

    for id <- [34_343, 34_350, 34_351, 34_382, 34_383],
        do: assert(shown.(id) == [false, false, true], "#{id}")

    for id <- [52_479, 52_483, 52_484], do: assert(shown.(id) == [false, false, true], "#{id}")
    assert shown.(32_994) == [true, true, false]
  end
end
