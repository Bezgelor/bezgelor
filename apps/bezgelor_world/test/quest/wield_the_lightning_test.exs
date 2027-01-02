defmodule BezgelorWorld.Quest.WieldTheLightningTest do
  @moduledoc """
  "Wield the Lightning" (Farside; Exile Quest2 6169, Dominion 6501; report 5075 in #923): six bombs go on the Power
  Drills 44567, then "Detonate the elect-bombs on Power Drills" (15591; "lit-bombs", 15616) had nothing to do it with.

  The step is an ActivateEntity with no `data` whose units are the drills again, and a drill is closed to the player once
  it has their bomb (Creature2 `prerequisiteIdAnimState` 19348, its own bit of the first step). What does the step is
  Spell4 43977 "Detonate" (QuestAdvanceObjective rows for step 1 of both quests, 2 s after the cast), the quest's
  ability on the tracker in a recording of the live game (2015):
  https://www.youtube.com/watch?v=vepsji3-5TI&t=1416.

  The same recording shows the bomb on the drill's arm (23:36) and, from the press on, the drill and its pod black with
  embers (23:43). The client has a unit for each, in no capture: the Elect-Bomb 54651 and the Drill Smolder 54665
  (`BezgelorWorld.Quest.RiggedDrills`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate, only: [assert_offered: 3, refute_offered: 3]

  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, QuestLog, StepUnits}
  alias BezgelorWorld.Spell.Unit

  @farside 1421
  @drill 44_567
  @detonate 43_977
  @bomb 54_651
  @smoulder 54_665
  @accepted 1
  @achieved 2
  @completed 3
  @mentioned 5

  # The middle of the six drills: all within 75 m.
  @base {3010.0, -656.5, -6108.0}
  @sides [
    %{quest: 6169, before: 6161, step: 15_591, faction: 167, race: 1},
    %{quest: 6501, before: 6493, step: 15_616, faction: 166, race: 5}
  ]

  describe "the quest in its zone" do
    setup :farside

    @tag timeout: 120_000
    test "both sides plant the six bombs, detonate them with the quest's ability and hand in by call",
         c do
      players = for side <- @sides, do: join(c.zone, side, :before)

      for p <- players do
        Instance.quest_accept(c.zone, p.guid, p.quest)
        assert eventually(fn -> state(p) == @accepted end, 5_000), inspect(quest(p))
      end

      for {drill, n} <- Enum.with_index(c.drills, 1) do
        for p <- players do
          beside(c.zone, p, drill)
          assert_offered(c.zone, p.guid, drill)
          assert buttons(c.zone, p) == [], "a button before the bombs are planted"
          Instance.activate_unit(c.zone, p.guid, drill.entity.guid, :cast, n)
        end

        for p <- players do
          assert eventually(fn -> objectives(p) == [n, 0] end, 6_000), inspect({n, quest(p)})
          refute_offered(c.zone, p.guid, drill)
        end
      end

      for p <- players do
        # Nothing is left to press, and the ability is there.
        for drill <- c.drills, do: refute_offered(c.zone, p.guid, drill)
        assert buttons(c.zone, p) == [{@detonate, p.step}]
      end

      # Each client was told once, with the sixth bomb.
      assert shortcuts(c.zone, players) == for(p <- players, do: {@detonate, 2, p.step, 1})

      for p <- players, do: detonate(c.zone, p)

      for p <- players do
        assert eventually(fn -> state(p) == @achieved end, 8_000), inspect(quest(p))
        assert objectives(p) == [6, 1]
        assert buttons(c.zone, p) == []
      end

      assert shortcuts(c.zone, players) == for(p <- players, do: {@detonate, 2, p.step, 0})

      for p <- players do
        Instance.quest_complete(c.zone, p.guid, p.quest, 0, true)
        assert eventually(fn -> state(p) == @completed end, 5_000), inspect(quest(p))
      end

      assert script_errors(c.zone) == []
    end

    test "the step is done two seconds after the two-second cast, from anywhere", c do
      # On the way out of Crescent Heights, 400 m from the drills: the spell has no range and asks for no place.
      p = join(c.zone, hd(@sides), [6, 0], {3410.0, -640.0, -6108.0})
      assert on_entry(c.zone, p) == [{@detonate, 2, p.step, 1}]
      pressed = System.monotonic_time(:millisecond)
      detonate(c.zone, p)
      assert eventually(fn -> objectives(p) == [6, 1] end, 8_000), inspect(quest(p))
      # (the recording: T at 23:40.6, the line goes at 23:45.0)
      assert_in_delta System.monotonic_time(:millisecond) - pressed, 4_000, 600
    end

    test "one player's press does nothing for another, and a press with a bomb missing does nothing",
         c do
      [side, _] = @sides
      p = join(c.zone, side, [6, 0])
      friend = join(c.zone, side, [6, 0])
      early = join(c.zone, side, [5, 0])
      assert buttons(c.zone, early) == []

      detonate(c.zone, early)
      detonate(c.zone, p)
      assert eventually(fn -> objectives(p) == [6, 1] end, 8_000), inspect(quest(p))
      assert objectives(friend) == [6, 0]
      assert objectives(early) == [5, 0]

      detonate(c.zone, friend)
      assert eventually(fn -> objectives(friend) == [6, 1] end, 8_000), inspect(quest(friend))
    end

    test "a player who signs out between the last bomb and the press has the ability when they are back",
         c do
      p = join(c.zone, hd(@sides), [5, 0])
      # (the save has five bombs and no record of which: any drill is the sixth)
      plant(c.zone, p, hd(c.drills), 6)
      assert buttons(c.zone, p) == [{@detonate, p.step}]
      Instance.leave(c.zone, p.guid)
      p = %{p | guid: come(c.zone, p)}
      assert on_entry(c.zone, p) == [{@detonate, 2, p.step, 1}]
      detonate(c.zone, p)
      assert eventually(fn -> state(p) == @achieved end, 8_000), inspect(quest(p))
    end

    test "given up and taken again, the quest starts with six drills to plant and no ability",
         c do
      p = join(c.zone, hd(@sides), [6, 0])
      assert buttons(c.zone, p) == [{@detonate, p.step}]
      Instance.quest_abandon(c.zone, p.guid, p.quest)
      assert eventually(fn -> shortcuts(c.zone, [p]) == [{@detonate, 2, p.step, 0}] end, 5_000)
      Instance.quest_accept(c.zone, p.guid, p.quest)
      assert eventually(fn -> state(p) == @accepted end, 5_000), inspect(quest(p))
      assert objectives(p) == [0, 0]
      assert buttons(c.zone, p) == []
      for drill <- c.drills, do: assert_offered(c.zone, p.guid, drill)
    end
  end

  describe "the bombs on the drills and the drills burnt" do
    setup :farside

    test "each drill has a bomb on its pod's arm and a smoulder on its own spot, both with its checklist index",
         c do
      drills = Map.new(c.drills, &{index(&1), &1.entity.position})
      assert drills |> Map.keys() |> Enum.sort() == Enum.to_list(0..5)

      smoulders = creatures_of(c.zone, @smoulder, @base, 90.0)
      assert Map.new(smoulders, &{index(&1), &1.entity.position}) == drills
      assert length(smoulders) == 6

      bombs = creatures_of(c.zone, @bomb, @base, 90.0)
      assert bombs |> Enum.map(&index/1) |> Enum.sort() == Enum.to_list(0..5)

      for bomb <- bombs do
        # The arm is 5.3 m from the middle of the pod, its top 6.5 m above the pod's foot: 1 to 3 m above the drill's spot.
        {x, y, z} = bomb.entity.position
        {dx, dy, dz} = drills[index(bomb)]
        assert_in_delta :math.sqrt((x - dx) ** 2 + (z - dz) ** 2), 5.8, 0.8, "bomb #{index(bomb)}"
        assert_in_delta y - dy, 2.0, 1.0, "bomb #{index(bomb)}"
      end
    end

    test "who planted a bomb sees it, and who pressed sees the drills burnt, and nobody else does",
         c do
      [exile, dominion] = @sides

      for side <- @sides do
        p = join(c.zone, side, [0, 0])
        friend = join(c.zone, side, [0, 0])

        others = [
          join(c.zone, exile, nil),
          join(c.zone, dominion, nil),
          join(c.zone, other(side), [0, 0])
        ]

        assert seen(c.zone, p) == %{bombs: [], burnt: []}

        for {drill, n} <- Enum.with_index(c.drills, 1) do
          plant(c.zone, p, drill, n)
          planted = c.drills |> Enum.take(n) |> Enum.map(&index/1) |> Enum.sort()

          assert eventually(fn -> seen(c.zone, p) == %{bombs: planted, burnt: []} end, 3_000),
                 inspect({n, seen(c.zone, p)})

          for o <- [friend | others], do: assert(seen(c.zone, o) == %{bombs: [], burnt: []})
        end

        # The friend's own press works with the other's bomb on the arm, and shows the friend that one alone.
        plant(c.zone, friend, hd(c.drills), 1)

        assert eventually(
                 fn -> seen(c.zone, friend) == %{bombs: [index(hd(c.drills))], burnt: []} end,
                 3_000
               )

        detonate(c.zone, p)
        assert eventually(fn -> state(p) == @achieved end, 8_000), inspect(quest(p))

        assert eventually(
                 fn -> seen(c.zone, p) == %{bombs: [], burnt: Enum.to_list(0..5)} end,
                 3_000
               )

        assert seen(c.zone, friend) == %{bombs: [index(hd(c.drills))], burnt: []}
        for o <- others, do: assert(seen(c.zone, o) == %{bombs: [], burnt: []})

        Instance.quest_complete(c.zone, p.guid, p.quest, 0, true)
        assert eventually(fn -> state(p) == @completed end, 5_000), inspect(quest(p))
        assert seen(c.zone, p) == %{bombs: [], burnt: Enum.to_list(0..5)}
      end
    end

    test "the client is sent the bomb as it is planted, and one who has done the quest the burnt drills alone",
         c do
      p = join(c.zone, hd(@sides), [0, 0])
      assert on_arrival(c.zone, p) == %{bombs: [], burnt: []}
      planted = %{bombs: [index(hd(c.drills))], burnt: []}
      plant(c.zone, p, hd(c.drills), 1)
      assert eventually(fn -> seen(c.zone, p) == planted end, 3_000)
      assert created(c.zone, p) == planted

      done = join(c.zone, hd(@sides), :done)
      assert on_arrival(c.zone, done) == %{bombs: [], burnt: Enum.to_list(0..5)}
      assert seen(c.zone, done) == %{bombs: [], burnt: Enum.to_list(0..5)}
    end

    test "given up, the quest leaves no bomb, and taken again it starts with none", c do
      p = join(c.zone, hd(@sides), [0, 0])

      for {drill, n} <- c.drills |> Enum.take(2) |> Enum.with_index(1),
          do: plant(c.zone, p, drill, n)

      assert eventually(fn -> length(seen(c.zone, p).bombs) == 2 end, 3_000)

      Instance.quest_abandon(c.zone, p.guid, p.quest)
      # A call brings the quest, so it stays in the log as Mentioned.
      assert eventually(fn -> state(p) == @mentioned end, 5_000), inspect(quest(p))
      assert eventually(fn -> seen(c.zone, p).bombs == [] end, 3_000), inspect(seen(c.zone, p))

      Instance.quest_accept(c.zone, p.guid, p.quest)
      assert eventually(fn -> state(p) == @accepted end, 5_000), inspect(quest(p))
      assert seen(c.zone, p) == %{bombs: [], burnt: []}
      plant(c.zone, p, hd(c.drills), 1)
      assert eventually(fn -> seen(c.zone, p).bombs == [index(hd(c.drills))] end, 3_000)
    end

    test "a press on a bomb or a smoulder in view does nothing, nobody can attack one, and no quest counts one",
         c do
      p = join(c.zone, hd(@sides), [0, 0])
      plant(c.zone, p, hd(c.drills), 1)
      assert eventually(fn -> seen(c.zone, p).bombs == [index(hd(c.drills))] end, 3_000)
      done = join(c.zone, hd(@sides), :done)
      units = fn -> Enum.flat_map([@bomb, @smoulder], &creatures_of(c.zone, &1, @base, 90.0)) end
      assert length(units.()) == 12

      for unit <- units.(), {who, n} <- [{p, 1}, {done, 2}] do
        refute unit |> Unit.from_creature() |> Unit.attackable?()
        beside(c.zone, who, unit)
        Instance.activate_unit(c.zone, who.guid, unit.entity.guid, :cast, n)
        damage(c.zone, unit.entity.guid, who.guid, 1_000_000)
      end

      # (the zone has taken them all by the time it answers this)
      assert length(units.()) == 12
      assert objectives(p) == [1, 0]
      assert objectives(done) == [6, 1]

      for %{quest: quest} <- @sides,
          {:ok, info} = Info.get(quest),
          o <- info.objectives,
          unit <- [@bomb, @smoulder] do
        refute StepUnits.names?(o, unit)
      end

      assert script_errors(c.zone) == []
    end
  end

  # Spell4VisualGroup 8823, the look of the detonation in the recording: flames 0.25 s after the cast bar ends, and by the
  # effects' own wait the lightning a second later.
  @blast [21_058, 21_059, 21_060, 21_061]

  describe "the detonation" do
    setup :farside

    test "all six drills blow up as the cast ends, before the step is done, for everybody near them",
         c do
      p = join(c.zone, hd(@sides), [6, 0])
      onlooker = join(c.zone, other(hd(@sides)), nil)
      # (176 m from the nearest drill: its client has the drill, and is out of the effects' 155 m)
      far = join(c.zone, hd(@sides), nil, {2780.0, -640.0, -6108.0})
      all = [p, onlooker, far]
      assert blasts(c.zone, all) == %{}

      pressed = System.monotonic_time(:millisecond)
      detonate(c.zone, p)
      first = await_packet(:server_cinematic_visual_effect_add, 6_000)
      assert_in_delta System.monotonic_time(:millisecond) - pressed, 2_250, 500
      assert objectives(p) == [6, 0]

      assert eventually(fn -> objectives(p) == [6, 1] end, 6_000), inspect(quest(p))
      seen = blasts(c.zone, all, [{:server_cinematic_visual_effect_add, first}])
      # Once for the player and once for the one beside them, who has no part in the quest.
      assert seen ==
               for(d <- c.drills, visual <- @blast, into: %{}, do: {{d.entity.guid, visual}, 2})

      assert script_errors(c.zone) == []
    end

    test "nothing blows up for a press that is refused or broken off", c do
      early = join(c.zone, hd(@sides), [5, 0])
      detonate(c.zone, early)

      p = join(c.zone, hd(@sides), [6, 0])
      detonate(c.zone, p)
      await_packet(:server_spell_start, 3_000)
      Instance.leave(c.zone, p.guid)
      # Longer than the cast and the wait together.
      Process.sleep(3_000)
      assert blasts(c.zone, [early]) == %{}
    end
  end

  describe "which steps the rule reaches" do
    test "the two steps, once the drills have their bombs and not before" do
      for side <- @sides do
        assert Abilities.wanted(log(side.quest, [5, 0])) == MapSet.new()
        assert Abilities.wanted(log(side.quest, [6, 0])) == MapSet.new([{@detonate, side.step}])
        assert Abilities.wanted(log(side.quest, [6, 1], @achieved)) == MapSet.new()
      end
    end

    # The client's tables have more ActivateEntity steps with no `data` that a spell's own row does and no item casts. Each
    # of those has a unit to press or come up to, or a place to go to, and their spell is no button: "holdout victory"
    # (7924, 7999), the dust devil's swoop (7652), what a talk casts (6619), the scans (5920).
    test "no other step of any quest has its ability from this rule" do
      reached =
        for %{id: quest} <- BezgelorData.Store.list(:quests),
            {:ok, info} <- [Info.get(quest)],
            {o, index} <- Enum.with_index(info.objectives),
            Abilities.units_used_up?(quest, o, index),
            do: {quest, o.id}

      assert Enum.sort(reached) == [{6169, 15_591}, {6501, 15_616}]

      for {quest, objectives} <- [
            {7924, [0]},
            {7999, [0]},
            {7652, [8, 0]},
            {6619, [1, 0]},
            {5920, [0, 0, 0]},
            {9686, [0]}
          ],
          do: assert(Abilities.wanted(log(quest, objectives)) == MapSet.new(), "quest #{quest}")
    end
  end

  # -- helpers ---------------------------------------------------------------------------

  defp farside(_context) do
    zone =
      start_zone(
        world_id: @farside,
        instance_id: 916_900 + System.unique_integer([:positive]),
        scripts: nil,
        load_timeout: 60_000
      )

    drills = creatures_of(zone, @drill, @base, 90.0)
    assert length(drills) == 6
    %{zone: zone, drills: drills}
  end

  # A player with the quest at `progress`, one who has done the quest before it (`:before`) or this one (`:done`), or one
  # without either (nil).
  defp join(zone, side, progress, at \\ @base) do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    if progress, do: MemoryStore.save_quest(id, done(side.before))

    case progress do
      :done -> MemoryStore.save_quest(id, %{entry(side.quest, [6, 1], @completed) | flags: 0})
      [_, _] -> MemoryStore.save_quest(id, entry(side.quest, progress))
      _ -> :ok
    end

    p = Map.merge(side, %{id: id, at: at})
    Map.put(p, :guid, come(zone, p))
  end

  defp come(zone, p) do
    enter(zone, connection(),
      id: p.id,
      position: p.at,
      health: 100_000_000,
      character: [level: 50, faction_id: p.faction, race: p.race]
    )
  end

  defp entry(quest, objectives, state \\ @accepted),
    do: %{id: quest, state: state, flags: 2, objectives: objectives, reset: nil}

  defp done(quest), do: %{entry(quest, [1], @completed) | flags: 0}

  defp log(quest, objectives, state \\ @accepted),
    do: QuestLog.new([entry(quest, objectives, state)])

  defp quest(p), do: get_in(MemoryStore.dump(p.id), [:quests, p.quest]) || %{}
  defp state(p), do: quest(p)[:state]
  defp objectives(p), do: quest(p)[:objectives]

  defp beside(zone, p, drill) do
    {x, y, z} = drill.entity.position
    Instance.player_moved(zone, p.guid, {x + 2.5, y, z}, nil)
  end

  defp other(side), do: Enum.find(@sides, &(&1 != side))

  # The player's bomb goes on `drill`, the `n`th of them.
  defp plant(zone, p, drill, n) do
    beside(zone, p, drill)
    assert_offered(zone, p.guid, drill)
    Instance.activate_unit(zone, p.guid, drill.entity.guid, :cast, n)
    assert eventually(fn -> objectives(p) == [n, 0] end, 6_000), inspect({n, quest(p)})
  end

  defp index(unit), do: unit.spawn_def.quest_checklist_idx

  # The drills' indices whose bomb, and whose smoulder, the zone shows the player.
  defp seen(zone, p) do
    hidden = Instance.hidden_units(zone, p.guid)
    drill_indices(zone, &(&1.entity.guid not in hidden))
  end

  # The same of the units the player's client is sent: since the test last looked, and as it enters the world.
  defp created(zone, p), do: zone |> packets_so_far(p.guid) |> read_created(zone)

  defp on_arrival({world, instance} = zone, p) do
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    {packets, _session} = CreatureView.enter_world(%{entity_guid: p.guid}, pid, p.at)
    read_created(packets, zone)
  end

  defp read_created(packets, zone) do
    guids = for {:server_entity_create, <<guid::little-32, _::binary>>} <- packets, do: guid
    drill_indices(zone, &(&1.entity.guid in guids))
  end

  defp drill_indices(zone, shown?) do
    of = fn unit ->
      for(u <- creatures_of(zone, unit, @base, 90.0), shown?.(u), do: index(u)) |> Enum.sort()
    end

    %{bombs: of.(@bomb), burnt: of.(@smoulder)}
  end

  # What the zone holds to be on the player's tracker.
  defp buttons(zone, p) do
    {:ok, %{unit: player}} = Instance.command_snapshot(zone, p.guid)
    player.quests |> Abilities.wanted() |> Enum.sort()
  end

  defp detonate(zone, p) do
    Instance.cast_objective_ability(zone, p.guid, %{
      spell4_id: @detonate,
      target_id: 0,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  # The visual effects the players' clients were sent since the test last looked, `{{drill, effect}, how often}`, with
  # `read`, which the test has taken already.
  defp blasts(zone, players, read \\ []) do
    packets = read ++ Enum.flat_map(players, &packets_so_far(zone, &1.guid))

    Enum.frequencies(
      for {:server_cinematic_visual_effect_add, data} <- packets do
        r = PacketReader.new(data)
        {:ok, 0, r} = PacketReader.read_bits(r, 32)
        {:ok, _unique, r} = PacketReader.read_bits(r, 32)
        {:ok, visual, r} = PacketReader.read_bits(r, 17)
        {:ok, unit, _} = PacketReader.read_bits(r, 32)
        {unit, visual}
      end
    )
  end

  # The ServerQuestSpellShortcuts the players' clients were sent since the test last looked, as `{spell, reason (2: on the
  # objective), objective, 1 added or 0 taken}`, and those a client gets as it enters the world.
  defp shortcuts(zone, players),
    do: players |> Enum.flat_map(&packets_so_far(zone, &1.guid)) |> read_shortcuts()

  defp on_entry(zone, p) do
    {:ok, %{unit: player}} = Instance.command_snapshot(zone, p.guid)
    player.quests |> Abilities.entry_packets() |> read_shortcuts()
  end

  defp read_shortcuts(packets) do
    for {:server_quest_spell_shortcut, data} <- packets do
      {:ok, spell, r} = PacketReader.read_bits(PacketReader.new(data), 18)
      {:ok, reason, r} = PacketReader.read_bits(r, 3)
      {:ok, source, r} = PacketReader.read_bits(r, 32)
      {:ok, add, _} = PacketReader.read_bits(r, 1)
      {spell, reason, source, add}
    end
    |> Enum.sort()
  end
end
