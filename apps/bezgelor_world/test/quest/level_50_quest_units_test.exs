defmodule BezgelorWorld.Quest.Level50QuestUnitsTest do
  @moduledoc """
  Quests of level 50 whose holders waited for a unit that stood nowhere, each played in its real zone:

    * Forging Ahead (10425, 10431; Arcterra): the Osun Thought Forge and the Caretaker who takes the quest,
    * Clues in the Ice (10029, 10421; Arcterra), the quest after it: the Holo-Scroll Terminals of the Grotto,
    * the daily Spirited Snowdrift Sprint (10449, 10446; Arcterra): its givers, the Iceblood Soulstone, the race's goal,
    * Defense of the Lightspire (9792; The Defile): Drusera's Portal there and back, the six rifts, the way to Drusera,
    * Guarding the Front (7463, 7467; Crimson Badlands): the Stolen Munitions in the Dreg camps.

  Before every press the client's own gates are asked (`BezgelorWorld.ClientGate`), so the rifts are sealed only as a
  player can seal them: in the two minutes after their ward has been defended.

  Each is taken from its giver too, and three are played across a new login. The quest after Clues in the Ice, A Scroll
  Too Far, is not offered: nothing counts its disguise (`Quest.UncountedSteps`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate, only: [assert_offered: 3, offer: 3, refute_offered: 3]

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Faction
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{ClientActivation, MemoryStore, ObjectiveRules}

  @moduletag timeout: 180_000

  @exile 167
  @dominion 166
  @achieved 2
  @completed 3

  setup do
    id = 82_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp zone(world, opts \\ []),
    do:
      start_zone(
        [world_id: world, instance_id: 910_000 + System.unique_integer([:positive])] ++ opts
      )

  defp hold(id, quest, objectives, state \\ 1),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp quest(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest]) || %{}
  defp counted(id, quest, index), do: Enum.at(quest(id, quest)[:objectives] || [], index)

  defp join(zone, id, at, faction \\ @exile, path \\ 0) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 50, faction_id: faction, active_path: path],
        health: 100_000_000
      )

    collect_packets(300)
    guid
  end

  # ClientActivateUnitCast of a unit the client offers, with yes to an interaction window.
  defp press(zone, guid, unit) do
    assert_offered(zone, guid, unit)
    collect_packets_for(50)
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)

    {:ok, creature} = BezgelorData.Store.get_creature_full(unit.entity.creature_id)

    spells =
      for i <- 0..3, id = Map.get(creature, :"spell4IdActivate0#{i}"), id not in [nil, 0], do: id

    answer(zone, guid, unit, spells, System.monotonic_time(:millisecond) + 3_000)
  end

  # The unit's own spell: in a ward's fight others cast as well. With two players in the zone each start is told to
  # both, so the copy of a cast that was answered may still come: each cast is answered once.
  defp answer(zone, guid, unit, spells, deadline) do
    receive do
      {:sent, :server_spell_start, data, _} ->
        {:ok, cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell, _} = PacketReader.read_bits(reader, 18)

        if spell in spells and new_cast?(cast_id) do
          Instance.client_side_interaction(zone, guid, cast_id, 3)
          Instance.client_side_interaction(zone, guid, cast_id, 1)
        else
          answer(zone, guid, unit, spells, deadline)
        end

      {:sent, :server_spell_confirm_cast, data, _} ->
        {:ok, _client_cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, cast_id, _} = PacketReader.read_uint32(reader)
        if not new_cast?(cast_id), do: answer(zone, guid, unit, spells, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        flunk("using #{unit.entity.creature_id} cast nothing")
    end
  end

  defp new_cast?(cast_id) do
    answered = Process.get(:answered_casts, [])
    Process.put(:answered_casts, [cast_id | answered])
    cast_id not in answered
  end

  defp beside({x, y, z}, metres \\ 2.0), do: {x + metres, y, z}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # The six wards of the Lightspire: {event, {step of 9792, its rift, what defends the ward}}. `:use`: every unit of the
  # kind is used, `:kill`: every one is killed, `:carry`: six of them are brought to the rift.
  @wards [
    {700, {0, 68_422, use: 68_231, kill: 68_237}},
    {703, {1, 68_318, kill: 68_395}},
    {701, {2, 68_260, kill: 68_251, kill: 68_254}},
    {702, {3, 68_283, carry: 68_282}},
    {699, {4, 68_429, use: 68_244, kill: 68_227}},
    {704, {5, 68_294, use: 68_299, kill: 68_298}}
  ]
  # WorldZone "Promenade of Light", where all six are
  @promenade_of_light 4427
  # "Logic Buff": the Coherence Fragment a player carries
  @essence 77_359

  defp lightspire(events) do
    zone(1061,
      public_events: Enum.map(events, &Definitions.get/1),
      scripts: [{:creature, [68_283], BezgelorWorld.Scripts.WeaverWard, nil}]
    )
  end

  defp join_ward(zone, id, event) do
    guid = join(zone, id, beside(Definitions.get(event).anchor, 8.0))
    Instance.zone_entered(zone, guid, @promenade_of_light)
    guid
  end

  defp units(zone, event, creature),
    do: creatures_of(zone, creature, Definitions.get(event).anchor, 100.0)

  # The rift can be used only once its ward has been defended, and not again when it is sealed.
  defp seal(zone, id, guid, event) do
    {_, {index, rift, steps}} = List.keyfind(@wards, event, 0)

    assert eventually(
             fn -> match?(%{^event => %{status: :active}}, public_events(zone)) end,
             5_000
           )

    refute Enum.any?(units(zone, event, rift), &(offer(zone, guid, &1) == :offered))

    for step <- steps, do: defend(zone, guid, event, rift, step)

    assert eventually(
             fn -> Enum.any?(units(zone, event, rift), &(offer(zone, guid, &1) == :offered)) end,
             8_000
           ),
           inspect(public_events(zone))

    [unit] = units(zone, event, rift)
    Instance.player_moved(zone, guid, beside(unit.entity.position), nil)
    press(zone, guid, unit)
    assert eventually(fn -> counted(id, 9792, index) == 1 end, 8_000), inspect(quest(id, 9792))
  end

  defp defend(zone, guid, event, _rift, {:use, creature}) do
    assert eventually(fn -> units(zone, event, creature) != [] end, 8_000)

    for unit <- units(zone, event, creature) do
      before = public_events(zone)[event].objectives
      Instance.player_moved(zone, guid, beside(unit.entity.position), nil)
      press(zone, guid, unit)

      assert eventually(fn -> public_events(zone)[event].objectives != before end, 8_000),
             "using #{creature} did not count: #{inspect(public_events(zone)[event])}"
    end
  end

  defp defend(zone, guid, event, _rift, {:kill, creature}) do
    assert eventually(fn -> units(zone, event, creature) != [] end, 8_000),
           "no #{creature}: #{inspect(public_events(zone)[event])}"

    for unit <- units(zone, event, creature),
        do: damage(zone, unit.entity.guid, guid, 100_000_000)
  end

  defp defend(zone, guid, event, rift, {:carry, creature}) do
    [at] = for unit <- units(zone, event, rift), do: unit.entity.position
    assert eventually(fn -> length(units(zone, event, creature)) >= 6 end, 8_000)

    for n <- 1..6 do
      [fragment, other | _] = units(zone, event, creature)
      Instance.player_moved(zone, guid, beside(fragment.entity.position), nil)
      press(zone, guid, fragment)

      assert eventually(fn -> carrying?(zone, guid) end, 8_000), "fragment #{n} was not taken"
      # one at a time
      refute_offered(zone, guid, other)

      Instance.player_moved(zone, guid, beside(at), nil)

      assert eventually(fn -> public_events(zone)[event].objectives[4533] == n end, 8_000),
             "fragment #{n} did not count: #{inspect(public_events(zone)[event])}"

      assert eventually(fn -> not carrying?(zone, guid) end, 3_000)
    end
  end

  defp carrying?(zone, guid) do
    {:ok, %{unit: unit}} = Instance.command_snapshot(zone, guid)
    @essence in unit.auras
  end

  describe "the offer" do
    # {quest, world, giver, where it stands, side, path (Guarding the Front is for path 1: Prerequisite 2968)}
    for {quest, world, giver, at, faction, path} <- [
          {10_425, 3335, 70_779, {-158.9, -895.4, -311.7}, @exile, 0},
          {10_431, 3335, 70_779, {-158.9, -895.4, -311.7}, @dominion, 0},
          {9792, 1061, 68_209, {3997.2, -936.3, -4376.4}, @exile, 0},
          {9792, 1061, 68_209, {3997.2, -936.3, -4376.4}, @dominion, 0},
          {7443, 2997, 36_498, {-22_028.0, -992.5, -28_152.0}, @exile, 0},
          {7463, 2997, 36_023, {-21_983.0, -970.5, -28_327.0}, @exile, 1},
          {7467, 2997, 36_022, {-22_487.0, -941.5, -27_820.0}, @dominion, 1}
        ] do
      test "#{quest} is taken from #{giver} (faction #{faction})", %{id: id} do
        zone = zone(unquote(world))
        at = unquote(Macro.escape(at))
        guid = join(zone, id, beside(at), unquote(faction), unquote(path))

        assert [giver | _] = creatures_of(zone, unquote(giver), at, 5.0)
        refute MapSet.member?(Instance.hidden_units(zone, guid), giver.entity.guid)
        assert {:new, unquote(quest)} in ClientActivation.dialog(unquote(giver), %{})

        Instance.quest_accept(zone, guid, unquote(quest))

        assert eventually(fn -> quest(id, unquote(quest))[:state] == 1 end, 5_000),
               inspect(quest(id, unquote(quest)))

        assert script_errors(zone) == []
      end
    end

    for {done, next, faction} <- [{10_029, 10_031, @exile}, {10_421, 10_422, @dominion}] do
      test "after #{done} the Caretaker does not hand out #{next}, which has no end here", %{
        id: id
      } do
        hold(id, unquote(done), [1, 4, 1], @completed)
        zone = zone(3335)
        guid = join(zone, id, beside({-158.9, -895.4, -311.7}), unquote(faction))

        refute {:new, unquote(next)} in ClientActivation.dialog(70_779, %{
                 unquote(done) => {@completed, [1, 4, 1]}
               })

        Instance.quest_accept(zone, guid, unquote(next))
        collect_packets_for(1_500)
        assert quest(id, unquote(next)) == %{}
      end
    end
  end

  describe "a ward's rift that was not sealed in its two minutes" do
    # The ward's own two minutes, over at once: its rift step began that long ago.
    defp two_minutes_pass({world, instance}, event, step) do
      :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
        update_in(state.public_events.events[event].objectives[step], fn o ->
          assert %{status: :active, def: %{failure_ms: 120_000}} = o
          %{o | activated_at: o.activated_at - 120_000}
        end)
      end)
    end

    test "can be sealed after the ward's next run", %{id: id} do
      {event, rift_step} = {703, 4560}
      hold(id, 9792, [1, 0, 1, 1, 1, 1])
      # (half an hour in the game, a second and a half here)
      rests = %{cooldown_ms: 1_500, untouched_cooldown_ms: 1_500}

      zone =
        zone(1061, public_events: [Map.merge(Definitions.get(event), rests)], scripts: [])

      guid = join_ward(zone, id, event)

      assert eventually(
               fn -> match?(%{^event => %{status: :active}}, public_events(zone)) end,
               5_000
             )

      {_, {_, rift, [step]}} = List.keyfind(@wards, event, 0)
      defend(zone, guid, event, rift, step)

      sealable? = fn ->
        Enum.any?(units(zone, event, rift), &(offer(zone, guid, &1) == :offered))
      end

      assert eventually(sealable?, 8_000)

      two_minutes_pass(zone, event, rift_step)

      assert eventually(
               fn -> not match?(%{^event => %{status: :active}}, public_events(zone)) end,
               8_000
             )

      refute sealable?.()
      assert quest(id, 9792).objectives == [1, 0, 1, 1, 1, 1]

      # The next run: the ward is defended once more, and its rift counts.
      seal(zone, id, guid, event)
      assert script_errors(zone) == []
    end
  end

  describe "a new login in the middle" do
    defp relog(zone, id, guid, at, faction \\ @exile) do
      {:ok, _} = Instance.leave(zone, guid)
      join(zone, id, at, faction)
    end

    test "a sealed rift stays sealed, and the next one counts", %{id: id} do
      hold(id, 9792, [0, 0, 0, 0, 0, 0])
      zone = lightspire([700, 703])
      guid = join_ward(zone, id, 700)
      seal(zone, id, guid, 700)
      assert quest(id, 9792).objectives == [1, 0, 0, 0, 0, 0]

      {:ok, _} = Instance.leave(zone, guid)
      guid = join_ward(zone, id, 703)
      assert quest(id, 9792).objectives == [1, 0, 0, 0, 0, 0]
      seal(zone, id, guid, 703)
      assert quest(id, 9792).objectives == [1, 1, 0, 0, 0, 0]
      assert script_errors(zone) == []
    end

    test "the munitions taken so far stay counted", %{id: id} do
      {at, radius} = {{-22_760.4, -941.2, -28_508.3}, 157.6}
      hold(id, 7463, [0, 0])
      zone = zone(2997)
      [first, second | _] = creatures_of(zone, 36_211, at, radius)
      guid = join(zone, id, beside(first.entity.position))
      :ok = lasting(zone, guid)
      take(zone, guid, id, 7463, first)
      taken = counted(id, 7463, 0)

      guid = relog(zone, id, guid, beside(second.entity.position))
      :ok = lasting(zone, guid)
      assert counted(id, 7463, 0) == taken
      take(zone, guid, id, 7463, second)
      assert script_errors(zone) == []
    end
  end

  describe "Forging Ahead (10425, 10431)" do
    # WorldLocation2 50194 and 50196
    @forge {70_834, {-136.3, -894.4, -206.4}}
    @caretaker {70_779, {-158.9, -895.4, -311.7}}

    for {quest, faction} <- [{10_425, @exile}, {10_431, @dominion}] do
      test "#{quest}: the Thought Forge stands on the step's marker and does both steps", %{
        id: id
      } do
        hold(id, unquote(quest), [0, 0])
        zone = zone(3335)
        {forge_id, at} = @forge
        guid = join(zone, id, beside(at), unquote(faction))

        assert [forge] = creatures_of(zone, forge_id, at, 1.0)
        press(zone, guid, forge)

        assert eventually(fn -> quest(id, unquote(quest))[:state] == @achieved end, 8_000),
               inspect(quest(id, unquote(quest)))

        assert script_errors(zone) == []
      end
    end

    test "the Caretaker who takes it stands at its receiver location and faces as it does" do
      {caretaker, at} = @caretaker
      assert [unit] = creatures_of(zone(3335), caretaker, at, 1.0)
      assert_in_delta elem(unit.entity.rotation, 0), -3.0916, 0.001
    end
  end

  describe "Clues in the Ice (10029, 10421)" do
    @terminal 70_846
    @last_terminal 73_020
    # WorldLocation2 51249, the last terminal's
    @last_at {-946.9, -848.4, 369.1}
    # before it in the wreckage, 1.7 m away: as near as a walk from the way in leads
    @last_from {-947.0, -848.4, 367.4}
    # WorldZone "Tower-Engineer's Grotto", the part with the terminals (inside 4780)
    @grotto 4913

    defp terminals(zone), do: creatures_of(zone, @terminal, {-980.0, -846.0, 480.0}, 100.0)

    defp read_terminals(zone, id, guid, quest, terminals, already) do
      for {terminal, n} <- Enum.with_index(terminals, already + 1) do
        Instance.player_moved(zone, guid, beside(terminal.entity.position), nil)
        press(zone, guid, terminal)
        assert eventually(fn -> counted(id, quest, 1) == n end, 8_000), inspect(quest(id, quest))
      end
    end

    for {quest, before, faction} <- [{10_029, 10_425, @exile}, {10_421, 10_431, @dominion}] do
      test "#{quest}: taken from the Caretaker, any four terminals, then the last one", %{id: id} do
        quest = unquote(quest)
        before = unquote(before)
        hold(id, before, [1, 1], @completed)
        zone = zone(3335)
        {caretaker, at} = @caretaker
        guid = join(zone, id, beside(at), unquote(faction))

        assert {:new, quest} in ClientActivation.dialog(caretaker, %{
                 before => {@completed, [1, 1]}
               })

        Instance.quest_accept(zone, guid, quest)

        assert eventually(fn -> quest(id, quest)[:state] == 1 end, 5_000),
               inspect(quest(id, quest))

        assert [first | _] = terminals = terminals(zone)
        assert length(terminals) == 6
        assert [last] = creatures_of(zone, @last_terminal, @last_at, 1.0)

        # The way there comes first.
        refute_offered(zone, guid, first)
        Instance.player_moved(zone, guid, beside(first.entity.position), nil)
        Instance.zone_entered(zone, guid, @grotto)
        assert eventually(fn -> counted(id, quest, 0) == 1 end, 5_000), inspect(quest(id, quest))

        for {terminal, n} <- terminals |> Enum.drop(2) |> Enum.with_index(1) do
          assert MapSet.member?(Instance.hidden_units(zone, guid), last.entity.guid)
          Instance.player_moved(zone, guid, beside(terminal.entity.position), nil)
          press(zone, guid, terminal)

          assert eventually(fn -> counted(id, quest, 1) == n end, 8_000),
                 inspect(quest(id, quest))

          # Each counts once.
          refute_offered(zone, guid, terminal)
        end

        refute_offered(zone, guid, first)
        assert eventually(fn -> offer(zone, guid, last) == :offered end, 5_000)
        Instance.player_moved(zone, guid, @last_from, nil)
        press(zone, guid, last)

        assert eventually(fn -> quest(id, quest)[:state] == @achieved end, 8_000),
               inspect(quest(id, quest))

        Instance.player_moved(zone, guid, beside(at), nil)
        Instance.quest_complete(zone, guid, quest, 0, false)

        assert eventually(fn -> quest(id, quest)[:state] == @completed end, 5_000),
               inspect(quest(id, quest))

        assert script_errors(zone) == []
      end

      test "#{quest}: the terminals read before a new login stay counted", %{id: id} do
        {quest, faction} = {unquote(quest), unquote(faction)}
        hold(id, quest, [1, 0, 0])
        zone = zone(3335)
        [one, two, three, four | _] = terminals(zone)
        guid = join(zone, id, beside(one.entity.position), faction)
        read_terminals(zone, id, guid, quest, [one, two], 0)

        guid = relog(zone, id, guid, beside(three.entity.position), faction)
        assert counted(id, quest, 1) == 2
        for terminal <- [one, two], do: refute_offered(zone, guid, terminal)

        read_terminals(zone, id, guid, quest, [three, four], 2)
        [last] = creatures_of(zone, @last_terminal, @last_at, 1.0)
        assert eventually(fn -> offer(zone, guid, last) == :offered end, 5_000)
        assert script_errors(zone) == []
      end
    end

    test "two players of the two sides read the same terminals, each for themselves", %{id: id} do
      other = id + 500_000
      MemoryStore.reset(other)
      on_exit(fn -> MemoryStore.reset(other) end)
      hold(id, 10_029, [1, 0, 0])
      hold(other, 10_421, [1, 0, 0])
      zone = zone(3335)
      [one, two, three, four | _] = terminals(zone)
      exile = join(zone, id, beside(one.entity.position), @exile)
      dominion = join(zone, other, beside(one.entity.position), @dominion)

      read_terminals(zone, id, exile, 10_029, [one, two, three, four], 0)
      assert counted(other, 10_421, 1) == 0

      [last] = creatures_of(zone, @last_terminal, @last_at, 1.0)
      assert eventually(fn -> offer(zone, exile, last) == :offered end, 5_000)
      assert MapSet.member?(Instance.hidden_units(zone, dominion), last.entity.guid)

      # The first player has used all four; they are there for the second at once.
      read_terminals(zone, other, dominion, 10_421, [one, two, three, four], 0)

      for {who, guid, quest} <- [{id, exile, 10_029}, {other, dominion, 10_421}] do
        Instance.player_moved(zone, guid, @last_from, nil)
        assert eventually(fn -> offer(zone, guid, last) == :offered end, 5_000)
        press(zone, guid, last)

        assert eventually(fn -> quest(who, quest)[:state] == @achieved end, 8_000),
               inspect(quest(who, quest))
      end

      assert script_errors(zone) == []
    end

    test "who has no quest for them is offered none of Arcterra's quest objects", %{id: id} do
      zone = zone(3335)
      guid = join(zone, id, beside({-979.7, -844.2, 426.8}))

      # Holo-Scroll Terminals, the scrolls of A Scroll Too Far, the Soulfrost Conduits, the Iceblood Barrow's urn and
      # tomb, the collection controls of Apparition Apprehension
      objects = [70_846, 73_020, 72_222, 72_226, 72_227, 72_228, 72_825, 72_817, 72_436, 72_765]
      units = Enum.flat_map(objects, &creatures_of(zone, &1, {-500.0, -1000.0, -300.0}, 3000.0))

      assert units |> Enum.map(& &1.entity.creature_id) |> Enum.uniq() |> Enum.sort() ==
               Enum.sort(objects)

      for unit <- units, do: refute_offered(zone, guid, unit)
    end

    test "the intakes of Apparition Apprehension do nothing for who has no quest", %{id: id} do
      # Nothing in their client rows closes them, and nothing in them can be used: no spell, no prompt.
      zone = zone(3335)
      guid = join(zone, id, beside({-57.9, -999.9, -1360.2}))

      for intake <- [72_438, 72_767] do
        assert [unit] = creatures_of(zone, intake, {-500.0, -1000.0, -300.0}, 3000.0)
        assert ObjectiveRules.inert_scenery?(intake)
        Instance.player_moved(zone, guid, beside(unit.entity.position), nil)
        collect_packets_for(100)
        # ClientActivateUnit, the plain key: with no spell there is no cast to ask for
        Instance.activate_unit(zone, guid, unit.entity.guid, :plain)
        refute_receive {:sent, :server_spell_start, _, _}, 500
      end

      assert MemoryStore.dump(id)[:quests] in [nil, %{}]
      assert script_errors(zone) == []
    end
  end

  describe "Spirited Snowdrift Sprint (10449, 10446)" do
    # The race Diabolic Drift Dash
    @race 1134
    # WorldLocation2 51149 and 51157
    @soulstone {72_373, {-415.9, -955.2, -590.5}}
    @goal {73_032, {-977.3, -915.6, -1380.7}}
    # WorldZone "Ruins of Milug"
    @milug 4770
    # {quest, side, giver, WorldLocation2 51146 (the Icebox) or 51143 (Ivory Hall)}
    @sprints [
      {10_449, @exile, 72_383, {-296.9, -904.2, -267.1}},
      {10_446, @dominion, 72_380, {-28.0, -903.8, -348.8}}
    ]

    defp racing?(zone, guid),
      do: is_map_key(activity(zone, {:player_challenges, guid}).challenges.active, @race)

    # Coming to the stone starts nothing: its use does.
    defp stand_at_soulstone(zone, id, faction) do
      {stone, at} = @soulstone
      guid = join(zone, id, beside(at), faction)
      Instance.zone_entered(zone, guid, @milug)
      assert [stone] = creatures_of(zone, stone, at, 1.0)
      assert eventually(fn -> offer(zone, guid, stone) == :offered end, 5_000)
      # longer than the zone's check for who walks up (once a second)
      collect_packets_for(2_500)
      refute racing?(zone, guid)
      {guid, stone}
    end

    # Using the stone starts the race.
    defp start_race(zone, id, faction) do
      {guid, stone} = stand_at_soulstone(zone, id, faction)
      press(zone, guid, stone)
      assert eventually(fn -> racing?(zone, guid) end, 8_000)
      guid
    end

    defp finish_race(zone, guid) do
      {goal, at} = @goal
      assert [_] = creatures_of(zone, goal, at, 1.0)
      Instance.player_moved(zone, guid, at, nil)
    end

    for {quest, faction, giver, at} <- @sprints do
      test "#{quest}: taken from #{giver}, the stone, the race, handed in by datachron", %{id: id} do
        {quest, giver, at} = {unquote(quest), unquote(giver), unquote(Macro.escape(at))}
        zone = zone(3335)
        guid = join(zone, id, beside(at), unquote(faction))
        assert [unit] = creatures_of(zone, giver, at, 1.0)
        refute MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid)
        assert ClientActivation.dialog(giver, %{}) == [{:new, quest}]

        Instance.quest_accept(zone, guid, quest)

        assert eventually(fn -> quest(id, quest)[:state] == 1 end, 5_000),
               inspect(quest(id, quest))

        {:ok, _} = Instance.leave(zone, guid)
        {guid, stone} = stand_at_soulstone(zone, id, unquote(faction))
        press(zone, guid, stone)
        assert eventually(fn -> counted(id, quest, 0) == 1 end, 8_000), inspect(quest(id, quest))
        assert eventually(fn -> racing?(zone, guid) end, 3_000)
        assert counted(id, quest, 1) == 0

        finish_race(zone, guid)

        assert eventually(fn -> quest(id, quest)[:state] == @achieved end, 8_000),
               inspect(quest(id, quest))

        Instance.quest_complete(zone, guid, quest, 0, true)

        assert eventually(fn -> quest(id, quest)[:state] == @completed end, 5_000),
               inspect(quest(id, quest))

        assert script_errors(zone) == []
      end

      test "#{quest}: #{giver} takes it in person", %{id: id} do
        {quest, at} = {unquote(quest), unquote(Macro.escape(at))}
        hold(id, quest, [0, 0])
        zone = zone(3335)
        guid = start_race(zone, id, unquote(faction))
        finish_race(zone, guid)

        assert eventually(fn -> quest(id, quest)[:state] == @achieved end, 8_000),
               inspect(quest(id, quest))

        Instance.player_moved(zone, guid, beside(at), nil)
        Instance.quest_complete(zone, guid, quest, 0, false)

        assert eventually(fn -> quest(id, quest)[:state] == @completed end, 5_000),
               inspect(quest(id, quest))

        assert script_errors(zone) == []
      end

      test "#{giver} comes back after a player of the other side has killed it", %{id: id} do
        {giver, at} = {unquote(giver), unquote(Macro.escape(at))}
        other = @exile + @dominion - unquote(faction)
        zone = zone(3335)
        guid = join(zone, id, beside(at), other)
        assert [unit] = creatures_of(zone, giver, at, 1.0)
        assert Faction.units_hostile?(%{type: :player, faction: other}, unit.entity)
        refute Faction.units_hostile?(%{type: :player, faction: unquote(faction)}, unit.entity)

        assert {:ok, :killed, _} = damage(zone, unit.entity.guid, guid, unit.entity.health)
        assert [%{respawn_timer: timer}] = creatures_of(zone, giver, at, 5.0)
        assert is_reference(timer)
      end
    end

    test "walking up to the stone starts no race", %{id: id} do
      {_stone, {x, y, z}} = @soulstone
      zone = zone(3335)
      guid = join(zone, id, {x + 60.0, y, z}, @exile)
      Instance.zone_entered(zone, guid, @milug)
      Instance.player_moved(zone, guid, {x + 5.0, y, z}, nil)
      # longer than the zone's check for who walks up (once a second)
      collect_packets_for(2_500)
      refute racing?(zone, guid)
    end

    test "while the race rests the stone counts its step and starts no race", %{id: id} do
      {quest, faction, giver, at} = hd(@sprints)
      zone = zone(3335)
      guid = start_race(zone, id, faction)
      finish_race(zone, guid)
      assert eventually(fn -> not racing?(zone, guid) end, 8_000)

      Instance.player_moved(zone, guid, beside(at), nil)
      assert [_] = creatures_of(zone, giver, at, 1.0)
      Instance.quest_accept(zone, guid, quest)
      assert eventually(fn -> quest(id, quest)[:state] == 1 end, 5_000), inspect(quest(id, quest))

      {stone, stone_at} = @soulstone
      Instance.player_moved(zone, guid, beside(stone_at), nil)
      assert [stone] = creatures_of(zone, stone, stone_at, 1.0)
      assert eventually(fn -> offer(zone, guid, stone) == :offered end, 5_000)
      press(zone, guid, stone)
      assert eventually(fn -> counted(id, quest, 0) == 1 end, 8_000), inspect(quest(id, quest))

      collect_packets_for(1_500)
      refute racing?(zone, guid)
      assert counted(id, quest, 1) == 0
      assert script_errors(zone) == []
    end

    test "who has no quest can use the stone for the race alone, once until it has rested", %{
      id: id
    } do
      zone = zone(3335)
      {guid, stone} = stand_at_soulstone(zone, id, @exile)
      press(zone, guid, stone)
      assert eventually(fn -> racing?(zone, guid) end, 8_000)
      refute_offered(zone, guid, stone)

      finish_race(zone, guid)
      assert eventually(fn -> not racing?(zone, guid) end, 8_000)
      refute_offered(zone, guid, stone)
      assert MemoryStore.dump(id)[:quests] in [nil, %{}]
      assert script_errors(zone) == []
    end
  end

  describe "Defense of the Lightspire (9792)" do
    # WorldLocation2 48939 (Exile) and 48940 (Dominion), beside Drusera
    @portals [{@exile, {3997.5, -936.3, -4369.6}}, {@dominion, {4125.1, -937.7, -4401.7}}]
    # WorldLocation2 49283, the Promenade of Light
    @promenade {2446.7, -869.0, -3182.5}

    for {faction, at} <- @portals do
      test "Drusera's Portal takes a player of faction #{faction} to the Lightspire", %{id: id} do
        hold(id, 9792, [0, 0, 0, 0, 0, 0])
        zone = zone(1061)
        guid = join(zone, id, beside(unquote(Macro.escape(at))), unquote(faction))

        assert [portal] = creatures_of(zone, 68_210, unquote(Macro.escape(at)), 1.0)
        press(zone, guid, portal)

        assert_receive {:teleport_to, %{world_id: 1061, position: landing}}, 8_000
        assert distance(landing, @promenade) < 2.0
      end
    end

    for {event, _} <- @wards do
      test "event #{event}: its ward is defended with what the client offers, and then its rift is sealed",
           %{id: id} do
        hold(id, 9792, [0, 0, 0, 0, 0, 0])
        zone = lightspire([unquote(event)])
        guid = join_ward(zone, id, unquote(event))
        seal(zone, id, guid, unquote(event))
        assert script_errors(zone) == []
      end
    end

    test "with all six sealed a portal leads to Drusera, who takes the quest, and one leads back",
         %{id: id} do
      portal_at = {2417.6, -869.0, -3187.5}
      hold(id, 9792, [1, 1, 1, 1, 1, 0])
      zone = zone(1061)
      guid = join(zone, id, beside(portal_at))
      assert [portal] = creatures_of(zone, 68_212, portal_at, 1.0)
      assert MapSet.member?(Instance.hidden_units(zone, guid), portal.entity.guid)

      done = id + 500_000
      MemoryStore.reset(done)
      on_exit(fn -> MemoryStore.reset(done) end)
      hold(done, 9792, [1, 1, 1, 1, 1, 1], @achieved)
      guid = join(zone, done, beside(portal_at))
      refute MapSet.member?(Instance.hidden_units(zone, guid), portal.entity.guid)
      press(zone, guid, portal)

      # WorldLocation2 47112
      assert_receive {:teleport_to, %{world_id: 1061, position: landing}}, 8_000
      assert distance(landing, {2922.6, -1417.5, -4445.4}) < 2.0

      # WorldLocation2 48942
      assert [_] = creatures_of(zone, 67_381, {2923.4, -1417.2, -4522.1}, 1.0)

      Instance.player_moved(zone, guid, landing, nil)
      assert [back] = creatures_of(zone, 68_241, landing, 5.0)
      press(zone, guid, back)

      # WorldLocation2 48936, the Exile's quest hub
      assert_receive {:teleport_to, %{world_id: 1061, position: hub}}, 8_000
      assert distance(hub, {4000.2, -936.6, -4372.4}) < 2.0
    end
  end

  describe "Guarding the Front (7463, 7467)" do
    # WorldLocation2 28484 and 28485: centre and radius
    @camps [{{-22_760.4, -941.2, -28_508.3}, 157.6}, {{-22_547.4, -950.3, -28_493.2}, 125.0}]

    test "both Dreg camps hold munitions, more in all than the twenty the step asks for" do
      zone = zone(2997)
      camps = for {at, radius} <- @camps, do: creatures_of(zone, 36_211, at, radius)
      assert Enum.all?(camps, &(length(&1) >= 10))
      assert camps |> List.flatten() |> Enum.uniq_by(& &1.entity.guid) |> length() >= 20
    end

    # The Dreg beside a crate attack, as they should: three at one crate can kill a player of 10,000 health before the
    # second is taken. The zone works a player's health out itself as they enter (`join/5`'s is not used), so these
    # tests set one that lasts. The camp stays as it is.
    @lasting 100_000_000

    defp lasting(zone, guid),
      do: Instance.update_entity(zone, guid, &%{&1 | health: @lasting, max_health: @lasting})

    # Takes the crate, which holds two to four. A player the camp has killed takes none, and the test says so.
    defp take(zone, guid, id, quest, crate) do
      had = counted(id, quest, 0)
      press(zone, guid, crate)
      counted? = eventually(fn -> counted(id, quest, 0) > had end, 8_000)
      {:ok, %{health: health}} = Instance.get_entity(zone, guid)
      assert health > 0, "the camp killed the player before the crate counted"
      assert counted?, inspect(quest(id, quest))
      assert (counted(id, quest, 0) - had) in 2..4
    end

    for {quest, faction} <- [{7463, @exile}, {7467, @dominion}] do
      test "#{quest}: each crate that is taken counts", %{id: id} do
        hold(id, unquote(quest), [0, 0])
        zone = zone(2997)
        {at, radius} = hd(@camps)
        [first, second | _] = creatures_of(zone, 36_211, at, radius)
        guid = join(zone, id, beside(first.entity.position), unquote(faction))
        :ok = lasting(zone, guid)

        take(zone, guid, id, unquote(quest), first)
        Instance.player_moved(zone, guid, beside(second.entity.position), nil)
        take(zone, guid, id, unquote(quest), second)

        assert script_errors(zone) == []
      end
    end
  end
end
