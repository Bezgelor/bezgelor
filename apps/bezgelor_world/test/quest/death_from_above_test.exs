defmodule BezgelorWorld.Quest.DeathFromAboveTest do
  @moduledoc """
  Death From Above (4984, Algoroc, GitHub #4362, report 4807): "Detonate the Explosive Charges" (QuestObjective 7095) was done by
  standing at Mercenary Terek's, and no cliff came down. The detonator, Spell4 27731, is now the step's quest ability.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.DeathFromAbove
  alias BezgelorWorld.Spell.Unit

  @quest 4984
  @detonator 27_731
  @step 7_095
  @slide 19_359
  # The edge of the cliff over the charges, where the slides start.
  @edge {4506.7, -956.8, -4372.7}
  # Mercenary Terek's
  @cover {4639.9, -1070.2, -4293.0}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 8, objectives: progress, reset: nil}])

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])

  defp at_cover(progress, position \\ @cover) do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 8, objectives: progress, reset: nil})

    zone = start_zone(scripts: [{:spell, [@detonator], DeathFromAbove, nil}])

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 15, faction_id: 167]
      )

    collect_packets(200)
    {zone, guid, id}
  end

  defp detonate(zone, guid),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @detonator,
        target_id: 0,
        client_cast_id: 1
      })

  # What a cast of `player` that lands at `now` makes of the blasts under way (`state`).
  defp cast_at(zone, player, state, now) do
    {world, instance} = zone
    zone_state = :sys.get_state(Instance.via_tuple(world, instance))
    ctx = Context.new(zone_state, {:spell, @detonator, DeathFromAbove}, nil, state, nil, %{}, now)
    DeathFromAbove.on_cast(player, @detonator, [], ctx)
  end

  defp slides(zone), do: creatures_of(zone, @slide, @edge, 400.0)

  test "the detonator is the last step's ability" do
    assert Abilities.designed_cast_objective(@detonator) == @step
    assert {@detonator, @step} in Abilities.wanted(log([3, 1, 0]))
    refute {@detonator, @step} in Abilities.wanted(log([3, 0, 0]))
    refute {@detonator, @step} in Abilities.wanted(log([3, 1, 1]))
    assert {DeathFromAbove, nil} in BezgelorWorld.Script.Registry.lookup(:spell, @detonator)
  end

  test "being in cover does not blow the charges up: the step is no place" do
    {:ok, info} = Info.get(@quest)
    refute ObjectiveRules.location_objective?(Enum.find(info.objectives, &(&1.id == @step)))
  end

  test "the detonator brings the cliff down, and then the step is done" do
    {zone, guid, id} = at_cover([3, 1, 0])
    detonate(zone, guid)
    assert eventually(fn -> slides(zone) != [] end, 8_000), inspect(script_errors(zone))
    # One from each charge, down its own way at the recording's speed.
    assert eventually(fn -> length(slides(zone)) == 3 end, 1_000)
    assert Enum.all?(slides(zone), &match?(%{spawn_def: %{keep_height: true}}, &1))
    refute Enum.any?(slides(zone), &Unit.attackable?(Unit.from_creature(&1)))
    ways = for {_, {:follow_spline, _, way, 30.0}} <- actions(zone), do: way
    assert Enum.sort(ways) == [5023, 5024, 5025]
    assert quest(id).objectives == [3, 1, 0]
    assert eventually(fn -> quest(id).objectives == [3, 1, 1] end, 4_000)
    # The gronyx on the pipe, where the slides' front is by then.
    assert_action(zone, {:kill, {:creature_id, 19_321}})
    assert eventually(fn -> slides(zone) == [] end, 8_000)
    assert script_errors(zone) == []
  end

  test "a player who stands still at the edge of the detonator's reach gets the slides too" do
    {x, y, z} = @cover
    {zone, guid, _id} = at_cover([3, 1, 0], {x + DeathFromAbove.reach() - 1, y, z})
    packets_so_far(zone, guid)
    trigger(zone, "DeathFromAbove", :on_timer, [{:falls, guid}, nil])
    units = for slide <- slides(zone), do: slide.entity.guid
    assert length(units) == 3

    sent =
      for {:server_entity_create, <<unit::little-32, _::binary>>} <- packets_so_far(zone, guid), unit in units, do: unit

    assert Enum.sort(sent) == Enum.sort(units)
  end

  test "a second press while the cliff comes down does not start the blast again" do
    {zone, guid, id} = at_cover([3, 1, 0])
    detonate(zone, guid)
    await_spell_start(@detonator)
    # The cast takes 2 s; a press during its bar is refused.
    Process.sleep(2_300)
    detonate(zone, guid)
    await_spell_start(@detonator)

    assert eventually(fn -> quest(id).objectives == [3, 1, 1] end, 8_000),
           inspect(script_errors(zone))

    # (The second cast landed 2 s before that: one blast in the log, however slow the machine.)
    assert [_] = for({_, {:timer, {:done, ^guid}, _}} <- actions(zone), do: :blast)
  end

  test "a blast that is over keeps nobody from a new one, and one under way only its own player" do
    {zone, guid, _id} = at_cover([3, 1, 0])
    assert {[_, _, _], %{^guid => 100_000}} = cast_at(zone, guid, %{}, 100_000)
    assert {[], %{^guid => 100_000}} = cast_at(zone, guid, %{guid => 100_000}, 104_000)
    assert {[_, _, _], %{^guid => 108_200}} = cast_at(zone, guid, %{guid => 100_000}, 108_200)

    assert {[_, _, _], %{^guid => 104_000, 1 => 100_000}} =
             cast_at(zone, guid, %{1 => 100_000}, 104_000)
  end

  test "the detonator does nothing far from the cover, and says where to go" do
    {x, y, z} = @cover
    {zone, guid, _id} = at_cover([3, 1, 0], {x + DeathFromAbove.reach() + 5.0, y, z})
    assert {[{:packet, ^guid, %ServerChat{text: text}}], state} = cast_at(zone, guid, %{}, 100_000)
    assert text =~ "Take cover near"
    assert state == %{}

    # "Take cover" counts up to 15 m from its marker and 20 m above or below it: the button works all over it.
    {zone, guid, _id} = at_cover([3, 1, 0], {x + 15.0, y + 20.0, z})
    assert {[_, _, _], _} = cast_at(zone, guid, %{}, 100_000)
  end

  test "Terek takes aim at the gronyx on the pipe, and then stands at ease on that spot" do
    {:ok, captured} = BezgelorData.Store.get_creature_spawns(51)

    aiming =
      captured.creature_spawns
      |> DesignedSpawns.apply_moves(51)
      |> Enum.filter(&(&1.creature_id == 19_340))

    at_ease = Enum.filter(DesignedSpawns.for_world(51), &(&1.creature_id == 19_351))

    for unit <- aiming ++ at_ease do
      assert %{position: [x, _, z], rotation: [yaw | _]} = unit
      assert_in_delta x, 4639.9, 0.1
      assert_in_delta z, -4295.0, 0.1
      # West, where the gronyx are.
      assert_in_delta yaw, :math.pi() / 2, 0.01
    end

    assert [_] = aiming
    assert [_] = at_ease
  end
end
