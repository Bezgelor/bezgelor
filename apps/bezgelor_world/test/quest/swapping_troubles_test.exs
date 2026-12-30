defmodule BezgelorWorld.Quest.SwappingTroublesTest do
  @moduledoc """
  "Swapping Troubles" (7003, Exile, Celestion's Tanglemore Den; GitHub #1438): the eggs on the Cargo Lifter, which had
  none, and the egg a player places in a Burgaska Nest, which nobody saw. Recordings of the released game show both, and
  the Burgaska Baby that comes out of the egg (`BezgelorWorld.Scripts.BurgaskaNests`).
  """
  use BezgelorWorld.ScriptCase, async: false

  # The first load of world 51 on a loaded machine (`load_timeout`).
  @moduletag timeout: 300_000

  import BezgelorWorld.CombatCase, only: [zone_state: 1]

  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.{ClientGate, CreatureViewers}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.Loot

  @quest 7003
  # The two quests before it: Trader Lukadat, his lifter and its eggs are there once both are done (prerequisite 23601).
  @before [6999, 7000]
  @accepted 1
  @achieved 2
  @completed 3

  @lifter 33_699
  @lifter_at {2103.195, -868.228, -1391.069}
  @load 48_568

  @nest 33_159
  @egg 33_168
  @baby 32_991
  # The nests lie within 30 m of here.
  @den {2171.0, -869.5, -1155.5}

  # From the count to the breaking of the egg: 6.1 s and 6.0 s in the recording.
  @hatching 5_000..7_500
  # The recording has a baby in view 15 s after it came out.
  @seen_ms 15_000

  setup do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 868_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts:
          for(
            {module, args} <- Registry.lookup(:map, 51),
            inspect(module) =~ "BurgaskaNests",
            do: {:map, 51, module, args}
          )
      )

    {:ok, id: player(), zone: zone}
  end

  describe "the Cargo Lifter" do
    test "carries six eggs until the player has picked them up", %{id: id, zone: zone} do
      for quest <- @before, do: save(id, quest, @completed, [1])
      guid = arrive(zone, id, beside(@lifter_at))
      load = for unit <- creatures_of(zone, @load, @lifter_at, 3.0), do: unit.entity.guid
      assert length(load) == 6, "#{length(load)} eggs on the lifter"
      # Before the quest is taken, as in the recording.
      assert shown(zone, guid, load) == load

      Instance.quest_command(zone, guid, {:add, @quest})
      assert eventually(fn -> state(id) == @accepted end, 3_000)
      assert shown(zone, guid, load) == load

      [lifter] = creatures_of(zone, @lifter, @lifter_at, 3.0)
      use_unit(zone, guid, lifter)
      assert eventually(fn -> progress(id) == [1, 0] end, 5_000)

      assert eventually(fn -> shown(zone, guid, load) == [] end, 1_000),
             "the eggs stay on the lifter"

      # The lifter itself stays, empty, and the client no longer offers it.
      Process.sleep(500)

      assert shown(zone, guid, [lifter.entity.guid]) == [lifter.entity.guid],
             "the lifter goes with its eggs"

      ClientGate.refute_offered(zone, guid, lifter)

      # Another player's eggs are still there.
      other = player()
      for quest <- @before, do: save(other, quest, @completed, [1])
      second = arrive(zone, other, beside(@lifter_at))
      assert shown(zone, second, load) == load
    end

    test "has none for who has not come that far or is done", %{id: id, zone: zone} do
      load = for unit <- creatures_of(zone, @load, @lifter_at, 3.0), do: unit.entity.guid
      assert length(load) == 6
      save(id, 7000, @completed, [1])
      assert shown(zone, arrive(zone, id, beside(@lifter_at)), load) == []

      done = player()
      for quest <- @before, do: save(done, quest, @completed, [1])
      save(done, @quest, @completed, [1, 5])
      assert shown(zone, arrive(zone, done, beside(@lifter_at)), load) == []
    end

    test "its eggs lie on it, not under it or beside it", %{zone: zone} do
      {x, y, z} = @lifter_at
      load = creatures_of(zone, @load, @lifter_at, 3.0)
      assert length(load) == 6

      for %{entity: %{position: {ex, ey, ez}}, spawn_def: spawn_def} <- load do
        assert :math.sqrt((ex - x) ** 2 + (ez - z) ** 2) < 1.8
        # The client would lower them onto the ground.
        assert ey > y and spawn_def[:keep_height]
      end
    end
  end

  describe "a Burgaska Nest" do
    test "has the player's egg in it, the egg breaks, and a baby comes out of it", %{
      id: id,
      zone: zone
    } do
      guid = carrying(zone, id, 0)
      nest = nest(zone, 0)
      place(zone, guid, id, nest, 1)
      counted = now()

      egg = await(zone, @egg, nest, guid)
      assert now() - counted < 1_000, "the egg is in the nest with the count"
      assert egg.entity.position == nest.entity.position
      assert babies(zone) == []

      assert eventually(fn -> dead?(zone, egg) end, 9_000), "the egg stays whole"
      assert (now() - counted) in @hatching
      baby = await(zone, @baby, nest, guid)
      assert distance(baby.entity.position, nest.entity.position) < 0.5

      # The shell goes, the baby stays.
      assert eventually(fn -> eggs(zone) == [] end, 4_000)
      assert [_] = babies(zone)
      # It gives nothing, and the step counts one.
      assert zone |> zone_state() |> Loot.list() |> Map.fetch!(:drops) == []
      assert progress(id) == [1, 1]
      assert script_errors(zone) == []
    end

    test "takes no second egg of the same player", %{id: id, zone: zone} do
      guid = carrying(zone, id, 0)
      nest = nest(zone, 0)
      ClientGate.assert_offered(zone, guid, nest)
      place(zone, guid, id, nest, 1)
      ClientGate.refute_offered(zone, guid, nest)

      # A press the client does not offer.
      Instance.activate_unit(zone, guid, nest.entity.guid)
      Process.sleep(3_000)
      assert progress(id) == [1, 1]
      assert length(eggs(zone)) == 1

      # Also not with the baby out.
      assert eventually(fn -> babies(zone) != [] end, 9_000)
      Instance.activate_unit(zone, guid, nest.entity.guid)
      Process.sleep(3_000)
      assert progress(id) == [1, 1]
      assert length(babies(zone)) == 1
      assert eventually(fn -> eggs(zone) == [] end, 2_000)
    end

    test "has an egg for each of two players, seen by its own alone", %{id: id, zone: zone} do
      other = player()
      first = carrying(zone, id, 0)
      listener = spawn_link(fn -> ignore() end)
      second = carrying(zone, other, 0, listener)
      nest = nest(zone, 0)

      place(zone, first, id, nest, 1)
      egg = await(zone, @egg, nest, first)
      refute listener in CreatureViewers.viewers(egg.entity.guid)
      # The nest is still the other's to use.
      ClientGate.assert_offered(zone, second, nest)
      place(zone, second, other, nest, 1)
      own = await(zone, @egg, nest, second)
      assert own.entity.guid != egg.entity.guid
      assert progress(id) == [1, 1]

      assert await(zone, @baby, nest, first)
      baby = await(zone, @baby, nest, second)
      assert length(babies(zone)) == 2
      refute CreatureView.shown_to?(baby, first)
      assert script_errors(zone) == []
    end

    test "keeps nothing of a player who leaves, with the egg or the baby there", %{
      id: id,
      zone: zone
    } do
      guid = carrying(zone, id, 0)
      other = player()
      second = carrying(zone, other, 0)
      [one, two] = [nest(zone, 0), nest(zone, 1)]
      place(zone, guid, id, one, 1)
      await(zone, @baby, one, guid)
      place(zone, guid, id, two, 2)
      await(zone, @egg, two, guid)
      place(zone, second, other, one, 1)

      Instance.leave(zone, guid)
      assert eventually(fn -> owned(zone, guid) == [] end, 2_000)
      # The egg that was still whole brings no baby either, and the other's own does.
      assert await(zone, @baby, one, second)
      assert owned(zone, guid) == []
      assert script_errors(zone) == []
    end

    test "keeps nothing of a quest that is dropped", %{id: id, zone: zone} do
      guid = carrying(zone, id, 0)
      place(zone, guid, id, nest(zone, 0), 1)
      await(zone, @baby, nest(zone, 0), guid)
      place(zone, guid, id, nest(zone, 1), 2)
      await(zone, @egg, nest(zone, 1), guid)

      Instance.quest_abandon(zone, guid, @quest)
      assert eventually(fn -> owned(zone, guid) == [] end, 2_000)
      Process.sleep(@hatching.last)
      assert owned(zone, guid) == []
      assert script_errors(zone) == []
    end

    # The recording: handed in by datachron 6 s after the fifth egg, the baby came out after it.
    test "goes on when the quest is handed in", %{id: id, zone: zone} do
      guid = carrying(zone, id, 4)
      nest = nest(zone, 4)
      place(zone, guid, id, nest, 5)
      assert eventually(fn -> state(id) == @achieved end, 2_000)
      Instance.quest_complete(zone, guid, @quest, 0, true)
      assert eventually(fn -> state(id) == @completed end, 3_000)
      assert [_] = eggs(zone)
      assert await(zone, @baby, nest, guid)
    end

    # Reports 4659 and 4661: at 2/5. A player who comes back finds the two nests they used without the glow, an egg or a
    # baby, and the others as they were.
    test "who comes back at two of five can place the other three", %{id: id, zone: zone} do
      guid = carrying(zone, id, 2)
      nests = for index <- 0..4, do: nest(zone, index)
      {used, open} = Enum.split(nests, 2)
      for nest <- used, do: ClientGate.refute_offered(zone, guid, nest)
      assert eggs(zone) ++ babies(zone) == []

      for {nest, count} <- Enum.with_index(open, 3) do
        ClientGate.assert_offered(zone, guid, nest)
        place(zone, guid, id, nest, count)
        assert await(zone, @egg, nest, guid)
      end

      assert state(id) == @achieved
      assert progress(id) == [1, 5]
      assert script_errors(zone) == []
    end

    test "its baby stands there, fights nobody, cannot be hurt, and goes in the end", %{
      id: id,
      zone: zone
    } do
      guid = carrying(zone, id, 0)
      nest = nest(zone, 0)
      place(zone, guid, id, nest, 1)
      baby = await(zone, @baby, nest, guid)
      came = now()

      assert {:error, :invulnerable} = damage(zone, baby.entity.guid, guid, 100)
      Process.sleep(@seen_ms - 1_000)
      assert [still] = babies(zone)
      assert still.entity.position == baby.entity.position
      assert still.ai.state == :idle
      refute Map.has_key?(still, :wander)

      assert eventually(fn -> babies(zone) == [] end, 60_000), "the baby never leaves"
      assert now() - came > @seen_ms
    end
  end

  # -- the player ----------------------------------------------------------------------------------------------

  defp player do
    id = 78_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  # At the nests with the eggs picked up, and the first `placed` nests used in an earlier stay.
  defp carrying(zone, id, placed, connection \\ connection()) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: @accepted,
      flags: 2,
      objectives: [1, placed],
      checklist: %{1 => Bitwise.bsl(1, placed) - 1},
      reset: nil
    })

    arrive(zone, id, @den, connection)
  end

  defp arrive(zone, id, position, connection \\ connection()),
    do: enter(zone, connection, id: id, position: position, character: [level: 10])

  defp save(id, quest, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp saved(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{}
  defp progress(id), do: saved(id)[:objectives]
  defp state(id), do: saved(id)[:state]

  # The press casts for 2 s ("Placing Gorganoth Babies"); one that meets the global cooldown is pressed again.
  defp place(zone, guid, id, nest, count, tries \\ 4) do
    use_unit(zone, guid, nest)

    cond do
      eventually(fn -> progress(id) == [1, count] end, 4_000) -> :ok
      tries > 1 -> place(zone, guid, id, nest, count, tries - 1)
      true -> flunk("the nest counts nothing: #{inspect(progress(id))}")
    end
  end

  defp use_unit(zone, guid, unit) do
    Instance.player_moved(zone, guid, beside(unit.entity.position), nil)
    _ = Instance.info(zone)
    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  defp ignore do
    receive do
      _ -> ignore()
    end
  end

  # -- the units -----------------------------------------------------------------------------------------------

  # The nest with bit `index` of the step.
  defp nest(zone, index) do
    nest =
      Enum.find(
        creatures_of(zone, @nest, @den, 40.0),
        &(&1.spawn_def[:quest_checklist_idx] == index)
      )

    assert nest, "no nest #{index}"
    nest
  end

  defp eggs(zone), do: creatures_of(zone, @egg, @den, 40.0)
  defp babies(zone), do: creatures_of(zone, @baby, @den, 40.0)

  defp owned(zone, guid),
    do: Enum.filter(eggs(zone) ++ babies(zone), &(&1.spawn_def[:only_for] == guid))

  # The player's own unit in the nest.
  defp await(zone, creature, nest, guid) do
    find = fn ->
      zone
      |> creatures_of(creature, nest.entity.position, 1.0)
      |> Enum.find(&(&1.spawn_def[:only_for] == guid))
    end

    unit = eventually(find, @hatching.last + 1_000)
    assert unit, "no #{creature} in the nest"
    unit
  end

  defp dead?(zone, unit) do
    case Instance.get_creature(zone, unit.entity.guid) do
      nil -> false
      creature -> creature.ai.state == :dead
    end
  end

  defp shown(zone, guid, units) do
    hidden = Instance.hidden_units(zone, guid)
    Enum.reject(units, &(&1 in hidden))
  end

  defp beside({x, y, z}), do: {x + 2.0, y, z}
  defp now, do: System.monotonic_time(:millisecond)

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
