defmodule BezgelorWorld.Zone.TresayneShardsTest do
  @moduledoc """
  "Tresayne's Late Arrival" (7759, Wilderrun, the Strange Glade). Reports 673 and 2025: "The
  Eldan Energy Shards (orbs the player is meant to jump into) do not spawn", both filed in the
  glade with objective 18016 at 0/5 and 18011 at 0/3.

  Objective 18016 is a VirtualCollect (32) of the virtual item 1054 with no TargetGroup; its
  short text is "Jump through $m(creature=58900)", its full text "... to charge the
  $(creature=58867) in the Strange Glade", and its marker is WorldLocation2 44922 (radius 32),
  the marker of "Charge the Primal Capacitor" (18011) too. The Eldan Energy Shard (58900) is
  shown only to a player on the quest (prerequisiteIdVisibility 28688 names 7759), so the
  capture never saw one: it had no spawn. The three Primal Capacitors (58867) are captured on
  that marker.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @wilderrun 22
  @shard 58_900
  # WorldLocation2 44922 and its radius.
  @marker {[1440.6604, -685.333496, -3464.509766], 32.0}
  # Where the players of reports 673 and 2025 stood.
  @reporters [[1421.0, -682.7, -3469.2], [1481.8, -671.5, -3564.1]]

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "reports 673, 2025: five Eldan Energy Shards stand on the objective's marker in the Strange Glade" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@wilderrun)
    shards = for d <- defs, d.creature_id == @shard, do: d.position
    {center, radius} = @marker

    assert length(shards) >= 5, "#{length(shards)} Eldan Energy Shards in Wilderrun"

    for p <- shards,
        do: assert(dist(p, center) <= radius, "a shard off the marker: #{inspect(p)}")

    assert Enum.any?(shards, &(dist(&1, hd(@reporters)) < 40.0))
  end

  # The bed of the glade's pond, on which the marker lies, and where the recording has the five shards the player finds as
  # the step begins (https://www.youtube.com/watch?v=Tqs8uenz6b4&t=1417, 23:37 to 23:42; GitHub #2483): the balls' centres,
  # solved from eleven of its frames and the client's own pond, capacitors and statue, to 0.6 m across and 0.15 m in height.
  @bed -685.375
  @seen [
    [1430.7, -683.4, -3476.3],
    [1439.0, -682.5, -3481.2],
    [1452.6, -682.35, -3472.9],
    [1439.5, -682.8, -3451.6],
    [1431.3, -684.1, -3473.7]
  ]

  test "the shards hang where the recording has them, none on the bed of the pond" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@wilderrun)
    shards = for d <- defs, d.creature_id == @shard, do: d.position

    for [_x, y, _z] = p <- shards,
        do: assert(y - @bed >= 1.0, "a shard lies on the bed of the pond: #{inspect(p)}")

    for place <- @seen,
        do: assert(Enum.any?(shards, &(dist(&1, place) <= 0.7)), "no shard at #{inspect(place)}")

    assert length(shards) == length(@seen)
  end

  test "the shard is a unit the player passes through" do
    assert ObjectiveRules.pass_through_text?(18_016)
    assert ObjectiveRules.pass_through_unit?(@shard)
    # The capacitor is pressed (it has an activation prompt), not passed through.
    refute ObjectiveRules.pass_through_unit?(58_867)
  end

  describe "jumping through a shard" do
    setup do
      id = 70_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      # Quest 7759 accepted, "Restore power to the Caretaker" (14247) done: 18016 at 0/5,
      # 18011 at 0/3, as in both reports.
      MemoryStore.save_quest(id, %{
        id: 7759,
        state: 1,
        flags: 2,
        objectives: [1, 0, 0],
        reset: nil
      })

      zone =
        start_zone(
          world_id: @wilderrun,
          instance_id: 800_000 + System.unique_integer([:positive])
        )

      {:ok, id: id, zone: zone}
    end

    defp objectives(id),
      do: (id |> MemoryStore.dump() |> get_in([:quests, 7759]) || %{})[:objectives]

    test "moving through a shard counts one of five; the same shard never twice", %{
      id: id,
      zone: zone
    } do
      {center, _radius} = @marker
      [x, y, z] = center
      assert [shard | _] = creatures_of(zone, @shard, {x, y, z}, 40.0)
      {sx, sy, sz} = shard.entity.position
      far = {sx + 60.0, sy, sz}

      guid =
        enter(zone, connection(), id: id, position: far, character: [level: 37], health: 5_000)

      collect_packets(200)

      Instance.player_moved(zone, guid, far, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [1, 0, 0]

      Instance.player_moved(zone, guid, {sx + 0.5, sy + 1.0, sz}, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [1, 1, 0], "jumping through an Eldan Energy Shard did not count"

      Instance.player_moved(zone, guid, far, nil)
      Instance.player_moved(zone, guid, {sx + 0.5, sy + 1.0, sz}, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [1, 1, 0]
    end

    # A recording of the live game (https://www.youtube.com/watch?v=Tqs8uenz6b4&t=1424, 23:44 to 24:01): each of the five
    # shards bursts into light cubes as it counts, the cubes are gone 0.7 s later, and so is the shard.
    test "a shard bursts for the player who jumps through it, then it is gone for them alone", %{
      id: id,
      zone: zone
    } do
      other = id + 1
      MemoryStore.reset(other)
      on_exit(fn -> MemoryStore.reset(other) end)

      MemoryStore.save_quest(other, %{
        id: 7759,
        state: 1,
        flags: 2,
        objectives: [1, 0, 0],
        reset: nil
      })

      {shard, far, guid} = arrive(zone, id, connection())
      # (What they are sent goes to a process of its own, which keeps it.)
      sink = spawn_link(fn -> keep([]) end)
      {_shard, _far, other_guid} = arrive(zone, other, connection(sink))
      collect_packets(200)

      jump_through(zone, guid, shard)
      assert objectives(id) == [1, 1, 0]
      assert await_death() == shard.entity.guid
      # In view until the burst has played (its model's Default_Death lasts 667 ms).
      assert hidden_within(600) == []
      assert hidden_within(1_500) == [shard.entity.guid]

      assert MapSet.member?(Instance.hidden_units(zone, guid), shard.entity.guid)
      refute MapSet.member?(Instance.hidden_units(zone, other_guid), shard.entity.guid)

      send(sink, {:kept, self()})
      assert_receive {:kept, others}
      assert Enum.any?(others, &match?({:sent, _, _, _}, &1))

      refute Enum.any?(others, &match?({:sent, :server_entity_death_state, _, _}, &1)),
             "the shard bursts for the other player too"

      refute {:connection_message, {:hide_creature, shard.entity.guid}} in others,
             "the shard goes from the other player's view too"

      # Nothing more to take there: no second burst.
      Instance.player_moved(zone, guid, far, nil)
      jump_through(zone, guid, shard)
      refute_packet(:server_entity_death_state, 300)
    end

    # In the recording the player jumps through the shard on the north-west rim at 23:44, and the one 2.7 m from it stays
    # until 23:57.
    test "a jump over a shard takes that one alone", %{id: id, zone: zone} do
      {[x, y, z], _radius} = @marker
      shards = creatures_of(zone, @shard, {x, y, z}, 40.0)
      {_shard, far, guid} = arrive(zone, id, connection())

      Enum.reduce(shards, MapSet.new(), fn shard, taken ->
        Instance.player_moved(zone, guid, far, nil)
        {x, y, z} = shard.entity.position
        # (a jump passes up to 3 m over a shard, measured in the client)
        Instance.player_moved(zone, guid, {x, y + 3.0, z}, nil)
        _ = Instance.info(zone)
        taken = MapSet.put(taken, shard.entity.guid)

        assert objectives(id) |> Enum.at(1) == MapSet.size(taken),
               "at #{inspect(shard.entity.position)}"

        taken
      end)
    end

    # The fifth one ends the step, and the units of a step that has ended leave the player's view at once (their gate).
    test "the last shard bursts too, though the step it ends takes the others from view", %{
      id: id,
      zone: zone
    } do
      MemoryStore.save_quest(id, %{
        id: 7759,
        state: 1,
        flags: 2,
        objectives: [1, 4, 0],
        reset: nil
      })

      {shard, _far, guid} = arrive(zone, id, connection())
      collect_packets(200)

      jump_through(zone, guid, shard)
      assert [1, 5, _] = objectives(id)
      assert await_death() == shard.entity.guid

      now = hidden_within(600)
      assert length(now) >= 4, "the other shards stay in view after the step: #{inspect(now)}"
      refute shard.entity.guid in now, "the last shard went before its burst could be seen"
      assert hidden_within(1_500) == [shard.entity.guid]
    end

    defp arrive(zone, id, connection) do
      {[x, y, z], _radius} = @marker
      [shard | _] = creatures_of(zone, @shard, {x, y, z}, 40.0)
      {sx, sy, sz} = shard.entity.position
      far = {sx + 60.0, sy, sz}
      guid = enter(zone, connection, id: id, position: far, character: [level: 37], health: 5_000)
      Instance.player_moved(zone, guid, far, nil)
      {shard, far, guid}
    end

    defp keep(messages) do
      receive do
        {:kept, from} ->
          send(from, {:kept, messages})
          keep(messages)

        message ->
          keep([message | messages])
      end
    end

    defp jump_through(zone, guid, shard) do
      {x, y, z} = shard.entity.position
      Instance.player_moved(zone, guid, {x + 0.5, y + 1.0, z}, nil)
      _ = Instance.info(zone)
    end

    defp await_death do
      reader = PacketReader.new(await_packet(:server_entity_death_state))
      {:ok, unit_id, reader} = PacketReader.read_bits(reader, 32)
      {:ok, 1, _reader} = PacketReader.read_bits(reader, 1)
      unit_id
    end

    # The units the zone takes from the player's view within the next `ms` (one both used up and out by its gate is told twice).
    defp hidden_within(ms, acc \\ [], from \\ System.monotonic_time(:millisecond)) do
      receive do
        {:connection_message, {:hide_creature, unit_id}} ->
          hidden_within(ms, [unit_id | acc], from)
      after
        max(0, from + ms - System.monotonic_time(:millisecond)) ->
          acc |> Enum.reverse() |> Enum.uniq()
      end
    end
  end
end
