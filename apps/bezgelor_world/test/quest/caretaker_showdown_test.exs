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
        character: [level: 13, faction_id: 166, class: 7],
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
    assert "The Safety Avatar is a fool" <> _ = hd(said(zone))
    assert {{:prepare, guid}, CaretakerShowdown.prepare_ms()} in timers(zone)
    assert waves(zone) == []

    fire(zone, {:prepare, guid})
    assert [{^guid, 1, [33_786, 33_785]}] = waves(zone)
    assert {{:again, guid}, CaretakerShowdown.again_ms()} in timers(zone)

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
    {_red, at} = CaretakerShowdown.red()
    clone = fn -> zone |> creatures_of(33_786, at, 80.0) |> List.first() end
    assert eventually(fn -> match?(%{ai: %{state: :combat}}, clone.()) end, 5_000)
    refute clone.().spawn_def[:only_for]
    refute clone.().spawn_def[:add_of]

    clone_guid = clone.().entity.guid
    for n <- 0..4, do: fire(zone, {:line, guid, 33_786}, n)
    assert spoken(zone, clone_guid) == [485_498, 485_499, 485_502, 485_513, 485_498]

    damage(zone, clone_guid, guid, 1_000_000)
    fire(zone, {:line, guid, 33_786}, 1)
    assert length(spoken(zone, clone_guid)) == 5
  end

  test "a core counts for who kills it, stands again soon and out of their view, and a second player finishes too",
       %{
         id: id,
         zone: zone,
         guid: guid
       } do
    other_id = 80_000 + System.unique_integer([:positive])
    save(other_id, [1, 1, 0, 0, 0, 0])
    on_exit(fn -> MemoryStore.reset(other_id) end)
    other = holder(zone, other_id)

    for at <- [@west_core, @east_core], do: hit(zone, guid, at, 1_000_000)
    assert eventually(fn -> quest(id).objectives == [1, 1, 1, 2, 0, 0] end, 5_000)
    assert Enum.at(quest(other_id).objectives, 3) == 0

    # (it is out of the zone between its decay and its respawn)
    alive = fn at -> Enum.any?(creatures_of(zone, @core, at, 4.0), &(&1.ai.state != :dead)) end
    assert eventually(fn -> alive.(@west_core) and alive.(@east_core) end, 20_000)

    unseen = fn player, at ->
      Instance.unseen?(players(zone)[player], core(zone, at).entity.guid)
    end

    assert eventually(fn -> unseen.(guid, @west_core) and unseen.(guid, @east_core) end, 5_000)
    refute unseen.(other, @west_core) or unseen.(other, @east_core)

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

    fire(zone, {:green_in, guid})
    assert green(zone, guid)
    fire(zone, {:impossible, guid})
    assert %{ai: %{state: :dead}} = red(zone, guid)
    fire(zone, {:gone, guid})
    refute red(zone, guid)
    assert quest(id).objectives == [1, 1, 1, 2, 1, 0]

    talk(zone, guid, green(zone, guid))

    assert "Thank you for your assistance" <> _ =
             zone |> said() |> Enum.find(&(&1 =~ "assistance"))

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
    foes = fn -> creatures_of(zone, 33_786, at, 80.0) ++ creatures_of(zone, 33_785, at, 80.0) end
    assert eventually(fn -> length(foes.()) == 2 end, 5_000)

    trigger(zone, @script, :on_wake, [%{guid: guid}])
    assert foes.() == []
    hit(zone, guid, @west_core)
    _ = Instance.info(zone)
    assert length(waves(zone)) == 2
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

    camp = VisibilityGates.gate(32_994)

    for id <- [52_479, 52_483, 52_484] do
      gate = VisibilityGates.gate(id)
      refute VisibilityGates.shown?(gate, fighting)
      assert VisibilityGates.shown?(gate, done)
    end

    assert VisibilityGates.shown?(camp, fighting)
    refute VisibilityGates.shown?(camp, done)
    assert VisibilityGates.shown?(12_873, on_the_way)
    refute VisibilityGates.shown?(12_873, done)
    refute VisibilityGates.shown?(12_096, fighting)
    assert VisibilityGates.shown?(12_096, done)
  end
end
