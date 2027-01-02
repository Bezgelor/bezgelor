defmodule BezgelorWorld.Quest.NaturesUprisingRescueTest do
  @moduledoc """
  "Nature's Uprising" (6296, Greenleaf Glade in the Everstar Grove, #4974) as two recordings of the retail quest show it
  (`BezgelorWorld.Scripts.NaturesUprising`): the Exile of a Bramble Trap that is broken stands up, says a line, runs off
  and is gone; after the fourth the traps are empty, whatever is left to kill.
  """
  use BezgelorWorld.ScriptCase, async: false

  # A zone of world 990 can take up to a minute to load on a loaded machine, and the setup counts in the test's time.
  @moduletag timeout: 180_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.ClientGate
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.NaturesUprising

  @quest 6296
  @trap 27_768
  @exiles [28_111, 28_112, 29_070]
  # The trap's window, a key tapped fast.
  @window 33_673
  # A captured trap of each Exile, in the north of the glade: {its place, who lies in it, what they can say}.
  @aurin_lines [249_732, 243_379, 249_747]
  @first {{-737.0109, -932.16, -2420.693}, 29_070, @aurin_lines}
  @second {{-759.0436, -938.8706, -2482.52}, 28_111, @aurin_lines}
  @third {{-780.6938, -929.3689, -2439.555}, 28_112, [249_735, 243_380]}
  # Lucy Lazarin, to whom the quest is handed in.
  @lucy {-474.6, -988.9, -2716.7}
  @patience 30_000

  setup do
    id = 89_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 990,
        instance_id: 920_000 + System.unique_integer([:positive]),
        # (every script of the zone)
        scripts: nil,
        load_timeout: 240_000
      )

    accept(id)
    {at, _, _} = @first

    guid =
      enter(zone, connection(), id: id, position: at, character: [level: 5], health: 5_000_000)

    {:ok, id: id, zone: zone, guid: guid}
  end

  test "each of the 20 traps holds one Exile and has a way for them to run", c do
    traps = for u <- creatures_of(c.zone, @trap, {-540.0, -960.0, -2650.0}, 900.0), do: u.entity
    assert length(traps) == 20

    for %{position: at} <- traps do
      assert [exile] = exiles_at(c, at), "the trap at #{inspect(at)}"
      assert Context.distance(exile.entity.position, at) < 1.0

      way = NaturesUprising.way(at)
      assert [_, _ | _] = way, "no way from #{inspect(at)}"
      # About 40 m, in legs without a step a runner could not take.
      legs = Enum.zip([at | way], way)
      assert_in_delta Enum.sum(for {a, b} <- legs, do: Context.distance(a, b)), 40.0, 4.0
      for {a, b} <- tl(legs), do: assert(abs(elem(a, 1) - elem(b, 1)) < 0.6 * flat(a, b))
      assert flat(List.last(way), @lucy) < flat(at, @lucy) - 25.0
    end
  end

  test "each Exile stands up, says a line of their people's, runs off and is gone", c do
    for {at, creature_id, lines} = trap <- [@first, @second, @third] do
      [inside] = exiles_at(c, at)
      assert inside.entity.creature_id == creature_id
      # (it runs; what ends the run waits to be fired here)
      hold(c, 3_500)
      assert free(c, trap)

      assert eventually(fn -> length(freed(c)) == 1 end, @patience),
             "nobody is freed at #{inspect(at)}"

      # The copy lies where they lay, and has their face and clothes.
      [copy] = freed(c)
      assert copy.spawn_position == inside.entity.position
      assert look(copy) == look(inside)
      assert is_integer(copy.entity.outfit_info) and copy.entity.outfit_info > 0

      assert eventually(fn -> hidden?(c, inside.entity.guid) end, @patience)
      assert [line] = said(c, trap(c, trap))
      assert line in lines

      # What they cry with ends.
      who = {:spawned, {:exile, c.guid, trap(c, trap)}}
      assert_action(c.zone, {:creation_effects_end, ^who})

      assert eventually(
               fn ->
                 Enum.any?(
                   freed(c),
                   &(Context.distance(&1.entity.position, at) > 12.0 and
                       flat(&1.entity.position, @lucy) < flat(at, @lucy))
                 )
               end,
               @patience
             )

      trigger(c.zone, map_script(c), :on_timer, [{:gone, c.guid, trap(c, trap)}, nil])
      assert eventually(fn -> freed(c) == [] end, @patience)
      assert [_] = exiles_at(c, at), "they are gone for everybody"
    end

    assert script_errors(c.zone) == []
  end

  test "the trap bursts as it breaks, and what is left of it goes with the Exile", c do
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

  test "they stand for three seconds and are gone four seconds later", c do
    assert free(c, @first)
    {player, trap} = {c.guid, trap(c, @first)}
    assert_action(c.zone, {:timer, {:run, ^player, ^trap}, 3_000})
    assert_action(c.zone, {:timer, {:gone, ^player, ^trap}, 7_000})
    assert eventually(fn -> freed(c) != [] end, @patience)
    assert eventually(fn -> freed(c) == [] end, @patience)
    assert_action(c.zone, {:move_path, _, _, 10.0})
    assert hidden?(c, exile(c, @first))
  end

  test "after the fourth rescue the other traps are empty, with kills still open", c do
    c = back(c, fn -> accept(c.id, [0, 3, 0]) end)
    hold(c, 3_500)
    refute hidden?(c, exile(c, @second))
    assert free(c, @first)
    assert eventually(fn -> Enum.at(quest(c.id).objectives, 1) == 4 end, @patience)
    player = c.guid
    assert_action(c.zone, {:timer, {:safe, ^player}, 7_000})
    # The fourth is still there to be seen meanwhile.
    assert [0, 4, 0] = quest(c.id).objectives
    assert [copy] = freed(c)
    refute hidden?(c, copy.entity.guid)

    trigger(c.zone, map_script(c), :on_timer, [{:safe, c.guid}, nil])
    assert eventually(fn -> quest(c.id).objectives == [0, 4, 1] end, @patience)
    assert quest(c.id).state == 1

    assert eventually(
             fn -> hidden?(c, exile(c, @second)) and hidden?(c, exile(c, @third)) end,
             @patience
           )

    refute hidden?(c, trap(c, @second))
  end

  test "with the kills done, the fourth rescue achieves the quest once they are gone", c do
    c = back(c, fn -> accept(c.id, [1000, 3, 0]) end)
    hold(c, 3_500)
    assert free(c, @first)
    assert eventually(fn -> Enum.at(quest(c.id).objectives, 1) == 4 end, @patience)
    assert quest(c.id).state == 1
    trigger(c.zone, map_script(c), :on_timer, [{:safe, c.guid}, nil])
    assert eventually(fn -> quest(c.id).state == 2 end, @patience)
  end

  test "who leaves within those seconds, or had four rescues before, has the step done after coming back",
       c do
    c = back(c, fn -> accept(c.id, [857, 4, 0]) end)
    assert eventually(fn -> Enum.at(quest(c.id).objectives, 2) == 1 end, @patience)
    assert quest(c.id).state == 1
  end

  test "an Exile is back in their trap when the trap is back, also for who came back meanwhile",
       c do
    assert free(c, @first)
    exile = exile(c, @first)
    assert eventually(fn -> hidden?(c, exile) end, @patience)
    c = back(c, fn -> change_unit_id(c.id) end)
    {player, trap} = {c.guid, trap(c, @first)}
    assert eventually(fn -> hidden?(c, trap) and hidden?(c, exile) end, @patience)
    refute hidden?(c, exile(c, @second))
    assert_action(c.zone, {:timer, {:back, ^player, ^trap}, _})

    # The trap is still away: the Exile stays away with it.
    trigger(c.zone, map_script(c), :on_timer, [{:back, player, trap}, nil])
    assert hidden?(c, exile)

    # The use's time is over.
    age_uses(c, 300_000)
    trigger(c.zone, map_script(c), :on_timer, [{:back, player, trap}, nil])
    send(pid(c.zone), {:recheck_hidden, player})
    assert eventually(fn -> not hidden?(c, trap) and not hidden?(c, exile) end, @patience)
  end

  test "a dropped quest puts the Exile back", c do
    hold(c, 1_000)
    assert free(c, @first)
    exile = exile(c, @first)
    assert eventually(fn -> hidden?(c, exile) and length(freed(c)) == 1 end, @patience)
    Instance.quest_abandon(c.zone, c.guid, @quest)
    assert eventually(fn -> freed(c) == [] and not hidden?(c, exile) end, @patience)
  end

  test "another player still has the trap and its Exile, and frees them too", c do
    accept(c.id + 1)
    on_exit(fn -> MemoryStore.reset(c.id + 1) end)
    {at, _, _} = @first
    other = enter(c.zone, connection(), id: c.id + 1, position: at, character: [level: 5])
    other = %{c | guid: other, id: c.id + 1}
    assert free(c, @first)
    {trap, exile} = {trap(c, @first), exile(c, @first)}
    assert eventually(fn -> hidden?(c, exile) end, @patience)
    # (both players' packets come to this test: the trap bursts for one of them)
    packets = packets_so_far(c.zone, c.guid) ++ packets_so_far(c.zone, other.guid)
    assert told(packets, :server_entity_death_state, trap) == 1
    refute hidden?(other, exile)
    refute hidden?(other, trap)
    assert freed(other) == []

    assert free(other, @first)
    assert eventually(fn -> hidden?(other, exile) end, @patience)
    assert quest(other.id).objectives == [0, 1, 0]
  end

  defp accept(id, objectives \\ [0, 0, 0], state \\ 1),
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
    {at, _, _} = @first

    guid =
      enter(c.zone, connection(),
        id: c.id,
        position: at,
        character: [level: 5],
        health: 5_000_000
      )

    %{c | guid: guid}
  end

  # The trap's use with the client's window (a key tapped fast) won. True when the window came.
  defp free(c, {{x, y, z} = at, _, _}) do
    Instance.player_moved(c.zone, c.guid, {x + 2.0, y, z}, nil)
    unit = unit(c, at)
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
        if spell4_id == @window, do: cast_id, else: window()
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

  # The lines of the Exile freed from the trap (the zone keeps its latest actions only).
  defp said(c, trap) do
    player = c.guid

    for {_, {:say, {:spawned, {:exile, ^player, ^trap}}, {:text_id, id}}} <- actions(c.zone),
        do: id
  end

  defp flat({x, _, z}, {a, _, b}), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)
  defp look(%{entity: e}), do: {e.creature_id, e.display_info, e.outfit_info}

  defp unit(c, at) do
    [u] = creatures_of(c.zone, @trap, at, 1.0)
    u
  end

  defp trap(c, {at, _, _}), do: unit(c, at).entity.guid

  # The Exile everybody sees in the trap.
  defp exiles_at(c, at) do
    for id <- @exiles,
        u <- creatures_of(c.zone, id, at, 3.0),
        u.spawn_def[:only_for] == nil,
        do: u
  end

  defp exile(c, {at, _, _}) do
    [u] = exiles_at(c, at)
    u.entity.guid
  end

  # Those freed, whom this player alone sees.
  defp freed(c) do
    for {_, u} <- state(c.zone).zone_creatures.creatures,
        u.entity.creature_id in @exiles,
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
    do: with(%{id: id} <- script(c.zone, "NaturesUprising"), do: hold_timers(c.zone, id, ms))

  defp map_script(c), do: script(c.zone, "NaturesUprising").name
  defp state(zone), do: :sys.get_state(pid(zone), @patience)
  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
end
