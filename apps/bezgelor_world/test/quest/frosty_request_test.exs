defmodule BezgelorWorld.Quest.FrostyRequestTest do
  @moduledoc """
  "A Frosty Request" (Quest2 5588, Whitevale; GitHub #954, #2916), step "Build a Snowlopp on Avanti's Snow Mound"
  (objective 8393, SpellSuccess of Spell4 30858, three casts). The client casts Build Snowlopp only at the units of its
  cast group, TargetGroup 2596, which holds the ball 24571 alone, and refuses any other as "Invalid Target". The mound
  25165 has the ball's name and stood 2 m beside it, clickable, so a player who clicked the mound could not build.

  The behaviour: `BezgelorWorld.Scripts.FrostyRequest`. What two recordings of the retail quest show and what is a
  guess: docs/design/designed-values.md, "A Frosty Request (5588)".
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.FrostyRequest
  alias BezgelorWorld.Zone.{InstanceHooks, VisibilityGates}

  @moduletag timeout: 300_000

  @quest 5588
  @build_snowlopp 30_858
  @ball 24_571
  @mound 25_165
  @base 24_628
  @body 24_576
  @nose 24_630
  @snowlopp [@base, @body, @nose]
  # Beside Avanti, as in report 3418.
  @avanti {3443.6, -942.5, -458.0}
  # Build Snowlopp's cooldown is 2 s.
  @cooldown_ms 2_200

  describe "in Alizar" do
    setup do
      zone =
        start_zone(
          world_id: 51,
          instance_id: 916_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, FrostyRequest, nil}],
          load_timeout: 240_000
        )

      {:ok, zone: zone}
    end

    test "a player can pick the ball, which Build Snowlopp accepts, and not the mound", %{
      zone: zone
    } do
      assert BezgelorData.Paths.target_group_creatures(2596) == [@ball]

      # The mound goes out as it was captured: a Simple object with its own flags, which the mouse passes over.
      [mound] = creatures_of(zone, @mound, @avanti, 20.0)
      assert mound.spawn_def.entity_type == 10
      refute is_map_key(InstanceHooks.entity_types(51), @mound)
      refute List.keymember?(CreatureView.packets_for(mound), :server_unit_flags, 0)

      {_id, guid} = player(zone, [8, 0])
      ball = await_ball(zone, guid)
      assert (ball.spawn_def[:entity_type] || 0) == 0
      {:ok, row} = BezgelorData.Store.get_creature_full(@ball)
      assert (row.uiFlags &&& 0x80) == 0
    end

    test "the ball comes with the last of the snow, for that player alone", %{zone: zone} do
      {_id, gathering} = player(zone, [7, 0])
      {_id, other} = player(zone, [8, 0])

      ball = await_ball(zone, other)
      assert balls(zone, gathering) == []
      refute CreatureView.shown_to?(ball, gathering)

      assert ball.spawn_def.keep_height,
             "the client would lower it under the base that takes its place"
      assert ball.entity.position == FrostyRequest.place()
      assert elem(ball.entity.rotation, 0) == FrostyRequest.facing()

      # The step at which the snow is all gathered.
      step(zone, gathering, 1)
      await_ball(zone, gathering)
    end

    test "three casts build it, each on top of the last, and the snowlopp stands there for its builder",
         %{zone: zone} do
      {id, builder} = player(zone, [8, 0])
      {_id, other} = player(zone, [8, 0])
      ball = await_ball(zone, builder)
      await_ball(zone, other)
      %{id: script} = script(zone, "FrostyRequest")
      hold_timers(zone, script)

      parts = Enum.flat_map(@snowlopp, &creatures_of(zone, &1, @avanti, 20.0))
      assert length(parts) == 3
      assert unseen(zone, builder, parts) == 3

      for n <- 1..3 do
        cast(zone, builder, ball)
        assert eventually(fn -> objectives(id) == [8, n] end, 2_000), inspect(objectives(id))
        # What a client that comes into view of it now is told.
        assert eventually(fn -> size(zone, builder) == :math.pow(1.25, n) end, 2_000)
        if n < 3, do: Process.sleep(@cooldown_ms)
      end

      # The client multiplies the size for each cast that lands and divides it for each that is taken off.
      assert [%{auras: auras}] = balls(zone, builder)
      assert length(Enum.uniq_by(Map.values(auras), & &1.cast_id)) == 3

      # A size sent beside the casts would count twice.
      refute ball.entity.guid in sizes_sent(500)

      assert quest(id).state == QuestLog.state(:achieved)
      assert unseen(zone, builder, parts) == 0
      assert unseen(zone, other, parts) == 3
      # Under the last burst of snow the ball is still there.
      assert [_] = balls(zone, builder)
      trigger(zone, "FrostyRequest", :on_timer, [{:built, builder}, nil])
      assert balls(zone, builder) == []
      assert [_] = balls(zone, other)
    end

    test "the third cast's ball goes by itself", %{zone: zone} do
      {id, guid} = player(zone, [8, 2])
      cast(zone, guid, await_ball(zone, guid))
      assert eventually(fn -> objectives(id) == [8, 3] end, 2_000)
      assert eventually(fn -> balls(zone, guid) == [] end, 10_000)
    end

    test "a player who comes back half way finds the ball as large as they left it", %{zone: zone} do
      {id, guid} = player(zone, [8, 1])
      ball = await_ball(zone, guid)
      assert_in_delta ball.spawn_def.scale, 1.25, 0.0001
      cast(zone, guid, ball)
      assert eventually(fn -> objectives(id) == [8, 2] end, 2_000)
      assert eventually(fn -> size(zone, guid) == 1.5625 end, 2_000)
    end

    test "the ball goes with the quest and with its player", %{zone: zone} do
      {_id, leaver} = player(zone, [8, 0])
      {_id, dropper} = player(zone, [8, 1])
      await_ball(zone, leaver)
      await_ball(zone, dropper)

      Instance.quest_abandon(zone, dropper, @quest)
      assert eventually(fn -> balls(zone, dropper) == [] end, 3_000)
      Instance.leave(zone, leaver)
      assert eventually(fn -> balls(zone, leaver) == [] end, 3_000)
    end

    test "a step back takes the ball or keeps it, as the step needs", %{zone: zone} do
      {_id, guid} = player(zone, [8, 1])
      await_ball(zone, guid)
      step(zone, guid, 0)
      assert eventually(fn -> balls(zone, guid) == [] end, 3_000)

      {id, guid} = player(zone, [8, 2])
      cast(zone, guid, await_ball(zone, guid))
      assert eventually(fn -> objectives(id) == [8, 3] end, 2_000)
      step(zone, guid, 1)
      Process.sleep(2_500)
      assert [_] = balls(zone, guid)
    end
  end

  test "the built snowlopp stays after the hand-in" do
    log = &QuestLog.new([%{id: @quest, state: &1, flags: 2, objectives: [8, 3], reset: nil}])

    for id <- @snowlopp do
      gate = VisibilityGates.gate(id)
      refute VisibilityGates.shown?(gate, log.(QuestLog.state(:accepted)))
      assert VisibilityGates.shown?(gate, log.(QuestLog.state(:achieved)))
      assert VisibilityGates.shown?(gate, log.(QuestLog.state(:completed)))
    end
  end

  test "the snowlopp's base stands where the ball grew" do
    parts =
      for s <- DesignedSpawns.for_world(51),
          s.creature_id in @snowlopp,
          into: %{},
          do: {s.creature_id, s}

    assert map_size(parts) == 3
    assert List.to_tuple(parts[@base].position) == FrostyRequest.place()
    assert hd(parts[@base].rotation) == FrostyRequest.facing()
    assert hd(parts[@body].rotation) == FrostyRequest.facing()
    assert parts[@nose].mode == 3, "the client tips a unit over in the Free mode only"
    refute Map.has_key?(parts[@base], :mode)
  end

  # -- helpers -------------------------------------------------------------------------------------

  # A player beside Avanti who has the quest at `progress`.
  defp player(zone, progress) do
    id = 91_600 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: progress,
      reset: nil
    })

    {id, enter(zone, connection(), id: id, position: @avanti, character: [level: 26])}
  end

  defp balls(zone, guid),
    do: for(c <- creatures_of(zone, @ball, @avanti, 20.0), c.spawn_def[:only_for] == guid, do: c)

  defp await_ball(zone, guid) do
    assert eventually(fn -> balls(zone, guid) != [] end, 3_000)
    [ball] = balls(zone, guid)
    ball
  end

  defp size(zone, guid) do
    case balls(zone, guid) do
      [ball] -> ball.spawn_def.scale
      [] -> nil
    end
  end

  # The units a SetScale (22) was sent for, in the packets so far and of the next `ms`. ServerEntityCommand: the unit and
  # the time (32 bits each), two flags, the number of commands (5 bits), then each with its id (5 bits).
  defp sizes_sent(ms) do
    for {:server_entity_command, <<unit::little-32, _time::32, _::binary>> = data} <- collect_packets_for(ms),
        {:ok, _, reader} <- [PacketReader.read_bits(PacketReader.new(binary_part(data, 8, byte_size(data) - 8)), 7)],
        match?({:ok, 22, _}, PacketReader.read_bits(reader, 5)),
        do: unit
  end

  defp unseen(zone, guid, units) do
    hidden = Instance.hidden_units(zone, guid)
    Enum.count(units, &MapSet.member?(hidden, &1.entity.guid))
  end

  defp step(zone, guid, index),
    do: {:ok, _} = Instance.quest_command(zone, guid, {:step, @quest, index})

  defp cast(zone, guid, target) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @build_snowlopp,
      target_id: target.entity.guid,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])
  defp objectives(id), do: (quest(id) || %{})[:objectives]
end
