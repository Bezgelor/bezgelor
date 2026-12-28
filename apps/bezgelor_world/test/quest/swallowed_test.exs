defmodule BezgelorWorld.Quest.SwallowedTest do
  @moduledoc """
  "An Ooze Ate My Brother!" (7964, Dominion, GitHub #3158), "An Ooze Ate My Lover!" (8044, Exile) and "Eaten!" (3297):
  the one eaten is in the beast whose death fills the quest's hidden tally (`BezgelorWorld.Scripts.Swallowed`).
  """
  use BezgelorWorld.ScriptCase, async: false

  defmodule Stage do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_load(ctx) do
      for {{creature, position}, n} <- Enum.with_index(args(ctx)),
          action <- [
            {:spawn, creature, position, %{tag: {:unit, n}}},
            {:set_flags, {:spawned, {:unit, n}}, %{stationary: true}}
          ],
          do: action
    end
  end

  alias BezgelorWorld.Quest.{Communicator, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Scripts.Swallowed
  alias BezgelorWorld.Zone.PlayerQuests

  @ooze 48_126
  @farlo 39_136
  @nooks 40_080
  @furlo 10_278
  @behemoth 61_490
  @beast_at {20.0, 0.0, 0.0}

  # Furlo Gre before and after, and Farlo beside him; and a Farlo elsewhere, who belongs to no camp.
  @camp_before {39_135, {2276.28, 0.0, -392.22}}
  @camp_after [{39_135, {1975.69, 0.0, -552.67}}, {39_136, {1973.32, 0.0, -555.25}}]

  setup do
    id = 84_000 + 10 * System.unique_integer([:positive])
    on_exit(fn -> for n <- 0..2, do: MemoryStore.reset(id + n) end)
    {:ok, id: id}
  end

  describe "a kill" do
    test "does the tally alone, not the step the player sees" do
      for {quest, before, beast, expected} <- [
            {7964, [0, 3], @ooze, [0, 4]},
            {8044, [0, 0], @ooze, [0, 1]},
            {3297, [0, 0], @behemoth, [250, 0]},
            {3297, [500, 0], 15_600, [750, 0]}
          ] do
        assert kill(quest, before, beast) == {1, expected}, "#{quest}"
      end
    end

    test "fills the tally at the fifteenth ooze and the fourth mammodin" do
      assert kill(7964, [0, 14], @ooze) == {1, [0, 15]}
      assert kill(3297, [750, 0], @behemoth) == {1, [1000, 0]}
    end

    test "the visible steps are the script's" do
      for step <- [4299, 14_378, 14_544],
          do: assert(BezgelorWorld.Script.Registry.owned_objective?(step))

      refute ObjectiveRules.matches?(
               %{id: 14_378, type: 5, data: 0, target_group: 4935},
               {:activate, @ooze},
               [4935]
             )
    end
  end

  test "the client's own rows have Farlo and Nooks call at the accept, and at five and ten kills while the tally is open" do
    for {quest, calls} <- [{7964, [3914, 3915, 3917]}, {8044, [4019, 4020, 4021]}] do
      assert for(tally <- 0..15, do: {tally, rings(quest, calls, tally)})
             |> Enum.reject(&(elem(&1, 1) == [])) ==
               for(tally <- 0..15, do: {tally, expected_calls(calls, tally)})
               |> Enum.reject(&(elem(&1, 1) == []))
    end
  end

  describe "the fifteenth ooze" do
    test "holds the brother: he stands where it fell, for that player only, and the quest is done",
         %{id: id} do
      zone = zone([{@ooze, @beast_at}])
      guid = holder(zone, id, 7964, [0, 14])

      other =
        enter(zone, connection(),
          id: id + 1,
          position: {0.0, 0.0, 0.0},
          character: [faction_id: 166]
        )

      # (on higher ground, which he does not lean towards)
      Instance.player_moved(zone, guid, {0.0, 6.0, 0.0}, nil)

      [%{entity: %{guid: ooze}}] = creatures_of(zone, @ooze, @beast_at)
      kill_beast(zone, @ooze, guid)

      assert eventually(fn -> quest(id, 7964) == {2, [1, 15]} end, 5_000),
             inspect(quest(id, 7964))

      # The body he stands in leaves that player's view, and nobody else's.
      assert ooze in Instance.hidden_units(zone, guid)
      refute ooze in Instance.hidden_units(zone, other)

      # It is shown to them again when the corpse is gone: the ooze comes back as the same unit.
      assert_action(zone, {:timer, {:body_gone, ^guid, ^ooze}, _})
      trigger(zone, "Swallowed", :on_timer, [{:body_gone, guid, ooze}, nil])
      assert eventually(fn -> ooze not in Instance.hidden_units(zone, guid) end, 1_000)

      assert [farlo] = creatures_of(zone, @farlo, @beast_at, 5.0)
      refute farlo.entity.guid in Instance.hidden_units(zone, guid)
      assert BezgelorProtocol.CreatureView.shown_to?(farlo, guid)
      refute BezgelorProtocol.CreatureView.shown_to?(farlo, other)

      assert match?({_yaw, +0.0, _roll}, farlo.entity.rotation) or
               elem(farlo.entity.rotation, 1) == 0.0

      assert script_errors(zone) == []
    end

    test "one before holds nobody", %{id: id} do
      zone = zone([{@ooze, @beast_at}])
      guid = holder(zone, id, 7964, [0, 13])
      kill_beast(zone, @ooze, guid)

      assert eventually(fn -> quest(id, 7964) == {1, [0, 14]} end, 3_000),
             inspect(quest(id, 7964))

      Process.sleep(1_500)
      assert quest(id, 7964) == {1, [0, 14]}
      assert creatures_of(zone, @farlo, @beast_at, 50.0) == []
    end

    test "holds Nooks for the Exile", %{id: id} do
      zone = zone([{@ooze, @beast_at}])
      guid = holder(zone, id, 8044, [0, 14], 167)
      kill_beast(zone, @ooze, guid)

      assert eventually(fn -> quest(id, 8044) == {2, [1, 15]} end, 5_000),
             inspect(quest(id, 8044))

      assert [_] = creatures_of(zone, @nooks, @beast_at, 5.0)
    end
  end

  describe "a pending rescue" do
    defp context(tally, state) do
      player = %BezgelorCore.Entity{guid: 1, type: :player}

      %BezgelorWorld.Script.Context{
        state: state,
        z: %{entities: %{1 => player}, player_info: %{1 => %{quests: log(7964, [0, tally])}}}
      }
    end

    defp pending do
      {[], initial} = Swallowed.on_load(nil)
      player = %{guid: 1, position: @beast_at}

      {[{:timer, name, _}], state} =
        Swallowed.on_objective_update(player, 7964, 1, 15, context(15, initial))

      {name, state}
    end

    test "abandoning clears the rescue and its callback cannot credit a fresh acceptance" do
      {name, state} = pending()
      result = Swallowed.on_quest_state_change(%{guid: 1}, 7964, nil, 1, context(15, state))
      after_exit = if is_tuple(result), do: elem(result, 1), else: state
      assert {[], _} = Swallowed.on_timer(name, nil, context(0, after_exit))
      assert after_exit.due == %{}
      assert {:cancel_timer, name} in elem(result, 0)
    end

    test "even a matching callback needs the full tally" do
      {name, state} = pending()
      assert {[], %{due: due}} = Swallowed.on_timer(name, nil, context(14, state))
      assert due == %{}
    end

    test "an earlier callback cannot take a new rescue at the same position" do
      {old, _} = pending()
      {current, state} = pending()
      assert {[], ^state} = Swallowed.on_timer(old, nil, context(15, state))
      assert {actions, cleared} = Swallowed.on_timer(current, nil, context(15, state))
      assert {:advance_objective, 1, 14_378, 1} in actions
      assert {[], ^cleared} = Swallowed.on_timer(current, nil, context(15, cleared))
    end
  end

  test "Furlo Gre moves while the player is there, though he is dead in the later place", %{
    id: id
  } do
    zone = zone([{@ooze, @beast_at}, @camp_before | @camp_after])
    [before] = camp(zone, [@camp_before])
    [furlo_gre, _farlo] = later = camp(zone, @camp_after)

    guid = holder(zone, id, 7964, [0, 14])
    assert eventually(fn -> hidden(zone, guid, [before | later]) == later end, 3_000)

    damage(zone, furlo_gre, guid, 10_000_000)

    dead? = fn ->
      match?([%{ai: %{state: :dead}}], creatures_of(zone, 39_135, {1975.69, 0.0, -552.67}, 5.0))
    end

    assert eventually(dead?, 1_000)
    kill_beast(zone, @ooze, guid)

    assert eventually(fn -> hidden(zone, guid, [before | later]) == [before] end, 5_000),
           inspect(quest(id, 7964))

    assert script_errors(zone) == []
  end

  test "the units of the camps come back when they are killed" do
    rows =
      for {1061, units} <- BezgelorWorld.DesignedSpawns.all(),
          e <- units,
          e.creature_id in [39_135, 39_136, 40_080, 40_081],
          do: e

    assert length(rows) >= 4
    for e <- rows, do: assert(e.respawn_time_ms > 0, inspect(e))
  end

  test "the scripts are bound to the beasts and the worlds of the quests" do
    alias BezgelorWorld.Script.Registry

    for world <- [22, 1061],
        do: assert(List.keymember?(Registry.lookup(:map, world), Swallowed, 0))

    for beast <- [15_600, 61_490, 61_492, 61_531],
        do: assert(List.keymember?(Registry.lookup(:creature, beast), Swallowed.Beast, 0))
  end

  describe "a character who comes into the zone" do
    test "with the step done and the tally short has the tally made up", %{id: id} do
      zone = zone([])
      holder(zone, id, 7964, [1, 4])

      assert eventually(fn -> quest(id, 7964) == {2, [1, 15]} end, 5_000),
             inspect(quest(id, 7964))
    end

    test "with a full tally finds the one eaten at once", %{id: id} do
      zone = zone([])
      holder(zone, id, 7964, [0, 15])

      assert eventually(fn -> quest(id, 7964) == {2, [1, 15]} end, 5_000),
             inspect(quest(id, 7964))

      assert [_] = creatures_of(zone, @farlo, {0.0, 0.0, 0.0}, 5.0)
    end

    test "sees Furlo Gre where his quest has him, and the other faction both", %{id: id} do
      zone = zone([@camp_before | @camp_after])
      [before] = camp(zone, [@camp_before])
      later = camp(zone, @camp_after)

      guid = holder(zone, id, 7964, [0, 0])
      assert eventually(fn -> hidden(zone, guid, [before | later]) == later end, 3_000)

      MemoryStore.save_quest(id + 1, %{
        id: 7964,
        state: 3,
        flags: 0,
        objectives: [1, 15],
        reset: nil
      })

      done =
        enter(zone, connection(),
          id: id + 1,
          position: {0.0, 0.0, 0.0},
          character: [faction_id: 166]
        )

      assert eventually(fn -> hidden(zone, done, [before | later]) == [before] end, 3_000)

      exile =
        enter(zone, connection(),
          id: id + 2,
          position: {0.0, 0.0, 0.0},
          character: [faction_id: 167]
        )

      Process.sleep(300)
      assert hidden(zone, exile, [before | later]) == []
    end
  end

  describe "Eaten!" do
    test "Furlo calls at the second mammodin", %{id: id} do
      zone = zone([{@behemoth, @beast_at}])
      guid = holder(zone, id, 3297, [250, 0])
      hit_and_kill(zone, @behemoth, guid)
      assert_action(zone, {:talking_head, ^guid, {:text, 191_554, @furlo}})
      refute Enum.any?(actions(zone), &match?({_, {:say, _, _}}, &1))
    end

    test "the fourth speaks with his voice, bursts, and he takes the quest in where it fell", %{
      id: id
    } do
      zone = zone([{@behemoth, @beast_at}])
      guid = holder(zone, id, 3297, [750, 0])
      [%{entity: %{guid: beast}}] = creatures_of(zone, @behemoth, @beast_at)

      damage(zone, beast, guid, 1)
      damage(zone, beast, guid, 1)

      assert_action(
        zone,
        {:say, :self, "Stupid Warrior! Too slow! Execute mammodin at once! Unable to bre-"}
      )

      assert Enum.count(actions(zone), &match?({_, {:say, :self, _}}, &1)) == 1

      damage(zone, beast, guid, 10_000_000)
      assert_action(zone, {:say, ^beast, {:text_id, 191_573}})

      assert eventually(fn -> quest(id, 3297) == {2, [1000, 1]} end, 5_000),
             inspect(quest(id, 3297))

      assert [_] = creatures_of(zone, @furlo, @beast_at, 5.0)
      assert script_errors(zone) == []
    end

    test "the ones before say nothing", %{id: id} do
      zone = zone([{@behemoth, @beast_at}])
      guid = holder(zone, id, 3297, [500, 0])
      hit_and_kill(zone, @behemoth, guid)
      assert eventually(fn -> quest(id, 3297) == {1, [750, 0]} end, 3_000)
      refute Enum.any?(actions(zone), &match?({_, {:say, _, _}}, &1))
    end

    test "two players' fourth says its last line once, and each has the panel", %{id: id} do
      zone = zone([{@behemoth, @beast_at}])
      guid = holder(zone, id, 3297, [750, 0])
      other = holder(zone, id + 1, 3297, [750, 0])
      [%{entity: %{guid: beast}}] = creatures_of(zone, @behemoth, @beast_at)

      damage(zone, beast, other, 1)
      damage(zone, beast, guid, 1)
      damage(zone, beast, guid, 10_000_000)

      assert eventually(
               fn ->
                 quest(id, 3297) == {2, [1000, 1]} and quest(id + 1, 3297) == {2, [1000, 1]}
               end,
               5_000
             )

      assert Enum.count(actions(zone), &match?({_, {:say, ^beast, {:text_id, 191_573}}}, &1)) == 1

      assert Enum.sort(for({_, {:packet, to, _}} <- actions(zone), do: to)) ==
               Enum.sort([guid, other])
    end

    test "nobody is in a mammodin once the tally is full" do
      inside = fn tally ->
        for {quest, _} <- Swallowed.inside(@behemoth, fn _ -> {1, [tally, 0]} end), do: quest
      end

      assert {inside.(500), inside.(750), inside.(1000)} == {[], [3297], []}
    end
  end

  defp zone(units) do
    start_zone(
      scripts: [
        {:map, :all, Stage, units},
        {:map, :all, Swallowed, nil},
        {:creature, [@behemoth], Swallowed.Beast, nil}
      ]
    )
  end

  defp holder(zone, id, quest, objectives, faction \\ 166) do
    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    enter(zone, connection(),
      id: id,
      position: {0.0, 0.0, 0.0},
      health: 1_000_000,
      character: [level: 47, faction_id: faction]
    )
  end

  defp kill_beast(zone, creature, guid) do
    [%{entity: %{guid: beast}}] = creatures_of(zone, creature, @beast_at)
    damage(zone, beast, guid, 10_000_000)
  end

  # A hit the beast survives first: its voice needs one.
  defp hit_and_kill(zone, creature, guid) do
    [%{entity: %{guid: beast}}] = creatures_of(zone, creature, @beast_at)
    damage(zone, beast, guid, 1)
    damage(zone, beast, guid, 10_000_000)
  end

  defp quest(id, quest) do
    case id |> MemoryStore.dump() |> get_in([:quests, quest]) do
      %{state: state, objectives: objectives} -> {state, objectives}
      nil -> nil
    end
  end

  defp camp(zone, places) do
    for {creature, at} <- places,
        %{entity: %{guid: guid}} <- creatures_of(zone, creature, at, 5.0),
        do: guid
  end

  defp hidden(zone, guid, units),
    do: Enum.filter(units, &(&1 in Instance.hidden_units(zone, guid)))

  defp log(quest, objectives), do: QuestLog.new([%{id: quest, state: 1, objectives: objectives}])

  defp kill(quest, before, beast) do
    player = %{character: %{id: nil, level: 47}, quests: log(quest, before), guid: 1}
    {player, _out} = PlayerQuests.creature_killed(player, beast)

    %{state: state, objectives: objectives} =
      Enum.find(QuestLog.active(player.quests), &(&1.id == quest))

    {state, objectives}
  end

  # The calls the client would ring with the tally at `tally`: the row's own conditions, its prerequisite the client's
  # QuestObjective1 (23): the progress of the objective with index 1 equal to the value.
  defp rings(quest, calls, tally) do
    log = log(quest, [0, tally])

    meets = fn id ->
      {:ok,
       %{prerequisiteTypeId0: 23, prerequisiteComparisonId0: 1, objectId0: ^quest, value0: value}} =
        BezgelorData.Store.get_prerequisite(id)

      value == tally
    end

    for id <- calls,
        {:ok, row} = BezgelorData.Store.get(:communicator_messages, id),
        Communicator.meets?(row, %{
          level: 47,
          class: 1,
          race: 1,
          faction: 166,
          log: log,
          meets_prerequisite: meets
        }),
        do: id
  end

  defp expected_calls([accept, five, ten], tally) do
    [accept] ++ if(tally == 5, do: [five], else: []) ++ if(tally == 10, do: [ten], else: [])
  end
end
