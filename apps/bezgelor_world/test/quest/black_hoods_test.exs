defmodule BezgelorWorld.Quest.BlackHoodsTest do
  @moduledoc """
  "The Black Hoods" (Quest2 5070, Whitevale; GitHub #2466). "Find the Black Hood agents disguised as Bar Patrons" (7452,
  0/2) names a TargetGroup of the four ordinary patrons and the two agents, so two ordinary patrons did it. The hidden
  talk to Agent Zero (7465) is required: with both meetings done, the quest stood in the tracker with no step under it.
  Nobody in the bar said a word.

  In a recording of retail (docs/design/designed-values.md, Quests) the player says the code phrase to whomever they ask,
  a patron answers 2 s later and counts for nothing, and an agent counts about 9 s after he was asked.
  `BezgelorWorld.Scripts.BlackHoods` runs it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Faction

  alias BezgelorWorld.Quest.{
    ClientActivation,
    Info,
    MemoryStore,
    ObjectiveRules,
    QuestLog,
    Relations
  }

  alias BezgelorWorld.Script.Registry

  @moduletag timeout: 180_000

  # The zone script driven by hand: `trigger(zone, "Hand", :on_signal, [:do, actions])`.
  defmodule Hand do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:do, actions, _ctx), do: actions
    def on_signal(_name, _data, _ctx), do: :ok
  end

  @quest 5070
  @accepted 1
  @achieved 2
  @found 7452
  @patrons [20_527, 20_554, 20_555, 21_517]
  @lazilo 20_532
  @zero 20_531
  @agents [@lazilo, @zero]
  # "Where Have All the Groomsmen Gone?": a step over a group whose members have hidden talks, too.
  @groomsmen 5539
  # Between the counter and the agents, in the Last Man Standing.
  @bar {4680.5, -938.5, -696.5}

  @phrase "The chompacabra meet at midnight."
  @brush_offs [
    "Whoa there, buddy! No offense, but you're not my type.",
    "Who do you take me for? I ain't meeting you nowhere!",
    "Do I know you...?",
    "I'm sorry, I think you've mistaken me for someone else.",
    "Chompa-whaha? Get lost, weirdo!"
  ]
  @answers %{
    @lazilo => "Quiet! You've caused enough of a scene as it is! Meet me by the docks!",
    @zero =>
      "Softly now! The shadows 'round us may be listenin'. Meet me on the hill, by the gamblin' den."
  }
  @brush_off_ms 2_000
  @answer_ms 4_400
  @found_ms 9_300
  # NPCSay
  @say 20
  @patience 30_000

  # One zone for all: every test has a player of its own.
  setup_all do
    scripts = for {module, args} <- Registry.lookup(:map, 51), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 870_000 + System.unique_integer([:positive]),
        load_timeout: 120_000,
        scripts: [{:map, :all, Hand, nil} | scripts]
      )

    {:ok, zone: zone}
  end

  # The talks go by hand (`run/4`), but for the test that waits for them.
  setup %{zone: zone} = c do
    with %{id: id} <- script(zone, "BlackHoods") do
      if c[:own_time], do: release_timers(zone, id), else: hold_timers(zone, id, 0)
    end

    :ok
  end

  describe "asking around in the bar" do
    test "two ordinary patrons are not the agents", c do
      {id, guid} = player(c.zone)
      for creature <- [20_527, 20_555], do: ask(c.zone, guid, creature)

      assert progress(id) == [0, 2, 0, 0, 0, 0],
             "the wrong patrons counted: #{inspect(progress(id))}"
    end

    test "an ordinary patron answers, and only the wrong guesses count", c do
      {id, guid} = player(c.zone)

      # (20554 and 20555 at the counter; 20527 behind them)
      for {creature, n} <- Enum.with_index([20_527, 20_554, 20_555], 1) do
        patron = ask(c.zone, guid, creature)
        assert said(c.zone, guid) == [{guid, @phrase}], "asking #{creature}"
        assert [@brush_off_ms] = for({{:answer, ^guid, ^patron}, ms} <- timers(c.zone), do: ms)
        assert run(c.zone, guid, :answer, patron)
        assert [{^patron, line}] = said(c.zone, guid)
        assert line in @brush_offs
        assert progress(id) == [0, n, 0, 0, 0, 0], "after #{creature}: #{inspect(progress(id))}"
      end

      assert script_errors(c.zone) == []
    end

    test "one press is one phrase and one guess, whichever of its messages the client sends", c do
      {id, guid} = player(c.zone)
      patron = unit(c.zone, 20_527)
      Instance.player_moved(c.zone, guid, beside(patron), nil)
      Instance.entity_interact(c.zone, guid, patron.entity.guid)
      Instance.activate_unit(c.zone, guid, patron.entity.guid)
      Process.sleep(1_500)
      assert said(c.zone, guid) == [{guid, @phrase}]
      assert progress(id) == [0, 1, 0, 0, 0, 0], inspect(progress(id))
    end

    test "a patron is asked once: he stays, and a press on him later is no other question", c do
      {id, guid} = player(c.zone)
      patron = ask(c.zone, guid, 20_527)
      assert said(c.zone, guid) == [{guid, @phrase}]

      # He is marked as asked (his number in the hidden checklist), so the client sends the next presses as activations:
      # one while he has not answered, and one after it.
      Instance.activate_unit(c.zone, guid, patron)

      refute eventually(fn -> patron in Instance.hidden_units(c.zone, guid) end, 1_500),
             "the patron is gone for the player who asked"

      assert run(c.zone, guid, :answer, patron)
      assert [{^patron, line}] = said(c.zone, guid)
      assert line in @brush_offs
      Instance.activate_unit(c.zone, guid, patron)
      refute eventually(fn -> patron in Instance.hidden_units(c.zone, guid) end, 1_500)
      assert said(c.zone, guid) == []
      assert progress(id) == [0, 1, 0, 0, 0, 0], inspect(progress(id))
    end

    test "an agent answers, and counts at the end of the talk: one of the two and his own hidden step",
         c do
      for {agent, hidden} <- [{@lazilo, [1, 0]}, {@zero, [0, 1]}] do
        {id, guid} = player(c.zone)
        unit = ask(c.zone, guid, agent)
        assert said(c.zone, guid) == [{guid, @phrase}]
        assert progress(id) == [0, 0, 0, 0, 0, 0], "#{agent} counted as he was asked"

        assert Enum.sort(for({{_, ^guid, ^unit}, ms} <- timers(c.zone), do: ms)) == [
                 @answer_ms,
                 @found_ms
               ]

        assert run(c.zone, guid, :answer, unit)
        assert said(c.zone, guid) == [{unit, @answers[agent]}]
        assert progress(id) == [0, 0, 0, 0, 0, 0], "#{agent} counted as he answered"
        assert run(c.zone, guid, :found, unit)

        assert eventually(fn -> progress(id) == [1, 0, 0, 0 | hidden] end, @patience),
               inspect(progress(id))

        # (what the next one says would be heard twice)
        {:ok, _} = Instance.leave(c.zone, guid)
      end

      assert script_errors(c.zone) == []
    end

    test "both agents asked one right after the other both count", c do
      {id, guid} = player(c.zone)
      units = for agent <- @agents, do: ask(c.zone, guid, agent)
      assert said(c.zone, guid) == [{guid, @phrase}, {guid, @phrase}]
      for step <- [:answer, :found], unit <- units, do: assert(run(c.zone, guid, step, unit))

      assert eventually(fn -> progress(id) == [2, 0, 0, 0, 1, 1] end, @patience),
             inspect(progress(id))
    end

    test "an agent asked twice counts once, and the second press does not break off his talk",
         c do
      {id, guid} = player(c.zone)
      unit = ask(c.zone, guid, @lazilo)
      ask(c.zone, guid, @lazilo)
      run(c.zone, guid, :answer, unit)
      ask(c.zone, guid, @lazilo)
      assert said(c.zone, guid) == [{guid, @phrase}, {unit, @answers[@lazilo]}]
      assert length(for({{:found, ^guid, ^unit}, _} <- timers(c.zone), do: 1)) == 1

      run(c.zone, guid, :found, unit)

      assert eventually(fn -> progress(id) == [1, 0, 0, 0, 1, 0] end, @patience),
             inspect(progress(id))

      ask(c.zone, guid, @lazilo)
      assert said(c.zone, guid) == []
      refute run(c.zone, guid, :found, unit)
      assert progress(id) == [1, 0, 0, 0, 1, 0]
    end

    test "two players at one agent each have a talk and a count of their own", c do
      {one, first} = player(c.zone)
      {two, second} = player(c.zone)
      unit = ask(c.zone, first, @zero)
      ^unit = ask(c.zone, second, @zero)
      assert run(c.zone, first, :found, unit)

      assert eventually(fn -> progress(one) == [1, 0, 0, 0, 0, 1] end, @patience),
             inspect(progress(one))

      assert progress(two) == [0, 0, 0, 0, 0, 0]
      assert run(c.zone, second, :found, unit)

      assert eventually(fn -> progress(two) == [1, 0, 0, 0, 0, 1] end, @patience),
             inspect(progress(two))

      assert progress(one) == [1, 0, 0, 0, 0, 1]
    end

    test "who leaves the zone during the talk is not counted, and can ask again", c do
      {id, guid} = player(c.zone)
      unit = ask(c.zone, guid, @zero)
      patron = ask(c.zone, guid, 20_555)
      {:ok, _} = Instance.leave(c.zone, guid)
      # (the timers of both talks went with them)
      refute run(c.zone, guid, :answer, patron)
      refute run(c.zone, guid, :answer, unit)
      refute run(c.zone, guid, :found, unit)

      {^id, back} = player(c.zone, id: id)
      assert [0, _, 0, 0, 0, 0] = progress(id)
      said(c.zone, back)
      ^unit = ask(c.zone, back, @zero)
      assert said(c.zone, back) == [{back, @phrase}]
      assert run(c.zone, back, :found, unit)

      assert eventually(fn -> match?([1, _, 0, 0, 0, 1], progress(id)) end, @patience),
             inspect(progress(id))

      assert script_errors(c.zone) == []
    end

    test "who dies during the talk has found the agent all the same", c do
      {id, guid} = player(c.zone)
      unit = ask(c.zone, guid, @lazilo)
      trigger(c.zone, "Hand", :on_signal, [:do, [{:hurt, guid, 1_000_000, nil}]])
      assert eventually(fn -> state(c.zone).entities[guid].health == 0 end, @patience)
      assert run(c.zone, guid, :found, unit)

      assert eventually(fn -> progress(id) == [1, 0, 0, 0, 1, 0] end, @patience),
             inspect(progress(id))

      assert script_errors(c.zone) == []
    end

    test "a quest dropped during the talk counts nothing into the one taken anew", c do
      {id, guid} = player(c.zone)
      unit = ask(c.zone, guid, @zero)
      Instance.quest_abandon(c.zone, guid, @quest)
      assert eventually(fn -> quest(id)[:state] != @accepted end, @patience)
      assert {:ok, _} = Instance.quest_command(c.zone, guid, {:add, @quest})
      assert eventually(fn -> progress(id) == [0, 0, 0, 0, 0, 0] end, @patience)

      refute run(c.zone, guid, :found, unit)
      said(c.zone, guid)
      ^unit = ask(c.zone, guid, @zero)
      assert said(c.zone, guid) == [{guid, @phrase}], "the agent cannot be asked for the new one"
      assert progress(id) == [0, 0, 0, 0, 0, 0]
    end

    test "nobody says a word to a player who does not look for the agents", c do
      {_, without} = player(c.zone, quest: nil)
      {_, done} = player(c.zone, progress: [2, 3, 0, 0, 1, 1])
      {_, achieved} = player(c.zone, progress: [2, 500, 1, 1, 1, 1], state: @achieved)

      for guid <- [without, done, achieved], creature <- [20_527 | @agents] do
        press(c.zone, guid, creature)
        assert said(c.zone, guid) == [], "#{creature}"
      end
    end
  end

  describe "in its own time" do
    @tag :own_time
    test "both agents and both meetings end the quest", c do
      {id, guid} = player(c.zone)
      started = System.monotonic_time(:millisecond)
      for agent <- @agents, do: ask(c.zone, guid, agent)

      assert eventually(fn -> progress(id) == [2, 0, 0, 0, 1, 1] end, @patience),
             inspect(progress(id))

      assert System.monotonic_time(:millisecond) - started >= @found_ms

      texts = for {_, text} <- said(c.zone, guid), do: text
      assert Enum.sort(texts) == Enum.sort([@phrase, @phrase | Map.values(@answers)])

      # "Meet Agent Lazilo by the docks" (7460) and "Meet Agent Zero on the hill" (8846)
      trigger(c.zone, "Hand", :on_signal, [
        :do,
        [{:advance_objective, guid, 7460, 1}, {:advance_objective, guid, 8846, 1}]
      ])

      assert eventually(fn -> quest(id)[:state] == @achieved end, @patience), inspect(quest(id))
    end
  end

  describe "what the client offers" do
    test "\"Talk to\" on every patron and agent while they are looked for" do
      for creature <- @patrons ++ @agents do
        assert {:talk_to, @quest} in offers(creature, [0, 0, 0, 0, 0, 0]), "#{creature}"
      end

      # An agent who is found is not offered again, the others are.
      refute {:talk_to, @quest} in offers(@lazilo, [1, 3, 0, 0, 1, 0])

      for creature <- [@zero | @patrons],
          do: assert({:talk_to, @quest} in offers(creature, [1, 3, 0, 0, 1, 0]))
    end

    test "no patron and no agent is somebody to kill for it" do
      {:ok, info} = Info.get(@quest)
      found = Enum.find(info.objectives, &(&1.id == @found))

      for creature <- @patrons ++ @agents do
        refute ObjectiveRules.matches?(
                 found,
                 {:kill, creature},
                 Relations.target_groups(creature)
               )

        refute Faction.kill_target?(creature)
      end
    end
  end

  describe "a save from before" do
    test "two patrons counted as agents: the step is open again, for the agents not found" do
      # Both meetings done and the tracker empty; with Lazilo asked, too; and before the meetings. The agents are in the
      # bar until Lazilo is met by the docks (Creature2 `prerequisiteIdVisibility` 8901), so that meeting is open again.
      for {saved, now} <- [
            {[2, 2, 1, 1, 0, 0], [0, 2, 0, 1, 0, 0]},
            {[2, 1, 1, 1, 1, 0], [1, 1, 0, 1, 1, 0]},
            {[2, 2, 0, 0, 0, 0], [0, 2, 0, 0, 0, 0]},
            {[1, 1, 0, 0, 0, 0], [0, 1, 0, 0, 0, 0]}
          ] do
        assert loaded(@quest, saved) == now, inspect(saved)

        assert QuestLog.objective_active?(log(@quest, saved), @quest, 0),
               "the tracker is still empty: #{inspect(saved)}"

        assert {:talk_to, @quest} in offers(@zero, now)
      end
    end

    test "a save that can go on, or is over, stays as it is" do
      for progress <- [
            [0, 0, 0, 0, 0, 0],
            [1, 0, 0, 0, 1, 0],
            [1, 2, 0, 0, 0, 1],
            # (Zero asked and a patron counted: only the meetings are left)
            [2, 1, 0, 0, 0, 1],
            [2, 0, 1, 0, 1, 1]
          ],
          do: assert(loaded(@quest, progress) == progress)

      assert loaded(@quest, [2, 500, 1, 1, 1, 1], @achieved) == [2, 500, 1, 1, 1, 1]
      assert loaded(@quest, [2, 2, 1, 1, 0, 0], 3) == [2, 2, 1, 1, 0, 0]
    end

    test "another quest's save is not touched" do
      {:ok, info} = Info.get(@groomsmen)
      progress = [1 | List.duplicate(0, length(info.objectives) - 1)]
      assert loaded(@groomsmen, progress) == progress
    end

    test "the stuck player finds the agents, meets Lazilo and is done", %{zone: zone} do
      {id, guid} = player(zone, progress: [2, 2, 1, 1, 0, 0])
      units = for agent <- @agents, do: ask(zone, guid, agent)
      run(zone, guid, :found, hd(units))

      assert eventually(fn -> progress(id) == [1, 2, 0, 1, 1, 0] end, @patience),
             inspect(quest(id))

      run(zone, guid, :found, List.last(units))

      assert eventually(fn -> progress(id) == [2, 2, 0, 1, 1, 1] end, @patience),
             inspect(quest(id))

      trigger(zone, "Hand", :on_signal, [:do, [{:advance_objective, guid, 7460, 1}]])
      assert eventually(fn -> quest(id)[:state] == @achieved end, @patience), inspect(quest(id))
    end
  end

  # -- the bar -------------------------------------------------------------------------------------------------------

  defp player(zone, opts \\ []) do
    id = opts[:id] || 78_000 + System.unique_integer([:positive])

    unless opts[:id] do
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      if Keyword.get(opts, :quest, @quest),
        do:
          MemoryStore.save_quest(
            id,
            row(@quest, opts[:progress] || [0, 0, 0, 0, 0, 0], opts[:state] || @accepted)
          )
    end

    guid =
      enter(zone, connection(), id: id, position: @bar, character: [level: 23], health: 100_000)

    # (what they are sent as they come in)
    packets_so_far(zone, guid)
    {id, guid}
  end

  defp unit(zone, creature) do
    {x, _, z} = @bar

    zone
    |> creatures_of(creature, @bar, 80.0)
    |> Enum.min_by(fn %{entity: %{position: {ux, _, uz}}} ->
      :math.sqrt((ux - x) ** 2 + (uz - z) ** 2)
    end)
  end

  defp beside(%{entity: %{position: {x, y, z}}}), do: {x + 1.5, y, z}

  # The press of the client's "Talk to Bar Patron", on a unit it is shown: ClientEntityInteract. Returns the unit's guid.
  defp ask(zone, guid, creature) do
    %{entity: %{guid: unit}} = unit(zone, creature)

    refute Instance.unseen?(state(zone).player_info[guid], unit),
           "#{creature} is not there for the player"

    press(zone, guid, creature)
  end

  defp press(zone, guid, creature) do
    %{entity: %{guid: unit}} = target = unit(zone, creature)
    Instance.player_moved(zone, guid, beside(target), nil)
    Instance.entity_interact(zone, guid, unit)
    _ = Instance.info(zone)
    unit
  end

  # The timers the script asked for and has not run or cancelled: `[{name, ms}]`.
  defp timers(zone) do
    Enum.reduce(actions(zone), [], fn
      {_, {:timer, {step, _, _} = name, ms, _}}, open when step in [:answer, :found] ->
        open ++ [{name, ms}]

      {_, {:cancel_timer, name}}, open ->
        List.keydelete(open, name, 0)

      _, open ->
        open
    end)
  end

  # The next step of a player's talk with a unit, when it is due: false when none is.
  defp run(zone, guid, step, unit) do
    name = {step, guid, unit}
    asked = Enum.count(actions(zone), &match?({_, {:timer, ^name, _, _}}, &1))
    ran = Process.get({:ran, name}, 0)

    if List.keymember?(timers(zone), name, 0) and asked > ran do
      Process.put({:ran, name}, asked)

      data =
        Enum.find_value(
          Enum.reverse(actions(zone)),
          &(match?({_, {:timer, ^name, _, _}}, &1) and elem(elem(&1, 1), 3))
        )

      trigger(zone, "BlackHoods", :on_timer, [name, data])
      _ = Instance.info(zone)
      true
    else
      false
    end
  end

  # What was said in the player's hearing since the last look: `[{unit, text}]`.
  defp said(zone, guid) do
    for {:server_chat, data} <- packets_so_far(zone, guid),
        {@say, unit, text} <- [chat(data)],
        text == @phrase or text in @brush_offs or text in Map.values(@answers),
        do: {unit, text}
  end

  defp chat(data) do
    r = PacketReader.new(data)
    {:ok, channel, r} = PacketReader.read_bits(r, 14)
    {:ok, _, r} = PacketReader.read_bits(r, 64 + 3 + 14 + 64)
    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_bits(r, 3)
    {:ok, text, r} = PacketReader.read_wide_string(r)
    # (no formats, the cross-faction bit, the message id)
    {:ok, 0, r} = PacketReader.read_bits(r, 5 + 1 + 16)
    {:ok, unit, _} = PacketReader.read_bits(r, 32)
    {channel, unit, text}
  end

  defp offers(creature, progress),
    do: ClientActivation.dialog(creature, %{@quest => {@accepted, progress}})

  defp row(quest, progress, state),
    do: %{id: quest, state: state, flags: 2, objectives: progress, reset: nil}

  defp log(quest, progress, state \\ @accepted), do: QuestLog.new([row(quest, progress, state)])

  defp loaded(quest, progress, state \\ @accepted),
    do: log(quest, progress, state).quests[quest].objectives

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{}
  defp progress(id), do: quest(id)[:objectives]

  defp state({world, instance}),
    do: Instance.via_tuple(world, instance) |> GenServer.whereis() |> :sys.get_state()
end
