defmodule BezgelorWorld.Quest.EightLeggedHeelTurnTest do
  @moduledoc """
  "An Eight-Legged Heel-Turn" (9188 and 9191, The Defile, GitHub #3060): Syra and the cocoon stand in the inner hall of the
  Queen's Den, and who the player frees appears for them, takes the quest in and leaves
  (`BezgelorWorld.Scripts.EightLeggedHeelTurn`).
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 180_000

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @syra 54_977
  @hall {5089.0, -830.4, -3797.0}
  @sides [
    %{
      quest: 9188,
      faction: 167,
      race: 1,
      cocoon: 56_364,
      freed: 56_244,
      runner: 56_737,
      line: 536_689,
      at: {5077.6, -831.3, -3796.4}
    },
    %{
      quest: 9191,
      faction: 166,
      race: 5,
      cocoon: 56_175,
      freed: 56_098,
      runner: 56_736,
      line: 536_683,
      at: {5105.0, -831.9, -3803.2}
    }
  ]

  # How long a test waits for what has to come (ms). Only one that fails waits that long.
  @patience 30_000

  # One zone for the module: world 1061 takes a while to load. Each test has a player of its own.
  setup_all do
    map = for {module, args} <- Registry.lookup(:map, 1061), do: {:map, :all, module, args}

    syra =
      for {module, args} <- Registry.lookup(:creature, @syra),
          do: {:creature, [@syra], module, args}

    {:ok,
     zone:
       start_zone(
         world_id: 1061,
         instance_id: 890_000 + System.unique_integer([:positive]),
         scripts: map ++ syra,
         load_timeout: 120_000
       )}
  end

  test "a Direweb Weaver stands with each pair of Chittering Direwebs on the way to Syra", %{
    zone: zone
  } do
    for at <- [{5043.0, -830.0, -3920.0}, {5100.0, -830.7, -3864.0}] do
      group = for u <- Instance.creatures_in_range(zone, at, 15.0), do: u.spawn_def.creature_id
      assert Enum.count(group, &(&1 == 54_937)) == 2
      assert Enum.count(group, &(&1 == 54_938)) == 1
    end
  end

  test "Syra stands in the inner hall, and is given none of the lines the client says for her", %{
    zone: zone
  } do
    c = %{zone: zone, id: 91_000 + 10 * System.unique_integer([:positive]), side: hd(@sides)}
    guid = come(c)
    assert [syra] = of(c, @syra)
    assert distance(syra.spawn_position, {5089.6, -830.3, -3792.7}) < 0.5

    Instance.creature_enter_combat(zone, syra.entity.guid, guid)
    Process.sleep(500)
    Instance.damage_creature(zone, syra.entity.guid, guid, 100_000_000)
    assert eventually(fn -> not Enum.any?(of(c, @syra), &(&1.entity.health > 0)) end, @patience)
    Process.sleep(500)

    # (Creature2ActionText 946: as the fight starts, as she dies)
    hers = [536_652, 615_343, 615_344, 615_349, 615_350, 615_351]
    assert for({_, {:say, _, {_, text}}} <- actions(zone), text in hers, do: text) == []
  end

  # The four balls above the first, from the lowest to the one in the den's mouth (captured spawns).
  @way_up [
    {4935.1, -936.7, -4019.3},
    {4946.0, -891.3, -3964.7},
    {5006.6, -879.2, -3998.0},
    {5028.7, -830.2, -3938.6}
  ]

  test "the Sticky Ball swings the player from ball to ball up to the den's mouth, each time it is used",
       %{zone: zone} do
    side = hd(@sides)
    c = %{zone: zone, id: 91_000 + 10 * System.unique_integer([:positive]), side: side}
    on_exit(fn -> MemoryStore.reset(c.id) end)

    MemoryStore.save_quest(c.id, %{
      id: side.quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0],
      checklist: %{},
      reset: nil
    })

    below = {4911.0, -969.6, -4012.0}
    guid = come(%{c | side: %{side | at: below}})

    [ball] =
      for u <- Instance.creatures_in_range(zone, below, 15.0),
          u.entity.creature_id == 56_171,
          do: u.entity.guid

    # "No" to the ball's question leaves the player where they are.
    use_ball(zone, guid, ball, 0)
    Process.sleep(800)
    assert distance(Instance.player_position(zone, guid), below) < 0.1

    for _use <- 1..2 do
      Instance.player_relocated(zone, guid, below, nil)
      use_ball(zone, guid, ball, 1)

      for at <- @way_up do
        assert eventually(
                 fn -> distance(Instance.player_position(zone, guid), at) < 2.0 end,
                 @patience
               )
      end

      # The step has counted the use, and the ball is still there for the way back up.
      assert %{objectives: [1, 0, 0]} = Enum.find(MemoryStore.load(c.id), &(&1.id == side.quest))
      refute ball in Instance.hidden_units(zone, guid)
    end

    # From one throw to the next.
    for n <- 1..4, do: assert_action(zone, {:timer, {:sling, ^guid}, 2_000, ^n})
  end

  for side <- @sides do
    describe "quest #{side.quest}" do
      setup %{zone: zone} do
        side = unquote(Macro.escape(side))
        id = 91_000 + 10 * System.unique_integer([:positive])
        MemoryStore.reset(id)
        on_exit(fn -> MemoryStore.reset(id) end)
        # Syra is dead, the cocoon is still shut.
        MemoryStore.save_quest(id, %{
          id: side.quest,
          state: 1,
          flags: 2,
          objectives: [1, 1, 0],
          checklist: %{},
          reset: nil
        })

        c = %{id: id, zone: zone, side: side, client: connection()}
        {:ok, Map.put(c, :guid, come(c))}
      end

      test "the cocoon stands in the hall, and nobody is free before it is opened", c do
        assert [cocoon] = of(c, c.side.cocoon)
        assert distance(cocoon.entity.position, c.side.at) < 0.2
        assert mine(c, c.side.freed) == []
        # (Other tests' players may still have theirs: the zone is shared.)
        assert Enum.all?(of(c, c.side.freed), & &1.spawn_def[:only_for])
      end

      test "who is freed appears for the player alone, and a runner leaves after the hand-in",
           c do
        free(c)
        assert eventually(fn -> mine(c, c.side.freed) != [] end, @patience)
        [freed] = mine(c, c.side.freed)
        assert distance(freed.entity.position, c.side.at) < 0.5

        Instance.quest_complete(c.zone, c.guid, c.side.quest, 0, false)
        assert eventually(fn -> mine(c, c.side.runner) != [] end, @patience)
        assert state(c) == 3
        assert mine(c, c.side.freed) == []
        line = c.side.line
        player = c.guid

        assert_action(
          c.zone,
          {:say, {:spawned, {:runner, ^player, _}}, {:line, ^line}},
          @patience
        )

        assert eventually(
                 fn ->
                   Enum.any?(
                     mine(c, c.side.runner),
                     &(distance(&1.entity.position, c.side.at) > 20)
                   )
                 end,
                 @patience
               )

        assert eventually(fn -> mine(c, c.side.runner) == [] end, 60_000)
        assert script_errors(c.zone) == []
      end

      test "the cocoon stays out of the player's view once it is opened", c do
        [cocoon] = of(c, c.side.cocoon)
        hidden? = fn -> cocoon.entity.guid in Instance.hidden_units(c.zone, c.guid) end
        refute hidden?.()
        free(c)
        assert eventually(hidden?, @patience)

        Instance.leave(c.zone, c.guid)
        come(c)
        assert hidden?.()
        assert eventually(fn -> mine(c, c.side.freed) != [] end, @patience)

        Instance.quest_complete(c.zone, c.guid, c.side.quest, 0, false)
        assert eventually(fn -> state(c) == 3 end, @patience)
        assert eventually(fn -> mine(c, c.side.runner) != [] end, @patience)
        assert hidden?.()
      end

      test "the cocoon stays in view while it bursts", c do
        [%{entity: %{guid: cocoon}}] = of(c, c.side.cocoon)
        CreatureViewers.add(cocoon, c.client)
        free(c)

        # Who was in it is there at once, beside the burst; the cocoon goes when the spell's visual, 1000 ms, is over.
        assert [_one] = mine(c, c.side.freed)
        assert c.client in CreatureViewers.viewers(cocoon)

        assert_receive {:sent, :server_entity_destroy, <<^cocoon::little-32, _::binary>>, :ok},
                       @patience
      end

      test "a player who comes back finds them there, once", c do
        free(c)
        assert eventually(fn -> mine(c, c.side.freed) != [] end, @patience)
        Instance.leave(c.zone, c.guid)
        assert eventually(fn -> mine(c, c.side.freed) == [] end, @patience)
        come(c)
        assert eventually(fn -> mine(c, c.side.freed) != [] end, @patience)

        # The timer once more while they stand there, as when the last step is done just before a return.
        %{name: name} = Enum.find(script_list(c.zone), &(&1.name =~ ~r/EightLeggedHeelTurn$/))
        trigger(c.zone, name, :on_timer, [{:appear, c.guid, c.side.quest}, nil])
        assert [_one] = mine(c, c.side.freed)
      end

      test "a player of the other faction beside them starts no fight", c do
        free(c)
        assert eventually(fn -> mine(c, c.side.freed) != [] end, @patience)
        other = %{c | id: c.id + 1}
        on_exit(fn -> MemoryStore.reset(other.id) end)
        come(other, if(c.side.faction == 167, do: 166, else: 167))
        # (creatures look about every 250 ms)
        Process.sleep(1_500)
        [freed] = mine(c, c.side.freed)
        assert freed.ai.state == :idle
        assert distance(freed.entity.position, c.side.at) < 0.5
        assert %{untargetable: true, passive: true} = freed.script_flags
      end

      test "dropping the quest takes them away", c do
        free(c)
        assert eventually(fn -> mine(c, c.side.freed) != [] end, @patience)
        Instance.quest_abandon(c.zone, c.guid, c.side.quest)
        assert eventually(fn -> mine(c, c.side.freed) == [] end, @patience)
      end
    end
  end

  # At the cocoon, outside the 12 m in which Syra notices a player: the zone is shared.
  defp come(%{side: side} = c, faction \\ nil) do
    enter(c.zone, c[:client] || connection(),
      id: c.id,
      position: side.at,
      character: [level: 50, faction_id: faction || side.faction, race: side.race],
      health: 5_000_000
    )
  end

  # A press on the ball, and the answer to the question its spell asks (CSIResponse: 1 yes, 0 no).
  defp use_ball(zone, guid, ball, answer) do
    forget_starts()
    Instance.activate_unit(zone, guid, ball)

    assert_receive {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, :ok}, @patience

    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, answer)
  end

  # The casts of an earlier use.
  defp forget_starts do
    receive do
      {:sent, :server_spell_start, _, _} -> forget_starts()
    after
      0 -> :ok
    end
  end

  defp free(c) do
    [cocoon] = of(c, c.side.cocoon)
    Instance.activate_unit(c.zone, c.guid, cocoon.entity.guid)
    assert eventually(fn -> state(c) == 2 end, @patience), "the quest is not achieved"
  end

  defp of(c, creature_id),
    do:
      c.zone
      |> Instance.creatures_in_range(@hall, 200.0)
      |> Enum.filter(&(&1.entity.creature_id == creature_id))

  # The units spawned for the test's own player: the tests share the zone.
  defp mine(c, creature_id),
    do: c |> of(creature_id) |> Enum.filter(&(&1.spawn_def[:only_for] == c.guid))

  defp state(c), do: Enum.find_value(MemoryStore.load(c.id), &(&1.id == c.side.quest && &1.state))

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
