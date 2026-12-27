defmodule BezgelorWorld.Quest.ClosingTheCircuitTest do
  @moduledoc """
  "Power Struggle" (Quest2 4826) and "Closing the Circuit" (4825), Algoroc, outside Exo-Lab 14. GitHub #3602, report 3971:
  Belle's scanbots Rusty and Bolt were gone, so nobody could hand the first in or take the second. #1606, report 2275: who had
  taken the second saw none of its steps begin; here its four units do the four steps in turn.

  A fight with the Eldan Protector Mark II that stood 13 m from them killed both within 20 s, and they never came back.
  What they do is read from a recording of the retail quests (https://www.youtube.com/watch?v=yRHgZK6BuXQ&t=1236).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.AI
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.ClosingTheCircuit, as: Script

  @moduletag timeout: 400_000

  @power_struggle 4826
  @quest 4825
  @last_one_in 4853
  @rusty 23_448
  @bolt 23_449
  @protector 23_850
  # The Eldan Switch, the Damaged Eldan Circuit, the Eldan Control Panel and the Caretaker, in the order of the steps.
  @units [19_369, 19_379, 19_368, 23_593]

  @outside {4837.0, -1071.2, -4219.0}
  # Where the player of report 3971 stood.
  @reported {4820.3, -1071.2, -4224.2}
  @far_off {4760.0, -1071.0, -4200.0}

  setup_all do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 936_000 + System.unique_integer([:positive]),
        scripts: [
          {:creature, @rusty, Script, nil},
          {:quest, @quest, Script.Caretaker, nil}
        ],
        load_timeout: 240_000
      )

    {:ok, zone: zone}
  end

  test "both bots are there for who has taken Power Struggle, until the lab is entered", %{
    zone: zone
  } do
    assert seen(zone, []) == []
    both = [@rusty, @bolt]
    assert seen(zone, [{@power_struggle, :achieved, []}]) == both
    done = {@power_struggle, :completed, []}
    assert seen(zone, [done]) == both
    assert seen(zone, [done, {@quest, :accepted, [0, 0, 0, 0]}]) == both
    circuit = {@quest, :completed, [1, 1, 1, 1]}
    assert seen(zone, [done, {@quest, :achieved, [1, 1, 1, 1]}]) == both
    assert seen(zone, [done, circuit, {@last_one_in, :accepted, [0, 0, 0, 0, 0]}]) == both
    # (Its first step is the lab's corridor.)
    assert seen(zone, [done, circuit, {@last_one_in, :accepted, [1, 0, 0, 0, 0]}]) == []
  end

  test "each stands where Jabbithole's users saw it" do
    for {bot, x, z} <- [{@rusty, 4837, -4219}, {@bolt, 4835, -4218}] do
      assert [%{position: [px, _, pz]}] =
               Enum.filter(DesignedSpawns.for_world(51), &(&1.creature_id == bot))

      assert {trunc(px), trunc(pz)} == {x, z}
    end
  end

  test "the Eldan Protector Mark II is in the lab, not by the bots", %{zone: zone} do
    assert units(zone, @protector, @outside, 60.0) == []

    assert [%{position: [_, y, _]}] =
             Enum.filter(DesignedSpawns.for_world(51), &(&1.creature_id == @protector))

    assert y < -1200
  end

  test "a bot that is killed comes back", %{zone: zone} do
    [%{entity: %{guid: bot, health: health}, spawn_def: spawn_def}] = units(zone, @bolt)
    assert spawn_def.respawn_time_ms == 60_000
    :ok = Instance.update_creature(zone, bot, &put_in(&1, [:spawn_def, :respawn_time_ms], 300))
    {:ok, :killed, _} = Instance.damage_creature(zone, bot, 0, health + 1)

    assert eventually(
             fn -> match?([%{ai: ai}] when ai.state != :dead, units(zone, @bolt)) end,
             10_000
           )
  end

  test "who is placed to give, take in or talk about a quest gives no loot or experience, unless the entry has its own time" do
    placed = DesignedSpawns.all() |> Map.values() |> List.flatten()
    unpaid? = fn s -> s[:no_loot] == true and s[:no_experience] == true end

    assert [_ | _] = leaders = Enum.filter(placed, &(&1.creature_id == 44_963))
    assert Enum.all?(leaders, unpaid?)

    assert [_ | _] = own_time = Enum.filter(placed, &(&1.creature_id == 16_814))
    refute Enum.any?(own_time, unpaid?)
  end

  test "everybody placed to give, take in or talk about a quest comes back when killed" do
    entries =
      for file <- ["designed_spawns.json", "designed_scenery.json"],
          %{"role" => role} = e <- read(file)["spawns"],
          role in ["giver", "receiver", "talk"],
          do: e

    assert length(entries) > 400
    placed = DesignedSpawns.all()

    for e <- entries, e["switch"] == nil do
      place = Enum.map(e["position"], &(&1 * 1.0))

      assert Enum.any?(
               placed[e["world_id"]],
               &(&1.creature_id == e["creature_id"] and &1.position == place and
                   &1.respawn_time_ms >= 60_000)
             ),
             "#{e["role"]} #{e["creature_id"]} of quest #{e["quest_id"]}"
    end

    # What has another reason to go for good keeps its 0.
    assert Enum.any?(placed[51], &(&1.respawn_time_ms == 0))
  end

  test "the four units do the four steps in turn and stay, and the Caretaker speaks at the last two",
       %{zone: zone} do
    {id, guid, conn} = on_the_quest(zone)
    [%{entity: %{guid: caretaker}}] = units(zone, 23_593, @far_off, 120.0)
    since = now()

    for {creature, step} <- Enum.with_index(@units) do
      unit = use_unit(zone, guid, creature)
      want = List.duplicate(1, step + 1) ++ List.duplicate(0, 3 - step)

      assert eventually(fn -> objectives(id) == want end, 8_000),
             inspect({creature, objectives(id)})

      if step == 2,
        do: assert(eventually(fn -> caretaker_since(zone, since) == [199_213] end, 8_000))

      # The recording has each still there once used.
      refute MapSet.member?(Instance.hidden_units(zone, guid), unit),
             "#{creature} is gone for who used it"
    end

    assert eventually(fn -> state(id) == QuestLog.state(:achieved) end, 5_000)
    assert eventually(fn -> caretaker_since(zone, since) == [199_213, 199_214] end, 3_000)
    assert_action(zone, {:timer, {:compiled, ^guid}, 3_500})
    # The player hears both from the Caretaker.
    assert heard(conn, [caretaker]) == {caretaker, text(199_213)}
    assert heard(conn, [caretaker]) == {caretaker, text(199_214)}
  end

  test "who takes the core at once does not hear the Caretaker's first line after its second", %{
    zone: zone
  } do
    {id, guid, _conn} = on_the_quest(zone, [1, 1, 0, 0])
    since = now()
    use_unit(zone, guid, 19_368)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 0] end, 8_000)
    use_unit(zone, guid, 23_593)
    assert eventually(fn -> objectives(id) == [1, 1, 1, 1] end, 8_000)
    Process.sleep(4_500)
    assert List.last(caretaker_since(zone, since)) == 199_214
  end

  test "coming up to them starts a talk of three lines, one before and one after the hand-in", %{
    zone: zone
  } do
    quiet(zone)
    [%{entity: %{guid: rusty}}] = units(zone, @rusty)
    [%{entity: %{guid: bolt}}] = units(zone, @bolt)
    since = now()
    # Who has not taken the quest does not see them.
    arrive(zone, [])
    conn = relay()
    arrive(zone, [{@power_struggle, :achieved, []}], conn)
    # A second player in the first 5 s starts no other.
    arrive(zone, [{@power_struggle, :achieved, []}])

    for {who, line} <- [{rusty, 198_705}, {bolt, 198_706}, {rusty, 198_707}],
        do: assert(heard(conn, [rusty, bolt]) == {who, text(line)})

    assert talk_since(zone, since) == [198_705, 198_706, 198_707]
    [first, second, third] = times(zone, since)
    assert second - first >= 5_900 and third - second >= 5_900
    assert_action(zone, {:timer, {:line, _}, 6_000, _})

    # (Past the millisecond of the last line.)
    Process.sleep(5)
    since = now()
    conn = relay()
    arrive(zone, [{@power_struggle, :completed, []}, {@quest, :achieved, [1, 1, 1, 1]}], conn)

    for {who, line} <- [{rusty, 198_701}, {bolt, 198_702}, {rusty, 198_703}],
        do: assert(heard(conn, [rusty, bolt]) == {who, text(line)})

    assert talk_since(zone, since) == [198_701, 198_702, 198_703]
  end

  test "who comes back to them starts the talk over while the first still runs", %{zone: zone} do
    quiet(zone)
    since = now()
    arrive(zone, [{@power_struggle, :achieved, []}])
    assert eventually(fn -> length(talk_since(zone, since)) == 1 end, 5_000)
    rested(zone)
    arrive(zone, [{@power_struggle, :achieved, []}])
    assert eventually(fn -> length(talk_since(zone, since)) == 6 end, 25_000)

    assert Enum.frequencies(talk_since(zone, since)) == %{
             198_705 => 2,
             198_706 => 2,
             198_707 => 2
           }
  end

  test "Rusty does not speak while he is dead", %{zone: zone} do
    quiet(zone)
    [%{entity: %{guid: rusty, health: health}}] = units(zone, @rusty)
    {:ok, :killed, _} = Instance.damage_creature(zone, rusty, 0, health + 1)
    since = now()
    arrive(zone, [{@power_struggle, :achieved, []}])
    Process.sleep(2_500)
    assert talk_since(zone, since) == []
    send_respawn(zone, rusty)
    assert eventually(fn -> units(zone, @rusty) != [] end, 5_000)
  end

  test "the lines are the client's and the scripts are bound" do
    for id <- [198_701, 198_702, 198_703, 198_705, 198_706, 198_707, 199_213, 199_214],
        do: assert({:ok, <<_, _::binary>>} = BezgelorData.get_text(id))

    assert [{Script, _}] = Registry.lookup(:creature, @rusty)
    assert Enum.any?(Registry.lookup(:quest, @quest), &match?({Script.Caretaker, _}, &1))
  end

  # No talk of an earlier test is under way: the bots have said nothing for longer than lies between two lines.
  defp quiet(zone) do
    assert eventually(fn -> talk_since(zone, now() - 6_500) == [] end, 40_000)
    rested(zone)
  end

  # The rest after the last talk is over.
  defp rested(zone) do
    for %{module: Script, id: id} <- script_list(zone),
        do: :ok = Instance.scripts(zone, {:trigger, id, :on_timer, [:rested, nil]})
  end

  defp said(zone, since, lines) do
    for %{at: at, action: {:say, _who, {:text_id, text}}} <-
          Enum.reverse(Instance.scripts(zone, :log)),
        at >= since,
        text in lines,
        do: {at, text}
  end

  # What the bots said, and what the Caretaker did: a talk of the one may run beside the other.
  defp talk_since(zone, since),
    do: for({_, text} <- said(zone, since, 198_701..198_707), do: text)

  defp caretaker_since(zone, since),
    do: for({_, text} <- said(zone, since, 199_213..199_214), do: text)

  defp times(zone, since), do: for({at, _} <- said(zone, since, 198_701..198_707), do: at)
  # (The zone writes its script log by the wall clock.)
  defp now, do: System.system_time(:millisecond)

  defp on_the_quest(zone, done \\ [0, 0, 0, 0]) do
    id = character([{@power_struggle, :completed, []}, {@quest, :accepted, done}])
    conn = relay()
    guid = enter(zone, conn, id: id, position: @far_off, character: [level: 15, faction_id: 167])
    {id, guid, conn}
  end

  # The player goes to the unit of `creature` and uses it: the unit.
  defp use_unit(zone, guid, creature) do
    [%{entity: %{guid: unit, position: at}}] = units(zone, creature, @far_off, 120.0)
    Instance.update_entity_position(zone, guid, at)
    Instance.activate_unit(zone, guid, unit)
    unit
  end

  defp send_respawn({world, instance}, guid),
    do: send(GenServer.whereis(Instance.via_tuple(world, instance)), {:respawn_creature, guid})

  defp text(id) do
    {:ok, text} = BezgelorData.get_text(id)
    text
  end

  # The next line of one of `speakers` that the player of `conn` is sent in the NPC chat: `{who says it, its text}`.
  defp heard(conn, speakers) do
    assert_receive {:chat, ^conn, data}, 12_000
    r = PacketReader.new(data)
    {:ok, 20, r} = PacketReader.read_bits(r, 14)
    {:ok, _, r} = PacketReader.read_bits(r, 64 + 3 + 14 + 64)
    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_bits(r, 3)
    {:ok, text, r} = PacketReader.read_wide_string(r)
    {:ok, 0, r} = PacketReader.read_bits(r, 5 + 1 + 16)
    {:ok, unit, _} = PacketReader.read_bits(r, 32)
    if unit in speakers, do: {unit, text}, else: heard(conn, speakers)
  end

  # A connection that hands the test its player's chat lines.
  defp relay do
    test = self()
    spawn_link(fn -> relay(test) end)
  end

  defp relay(test) do
    receive do
      {:"$gen_cast", {:send_packet, :server_chat, data}} -> send(test, {:chat, self(), data})
      _ -> :ok
    end

    relay(test)
  end

  defp arrive(zone, quests, conn \\ nil),
    do:
      enter(zone, conn || silent(),
        id: character(quests),
        position: @outside,
        character: [level: 15, faction_id: 167]
      )

  defp units(zone, creature_id, at \\ @outside, range \\ 30.0),
    do: Enum.reject(creatures_of(zone, creature_id, at, range), &AI.dead?(&1.ai))

  defp seen(zone, quests) do
    guid =
      enter(zone, silent(),
        id: character(quests),
        position: @reported,
        character: [level: 15, faction_id: 167]
      )

    hidden = Instance.hidden_units(zone, guid)

    for bot <- [@rusty, @bolt],
        unit <- creatures_of(zone, bot, @reported, 30.0),
        not MapSet.member?(hidden, unit.entity.guid),
        do: bot
  end

  defp read(file),
    do:
      :bezgelor_data
      |> Application.app_dir("priv/data/#{file}")
      |> File.read!()
      |> Jason.decode!()

  # A connection that tells the test nothing.
  defp silent, do: spawn_link(fn -> Process.sleep(:infinity) end)

  defp character(quests) do
    id = 94_800 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for {quest, state, done} <- quests do
      MemoryStore.save_quest(id, %{
        id: quest,
        state: QuestLog.state(state),
        flags: 2,
        objectives: done,
        reset: nil
      })
    end

    id
  end

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])
  defp objectives(id), do: quest(id).objectives
  defp state(id), do: quest(id).state
end
