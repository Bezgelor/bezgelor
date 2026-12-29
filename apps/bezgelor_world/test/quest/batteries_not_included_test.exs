defmodule BezgelorWorld.Quest.BatteriesNotIncludedTest do
  @moduledoc """
  "Batteries Not Included" (9585, the Corrupted Laboratory's quest), its second step: the Tech-Cache Mu (63661) stands in
  a room over the Bio-Mech Facility of Grimvault (world 1061) that only a Teleport Console leads to (63668, a designed
  spawn). The console asks for a code, which the client checks itself; its answer opens the way. The clues to the codes stand
  by what they open (`Scripts.TechCacheClues`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Names, Store}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.TechCacheClues

  @quest 9585
  @console 63_668
  @tech_cache_mu 63_661
  # Where the console sets a player down (WorldLocation2 46843), and where the console there brings them back (46844).
  @room {-889.3, -295.2, -4130.5}
  @pad {-1347.6, -1117.8, -3909.4}
  @alpha {1855.4, -936.8, -2207.1}
  @omega {3332.3, -905.9, -6715.2}

  setup do
    id = 62_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 1061,
        instance_id: 720_000 + System.unique_integer([:positive]),
        load_timeout: 60_000,
        scripts: [{:creature, [63_737, 63_739, 63_740, 63_741], TechCacheClues, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp console(zone) do
    assert [console] = creatures_of(zone, @console, @pad, 4.0)
    console.entity
  end

  defp info(zone, guid),
    do: :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1))).player_info[guid]

  defp answer(zone, guid, response) do
    r = BezgelorProtocol.PacketReader.new(await_packet(:server_spell_start))
    {:ok, cast_id, _} = BezgelorProtocol.PacketReader.read_uint32(r)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, response)
  end

  test "the console is there for who looks for the caches, and the right code takes them to the one over the facility",
       %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: @pad, character: [level: 50])
    %{guid: console} = console(zone)
    assert console in info(zone, guid).gated_units

    assert {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
    assert {:ok, _} = Instance.quest_command(zone, guid, {:step, @quest, 1})
    assert eventually(fn -> console not in info(zone, guid).gated_units end, 2_000)
    collect_packets(100)

    # A wrong code (the client answers "failure") leads nowhere.
    Instance.activate_unit(zone, guid, console)
    answer(zone, guid, 0)
    refute_receive {:teleport_to, _}, 2_000

    Instance.activate_unit(zone, guid, console)
    answer(zone, guid, 1)
    assert_receive {:teleport_to, %{position: {x, y, z} = room}}, 4_000
    {rx, ry, rz} = @room
    assert abs(x - rx) < 0.5 and abs(y - ry) < 0.5 and abs(z - rz) < 0.5

    # The cache is there, and counts as the second of the three.
    Instance.player_moved(zone, guid, room, nil)
    assert [%{entity: cache}] = creatures_of(zone, @tech_cache_mu, room, 30.0)
    Instance.player_moved(zone, guid, cache.position, nil)
    Instance.activate_unit(zone, guid, cache.guid)

    assert eventually(
             fn ->
               Bitwise.band(
                 Map.get(info(zone, guid).quests.quests[@quest], :checklist, %{})[1] || 0,
                 2
               ) != 0
             end,
             5_000
           )
  end

  # The code of the keypad an activate spell opens (Spell4Base clientSideInteractionId, its threshold).
  defp code(spell4_id) do
    {:ok, %{base_spell_id: base}} = Store.get(:spells, spell4_id)
    {:ok, %{clientSideInteractionId: id}} = Store.get_spell4_base(base)
    {:ok, %{threshold: code}} = Store.get_client_side_interaction(id)
    code
  end

  defp line(fragment), do: Names.text(TechCacheClues.fragments()[fragment])

  test "each fragment says the code of the keypad it stands by" do
    "TRANSMIT: " <> letters = line(63_737)

    keys = %{
      "ABC" => 2,
      "DEF" => 3,
      "GHI" => 4,
      "JKL" => 5,
      "MNO" => 6,
      "PQRS" => 7,
      "TUV" => 8,
      "WXYZ" => 9
    }

    dialled =
      for letter <- String.graphemes(letters),
          {on_key, digit} <- keys,
          String.contains?(on_key, letter),
          do: digit

    assert Integer.undigits(dialled) == code(72_881)

    colours =
      Regex.scan(~r/\d+/, line(63_741)) |> List.flatten() |> Enum.map(&String.to_integer/1)

    assert length(colours) == 12 and Enum.sum(colours) == code(73_231)

    assert line(63_740) =~ "SEQUENCE PROGRESSIVE CRYSTAL"

    crystals =
      for creature <- [63_663, 63_664, 63_665, 63_736] do
        {:ok, %{localizedTextIdName: name}} = Store.get_creature_full(creature)
        "Crystal " <> number = Names.text(name)
        String.to_integer(number)
      end

    assert crystals == [2, 12, 72, 432]
    assert List.last(crystals) * 6 == code(73_232)
  end

  test "the reasons the data gives for the clues' places name their texts and do not repeat them" do
    %{"spawns" => spawns} =
      :bezgelor_data
      |> Application.app_dir("priv/data/designed_spawns.json")
      |> File.read!()
      |> Jason.decode!()

    for {creature, text_id} <- TechCacheClues.fragments() do
      assert [%{"basis" => basis}] = Enum.filter(spawns, &(&1["creature_id"] == creature))
      assert basis =~ "text #{text_id}"

      words = List.flatten(Regex.scan(~r/\b[A-Z]{4,}\b/, line(creature)))
      assert words != []
      refute Enum.any?(words, &(basis =~ &1))
    end
  end

  test "the clues stand by the caches for who is on the step, and tell who analyzes them", %{
    id: id,
    zone: zone
  } do
    guid = enter(zone, connection(), id: id, position: @pad, character: [level: 50])

    clue = fn creature, near, range ->
      assert [%{entity: unit}] = creatures_of(zone, creature, near, range)
      unit
    end

    fragments = [
      {63_737, clue.(63_737, @alpha, 5.0)},
      {63_741, clue.(63_741, @pad, 6.0)},
      {63_740, clue.(63_740, @omega, 30.0)}
    ]

    notes = clue.(63_739, @pad, 6.0)
    corpse = clue.(63_747, @pad, 6.0)
    crystals = for creature <- [63_663, 63_664, 63_665, 63_736], do: clue.(creature, @omega, 18.0)
    all = Enum.map(fragments, &elem(&1, 1)) ++ [notes, corpse | crystals]
    assert Enum.all?(all, &(&1.guid in info(zone, guid).gated_units))

    assert {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
    assert {:ok, _} = Instance.quest_command(zone, guid, {:step, @quest, 1})

    assert eventually(
             fn -> not Enum.any?(all, &(&1.guid in info(zone, guid).gated_units)) end,
             2_000
           )

    for {creature, %{guid: unit, position: at}} <- fragments do
      said = TechCacheClues.fragments()[creature]
      Instance.player_moved(zone, guid, at, nil)
      Instance.activate_unit(zone, guid, unit)
      assert_action(zone, {:whisper, ^unit, ^guid, {:text_id, ^said}}, 5_000)
    end

    Instance.player_moved(zone, guid, notes.position, nil)
    Instance.activate_unit(zone, guid, notes.guid)

    assert <<596_881::little-32, _::binary>> =
             await_packet(:server_story_panel_custom_show, 5_000)
  end
end
