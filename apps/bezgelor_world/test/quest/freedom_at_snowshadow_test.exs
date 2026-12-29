defmodule BezgelorWorld.Quest.FreedomAtSnowshadowTest do
  @moduledoc """
  "Freedom at Snowshadow" (5315, Junction Snowshadow Cave in Whitevale, #3996) as a recording of the retail quest shows it
  (`BezgelorWorld.Scripts.FreedomAtSnowshadow`): each of the three cages is hacked, stays there with its field out, and its
  prisoner stands outside, thanks the player and runs off.
  """
  use BezgelorWorld.ScriptCase, async: false

  # A zone of world 51 can take up to a minute to load on a loaded machine, and the setup counts in the test's time.
  @moduletag timeout: 180_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Context

  @quest 5315
  @cage 20_427
  @prisoner 20_426
  # The captured cage and the two designed ones.
  @captured {5886.02, -953.101, -163.305}
  @second {5899.805, -952.605, -144.358}
  @third {5950.71, -950.842, -175.349}
  @middle {5905.0, -954.0, -160.0}
  @lines [177_514, 177_515, 177_516, 177_517, 177_518]
  @patience 30_000

  setup do
    id = 87_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 900_000 + System.unique_integer([:positive]),
        # (as on a live server)
        scripts: nil,
        load_timeout: 240_000
      )

    accept(id)
    conn = connection()
    guid = enter(zone, conn, id: id, position: @middle, character: [level: 25], health: 5_000_000)
    {:ok, id: id, zone: zone, guid: guid, conn: conn}
  end

  test "each of the three cages counts, and the third does the step", c do
    for {at, done} <- [{@second, 1}, {@third, 2}, {@captured, 3}] do
      assert hack(c, at)

      assert eventually(fn -> objectives(c.id) == [done] end, @patience),
             inspect(objectives(c.id))
    end

    assert quest(c.id).state == 2
    assert script_errors(c.zone) == []
  end

  test "a player who has the captured one done finishes with the other two", c do
    c = back(c, fn -> accept(c.id, [1], %{0 => 0b100}) end)
    assert hidden?(c, caged(c, @captured))
    refute hidden?(c, caged(c, @second))
    for at <- [@second, @third], do: assert(hack(c, at))
    assert eventually(fn -> quest(c.id).state == 2 end, @patience)
  end

  test "the hacked cage stays before the player and answers no second hack", c do
    for at <- [@second, @captured] do
      assert hack(c, at)
      assert eventually(fn -> hidden?(c, caged(c, at)) end, @patience)

      # A spent unit with a look of its own for done goes 2 s later (`Zone.Instance`, `hide_spent_unit/4`).
      send(pid(c.zone), {:done_look_over, c.guid, cage(c, at)})
      refute hidden?(c, cage(c, at))
      for _ <- 1..2, do: refute(press(c, cage(c, at), 1))
    end

    assert objectives(c.id) == [2]

    # Nor for one who comes back when the server has forgotten the use (a unit's own period, 60 s for a designed one).
    c = back(c, fn -> accept(c.id, [2], %{0 => 0b101}) end)
    refute hidden?(c, cage(c, @second))
    Instance.player_moved(c.zone, c.guid, beside(@second), nil)
    refute press(c, cage(c, @second), 1)
    assert objectives(c.id) == [2]
  end

  test "the prisoner stands outside, thanks the player and runs off", c do
    # (the run starts; what ends it waits to be fired here)
    hold_timers(c.zone, script(c.zone, "FreedomAtSnowshadow").id, 5_000)

    for {at, i} <- Enum.with_index([@captured, @second]) do
      inside = unit(c, @prisoner, at)
      assert hack(c, at)
      assert eventually(fn -> length(freed(c)) == 1 end, @patience)
      [out] = freed(c)

      # On the platform beside the cage, no longer in it, in the looks of the one who was.
      assert Context.distance(out.spawn_position, at) > 2.0
      assert Context.distance(out.spawn_position, at) < 5.0
      {_, y, _} = at
      assert_in_delta elem(out.spawn_position, 1), y, 0.2
      assert out.entity.display_info == inside.entity.display_info
      assert hidden?(c, inside.entity.guid)
      assert Enum.count(thanks(c)) == i + 1

      # Down from the platform (1.3 m and more) and away.
      assert eventually(
               fn ->
                 [out] = freed(c)
                 Context.distance(out.entity.position, at) > 20.0
               end,
               @patience
             )

      trigger(c.zone, map_script(c), :on_timer, [{:gone, {:freed, c.guid, cage(c, at)}}, nil])
      assert eventually(fn -> freed(c) == [] end, @patience)
      # For everybody else the prisoner is in the cage still.
      assert unit(c, @prisoner, at).ai.state != :dead
    end

    assert script_errors(c.zone) == []
  end

  test "of the third prisoner the player has the line alone", c do
    c = back(c, fn -> accept(c.id, [2], %{0 => 0b101}) end)
    assert hack(c, @third)
    await_packet(:server_chat, @patience)
    player = c.guid

    assert [%{channel_type: 20, from_name: "Exile Prisoner", text: line}] =
             for({_, {:packet, ^player, %ServerChat{} = chat}} <- actions(c.zone), do: chat)

    assert line in Enum.map(@lines, &text/1)
    assert quest(c.id).state == 2
    assert freed(c) == []
  end

  test "a dropped quest puts the prisoners back", c do
    hold_timers(c.zone, script(c.zone, "FreedomAtSnowshadow").id, 1)
    assert hack(c, @second)
    assert eventually(fn -> length(freed(c)) == 1 end, @patience)
    Instance.quest_abandon(c.zone, c.guid, @quest)
    assert eventually(fn -> freed(c) == [] and not hidden?(c, caged(c, @second)) end, @patience)

    c = back(c, fn -> accept(c.id) end)
    assert hack(c, @second)
    assert eventually(fn -> objectives(c.id) == [1] end, @patience)
  end

  test "another player's cages are shut, with their prisoners in them", c do
    accept(c.id + 1)
    on_exit(fn -> MemoryStore.reset(c.id + 1) end)
    other = enter(c.zone, connection(), id: c.id + 1, position: @middle, character: [level: 25])
    assert hack(c, @second)
    assert eventually(fn -> hidden?(c, caged(c, @second)) end, @patience)
    refute hidden?(%{c | guid: other}, caged(c, @second))
    assert hack(%{c | guid: other, id: c.id + 1}, @second)
    assert eventually(fn -> objectives(c.id + 1) == [1] end, @patience)
  end

  defp accept(id, objectives \\ [0], checklist \\ %{}),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        checklist: checklist,
        reset: nil
      })

  # Out of the zone and back, with what `meanwhile` made of the quest.
  defp back(c, meanwhile) do
    Instance.leave(c.zone, c.guid)
    _ = Instance.info(c.zone)
    meanwhile.()
    %{c | guid: enter(c.zone, connection(), id: c.id, position: @middle, character: [level: 25])}
  end

  # The cage's hack with the client's window (four colours) won. True when the window came.
  defp hack(c, at) do
    Instance.player_moved(c.zone, c.guid, beside(at), nil)
    eventually(fn -> press(c, cage(c, at), 1) end, 5_000)
  end

  defp beside({x, y, z}), do: {x - 3.0, y, z}

  defp press(c, unit, answer) do
    # (the windows of others are told to this player, too)
    collect_packets(0)
    Instance.activate_unit(c.zone, c.guid, unit, :cast, 1)
    _ = Instance.info(c.zone)

    if cast_id = window() do
      Instance.client_side_interaction(c.zone, c.guid, cast_id, 3)
      Instance.client_side_interaction(c.zone, c.guid, cast_id, answer)
      true
    end
  end

  # The cast of the cage's spell (ServerSpellStart: cast 32, Spell4 18), or nil.
  defp window do
    receive do
      {:sent, :server_spell_start, payload, _} ->
        r = PacketReader.new(payload)
        {:ok, cast_id, r} = PacketReader.read_bits(r, 32)
        {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
        if spell4_id == 43_948, do: cast_id, else: window()
    after
      500 -> nil
    end
  end

  defp text(id) do
    {:ok, text} = BezgelorData.get_text(id)
    text
  end

  defp thanks(c) do
    lines = Enum.map(@lines, &{:text_id, &1})
    for {_, {:say, {:spawned, {:freed, _, _}}, said}} <- actions(c.zone), said == lines, do: said
  end

  defp unit(c, creature_id, at) do
    [u] =
      for u <- creatures_of(c.zone, creature_id, at, 3.0), u.spawn_def[:only_for] == nil, do: u

    u
  end

  defp cage(c, at), do: unit(c, @cage, at).entity.guid
  defp caged(c, at), do: unit(c, @prisoner, at).entity.guid

  # The prisoners outside, whom this player alone sees.
  defp freed(c) do
    for {_, u} <- state(c.zone).zone_creatures.creatures,
        u.entity.creature_id == @prisoner,
        u.spawn_def[:only_for] == c.guid,
        do: u
  end

  defp quest(id), do: Enum.find(MemoryStore.load(id), &(&1.id == @quest))
  defp objectives(id), do: quest(id).objectives

  defp hidden?(c, unit) do
    info = state(c.zone).player_info[c.guid]

    Enum.any?(
      [:script_hidden, :hidden_units, :gated_units],
      &MapSet.member?(info[&1] || MapSet.new(), unit)
    )
  end

  defp map_script(c), do: script(c.zone, "FreedomAtSnowshadow").name

  defp state(zone), do: :sys.get_state(pid(zone), @patience)
  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
end
