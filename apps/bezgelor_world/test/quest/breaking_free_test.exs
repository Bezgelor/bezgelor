defmodule BezgelorWorld.Quest.BreakingFreeTest do
  @moduledoc """
  "Breaking Free" (7002, Tanglemore Den in Celestion, #4242) as three recordings of the retail quest show it
  (`BezgelorWorld.Scripts.BreakingFree`): the Lopp of a Bone Trap that is broken stands up, says a line, runs off and is
  gone, and four seconds after the last one the quest is achieved.
  """
  use BezgelorWorld.ScriptCase, async: false

  # A zone of world 51 can take up to a minute to load on a loaded machine, and the setup counts in the test's time.
  @moduletag timeout: 180_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.ClientGate
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Context

  @quest 7002
  @lopps [33_141, 33_142]
  # The three captured traps, our small one and our big one, as {Creature2, place, Lopps in it}.
  @first {33_127, {2153.262, -868.4427, -1303.57}, 1}
  @second {33_127, {2102.337, -868.63, -1295.111}, 1}
  @third {33_127, {2090.355, -868.1865, -1251.673}, 1}
  @small {33_127, {2160.5, -869.16, -1155.5}, 1}
  @big {33_255, {2191.5, -869.07, -1167.5}, 3}
  @traps [@first, @second, @third, @small, @big]
  @mouth {2099.0, -868.5, -1410.0}
  @lines [306_982, 306_983, 306_984, 306_985]
  @patience 30_000

  setup do
    id = 88_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 910_000 + System.unique_integer([:positive]),
        # (as on a live server)
        scripts: nil,
        load_timeout: 240_000
      )

    accept(id)
    {_, at, _} = @first

    guid =
      enter(zone, connection(), id: id, position: at, character: [level: 10], health: 5_000_000)

    {:ok, id: id, zone: zone, guid: guid}
  end

  test "each trap holds its Lopps, who wait in it and are shown until the quest is achieved", c do
    for {_, at, count} = trap <- @traps do
      lopps = lopps(c, trap)
      assert length(lopps) == count, "the trap at #{inspect(at)} holds #{length(lopps)}"

      for lopp <- lopps do
        assert Context.distance(lopp.entity.position, at) < 1.6
        refute hidden?(c, lopp.entity.guid)
        assert Map.get(lopp, :patrol) == nil and lopp.spawn_def[:wander] in [nil, 0, false]
      end
    end

    c = back(c, fn -> accept(c.id, [1, 5, 1], 2) end)
    for trap <- @traps, lopp <- lopps(c, trap), do: assert(hidden?(c, lopp.entity.guid))
  end

  test "each Lopp stands up, says a line, runs for the den's mouth and is gone", c do
    for {_, at, count} = trap <- Enum.take(@traps, 3) ++ [@big] do
      inside = lopps(c, trap)
      # (it runs; what ends the run waits to be fired here)
      hold(c, 3_500)
      assert free(c, trap)

      assert eventually(fn -> length(freed(c)) == count end, @patience),
             "nobody is freed at #{inspect(at)}"

      # Their copies stand where they stood and look as they did.
      assert Enum.sort(for l <- freed(c), do: {l.spawn_position, l.entity.display_info}) ==
               Enum.sort(for l <- inside, do: {l.entity.position, l.entity.display_info})

      assert eventually(fn -> Enum.all?(inside, &hidden?(c, &1.entity.guid)) end, @patience)
      assert [line] = said(c, trap(c, trap))
      assert line in @lines

      for i <- 0..(count - 1) do
        who = {:spawned, {:lopp, c.guid, trap(c, trap), i}}
        assert_action(c.zone, {:creation_effects_end, ^who})
      end

      # Away from the trap, and nearer to the way out than the trap is (@third's first leads round a rock).
      assert eventually(
               fn -> Enum.all?(freed(c), &(Context.distance(&1.entity.position, at) > 12.0)) end,
               @patience
             )

      if trap != @third,
        do:
          assert(
            Enum.all?(
              freed(c),
              &(Context.distance(&1.entity.position, @mouth) < Context.distance(at, @mouth))
            )
          )

      trigger(c.zone, map_script(c), :on_timer, [{:gone, c.guid, trap(c, trap)}, nil])
      assert eventually(fn -> freed(c) == [] end, @patience)
      assert length(lopps(c, trap)) == count, "they are gone for everybody"
    end

    assert script_errors(c.zone) == []
  end

  test "the trap bursts as it breaks, and what is left of it goes with the Lopp", c do
    hold(c, 3_500)
    trap = trap(c, @first)
    # (its client has the trap in view, which the test's connection does not say by itself)
    BezgelorWorld.CreatureViewers.add(trap, state(c.zone).player_info[c.guid].connection)
    assert free(c, @first)
    assert eventually(fn -> freed(c) != [] end, @patience)
    sent = packets_so_far(c.zone, c.guid)
    # Its death is the burst the client draws; taken from view before, it would only fade.
    assert told(sent, :server_entity_death_state, trap) == 1
    assert told(sent, :server_entity_destroy, trap) == 0

    trigger(c.zone, map_script(c), :on_timer, [{:gone, c.guid, trap}, nil])
    assert eventually(fn -> freed(c) == [] end, @patience)
    assert told(packets_so_far(c.zone, c.guid), :server_entity_destroy, trap) == 1
  end

  test "it stands for three seconds and is gone a second later", c do
    assert free(c, @first)
    trap = trap(c, @first)
    player = c.guid
    assert_action(c.zone, {:timer, {:run, ^player, ^trap}, 3_000})
    assert_action(c.zone, {:timer, {:gone, ^player, ^trap}, 4_000})
    assert eventually(fn -> freed(c) != [] end, @patience)
    assert eventually(fn -> freed(c) == [] end, @patience)
    assert_action(c.zone, {:move_path, _, _, 10.0})
    assert hidden?(c, hd(lopps(c, @first)).entity.guid)
  end

  test "the quest is achieved four seconds after the last count, not with it", c do
    c = back(c, fn -> accept(c.id, [1, 4, 0]) end)
    hold(c, 3_500)
    assert free(c, @first)
    assert eventually(fn -> Enum.at(quest(c.id).objectives, 1) == 5 end, @patience)
    assert {quest(c.id).state, quest(c.id).objectives} == {1, [1, 5, 0]}
    player = c.guid
    assert_action(c.zone, {:timer, {:safe, ^player}, 4_000})
    # The last Lopp is still there to be seen meanwhile.
    refute Enum.any?(freed(c), &hidden?(c, &1.entity.guid))

    trigger(c.zone, map_script(c), :on_timer, [{:safe, c.guid}, nil])
    assert eventually(fn -> quest(c.id).state == 2 end, @patience)
    assert quest(c.id).objectives == [1, 5, 1]
  end

  test "who leaves within those four seconds finds the quest achieved soon after coming back",
       c do
    c = back(c, fn -> accept(c.id, [1, 5, 0]) end)
    assert eventually(fn -> quest(c.id).state == 2 end, @patience)
  end

  test "a Lopp is back in its trap when the trap is back, not before", c do
    hold(c, 5_000)
    assert free(c, @first)
    [lopp] = lopps(c, @first)
    trap = trap(c, @first)
    assert eventually(fn -> hidden?(c, lopp.entity.guid) and hidden?(c, trap) end, @patience)
    player = c.guid

    # (300 s from the use, the captured trap's own time)
    [ms] = for {_, {:timer, {:back, ^player, ^trap}, ms}} <- actions(c.zone), do: ms
    assert ms in 295_000..300_100

    # The trap is still away: the Lopp stays away with it.
    trigger(c.zone, map_script(c), :on_timer, [{:back, player, trap}, nil])
    assert hidden?(c, lopp.entity.guid)

    # The use's time is over.
    age_uses(c, 300_000)
    trigger(c.zone, map_script(c), :on_timer, [{:back, player, trap}, nil])
    send(pid(c.zone), {:recheck_hidden, player})

    assert eventually(
             fn -> not hidden?(c, trap) and not hidden?(c, lopp.entity.guid) end,
             @patience
           )
  end

  test "who comes back meanwhile finds the trap and its Lopp gone, as another unit too", c do
    assert free(c, @first)
    [lopp] = lopps(c, @first)
    assert eventually(fn -> hidden?(c, lopp.entity.guid) end, @patience)
    c = back(c, fn -> change_unit_id(c.id) end)

    assert eventually(
             fn -> hidden?(c, trap(c, @first)) and hidden?(c, lopp.entity.guid) end,
             @patience
           )

    refute hidden?(c, hd(lopps(c, @second)).entity.guid)

    # Both are back once the use's time is over.
    {player, trap} = {c.guid, trap(c, @first)}
    assert_action(c.zone, {:timer, {:back, ^player, ^trap}, _})
    age_uses(c, 300_000)
    trigger(c.zone, map_script(c), :on_timer, [{:back, player, trap}, nil])

    assert eventually(
             fn -> not hidden?(c, trap) and not hidden?(c, lopp.entity.guid) end,
             @patience
           )
  end

  test "a dropped quest puts the Lopp back", c do
    hold(c, 1_000)
    assert free(c, @first)
    [lopp] = lopps(c, @first)
    assert eventually(fn -> hidden?(c, lopp.entity.guid) and length(freed(c)) == 1 end, @patience)
    Instance.quest_abandon(c.zone, c.guid, @quest)
    assert eventually(fn -> freed(c) == [] and not hidden?(c, lopp.entity.guid) end, @patience)
  end

  test "another player still has the trap and its Lopp, and frees it too", c do
    accept(c.id + 1)
    on_exit(fn -> MemoryStore.reset(c.id + 1) end)
    {_, at, _} = @first
    other = enter(c.zone, connection(), id: c.id + 1, position: at, character: [level: 10])
    other = %{c | guid: other, id: c.id + 1}
    assert free(c, @first)
    [lopp] = lopps(c, @first)
    assert eventually(fn -> hidden?(c, lopp.entity.guid) end, @patience)
    # (both players' packets come to this test: the trap bursts for one of them)
    packets = packets_so_far(c.zone, c.guid) ++ packets_so_far(c.zone, other.guid)
    assert told(packets, :server_entity_death_state, trap(c, @first)) == 1
    refute hidden?(other, lopp.entity.guid)
    refute hidden?(other, trap(c, @first))
    assert freed(other) == []

    assert free(other, @first)
    assert eventually(fn -> hidden?(other, lopp.entity.guid) end, @patience)
    assert quest(other.id).objectives == [1, 1, 0]
  end

  defp accept(id, objectives \\ [1, 0, 0], state \\ 1),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: state,
        flags: 2,
        objectives: objectives,
        checklist: %{},
        reset: nil
      })

  # Out of the zone and back, with what `meanwhile` changed.
  defp back(c, meanwhile) do
    Instance.leave(c.zone, c.guid)
    _ = Instance.info(c.zone)
    meanwhile.()
    {_, at, _} = @first
    %{c | guid: enter(c.zone, connection(), id: c.id, position: at, character: [level: 10])}
  end

  # The trap's use with the client's window (a key tapped fast) won. True when the window came.
  defp free(c, {creature_id, {x, y, z} = at, _}) do
    Instance.player_moved(c.zone, c.guid, {x + 2.0, y, z}, nil)
    unit = unit(c, creature_id, at)
    ClientGate.assert_offered(c.zone, c.guid, unit)
    eventually(fn -> press(c, unit.entity.guid) end, 5_000)
  end

  defp press(c, unit) do
    # (the windows of others are told to this player, too)
    collect_packets(0)
    Instance.activate_unit(c.zone, c.guid, unit, :cast, 1)
    _ = Instance.info(c.zone)

    if cast_id = window() do
      Instance.client_side_interaction(c.zone, c.guid, cast_id, 3)
      Instance.client_side_interaction(c.zone, c.guid, cast_id, 1)
      true
    end
  end

  # The cast of the trap's spell (ServerSpellStart: cast 32, Spell4 18), or nil.
  defp window do
    receive do
      {:sent, :server_spell_start, payload, _} ->
        r = PacketReader.new(payload)
        {:ok, cast_id, r} = PacketReader.read_bits(r, 32)
        {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
        if spell4_id == 36_376, do: cast_id, else: window()
    after
      500 -> nil
    end
  end

  # The uses of the player's quest as they are `ms` later.
  defp age_uses(c, ms) do
    :sys.replace_state(pid(c.zone), fn state ->
      update_in(state.player_info[c.guid].quests.quests[@quest].used_units, fn used ->
        for {objective, key, at} <- used, do: {objective, key, at - ms}
      end)
    end)
  end

  # How many packets `opcode` name the unit first.
  defp told(packets, opcode, unit),
    do: Enum.count(packets, &match?({^opcode, <<^unit::little-32, _::bits>>}, &1))

  # The lines of the Lopps freed from the trap (the zone keeps its latest actions only).
  defp said(c, trap) do
    player = c.guid

    for {_, {:say, {:spawned, {:lopp, ^player, ^trap, _}}, {:text_id, id}}} <- actions(c.zone),
        do: id
  end

  defp unit(c, creature_id, at) do
    [u] =
      for u <- creatures_of(c.zone, creature_id, at, 1.0), u.spawn_def[:only_for] == nil, do: u

    u
  end

  defp trap(c, {creature_id, at, _}), do: unit(c, creature_id, at).entity.guid

  # The Lopps everybody sees in the trap.
  defp lopps(c, {_, at, _}) do
    for id <- @lopps, u <- creatures_of(c.zone, id, at, 3.0), u.spawn_def[:only_for] == nil, do: u
  end

  # Those freed, whom this player alone sees.
  defp freed(c) do
    for {_, u} <- state(c.zone).zone_creatures.creatures,
        u.entity.creature_id in @lopps,
        u.spawn_def[:only_for] == c.guid,
        do: u
  end

  defp quest(id), do: Enum.find(MemoryStore.load(id), &(&1.id == @quest))

  defp hidden?(c, unit) do
    info = state(c.zone).player_info[c.guid]

    Enum.any?(
      [:script_hidden, :hidden_units, :gated_units],
      &MapSet.member?(info[&1] || MapSet.new(), unit)
    )
  end

  # The script's timers from `ms` on wait to be fired by the test.
  defp hold(c, ms),
    do: with(%{id: id} <- script(c.zone, "BreakingFree"), do: hold_timers(c.zone, id, ms))

  defp map_script(c), do: script(c.zone, "BreakingFree").name
  defp state(zone), do: :sys.get_state(pid(zone), @patience)
  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
end
