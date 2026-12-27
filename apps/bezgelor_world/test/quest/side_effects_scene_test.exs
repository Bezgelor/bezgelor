defmodule BezgelorWorld.Quest.SideEffectsSceneTest do
  @moduledoc """
  "Side Effects" (8076 Exile, 7752 Dominion), GitHub #3164, on Wilderrun's own spawns (world 22): the one Researcher Anton
  (58772) gives up instead of dying, and two Containment Specialists take him away (`Scripts.SideEffects`).
  """
  use BezgelorWorld.ScriptCase, async: false

  # (the load of world 22 and a scene of 22 s: on a busy machine that takes a while)
  @moduletag timeout: 300_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.SideEffects

  @anton 58_772
  # Researcher Anton of "Reckless Research" (8077), in the forcefield of Research Camp Echo.
  @other_anton 58_789
  @place {2082.295, -762.3344, -4318.049}
  @health 20_449
  @exiles [58_980, 58_983]
  @dominion [59_173, 59_174]
  @pages [562_825, 562_835, 562_837, 562_842]
  # For what has to come; nothing else brings it.
  @long 30_000

  setup do
    id = 83_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 881_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts: [{:map, :all, SideEffects, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  for {quest, faction, specialists, lines} <- [
        {8076, 167, @exiles, [560_160, 563_479, 560_344, 560_394, 640_268, 560_393]},
        {7752, 166, @dominion, [560_160, 563_479, 563_007, 563_010, 640_268, 563_008]}
      ] do
    test "#{quest}: he gives up, the specialists of the player's side come, and take him away", %{
      id: id,
      zone: zone
    } do
      quest = unquote(quest)
      guid = join(zone, id, quest, unquote(faction), [0, 0, 0, 0])

      # One Anton, as captured, and not the other quest's.
      assert [%{entity: %{guid: anton, level: 38, max_health: @health}}] = antons(zone)
      assert creatures_of(zone, @other_anton, @place, 60.0) == []

      damage(zone, anton, guid, 100)
      assert objectives(id, quest) == [0, 0, 0, 0]
      damage(zone, anton, guid, @health * 3)

      # He lives, whole, and only the first step is done; nobody can hurt him any more.
      assert eventually(
               fn -> match?([%{entity: %{guid: ^anton, health: @health}}], antons(zone)) end,
               3_000
             )

      assert eventually(fn -> objectives(id, quest) == [1, 0, 0, 0] end, 3_000)
      damage(zone, anton, guid, @health * 3)
      assert [%{entity: %{health: @health}, ai: %{state: state}}] = antons(zone)
      refute state == :combat

      # What is said, in this order, by whom he is taken away.
      assert said_in_order(unquote(lines)) == unquote(lines)
      assert objectives(id, quest) == [1, 0, 0, 0]
      for creature <- unquote(specialists), do: assert([_] = near(zone, creature, 8.0))

      for creature <- (@exiles ++ @dominion) -- unquote(specialists),
          do: assert(near(zone, creature, 80.0) == [])

      assert eventually(fn -> objectives(id, quest) == [1, 1, 0, 0] end, @long)
      assert eventually(fn -> antons(zone) == [] end, 5_000)
      for creature <- unquote(specialists), do: assert(near(zone, creature, 80.0) == [])
      refute_packet(:server_experience_gained)

      # The lightning was kept on him, and is over with him.
      sent = for {_, {:visual_effect, _, 34_225, _}} <- actions(zone), do: :lightning
      assert length(sent) >= 3
      assert_action(zone, {:cancel_timer, :lightning}, 2_000)
      assert_action(zone, {:timer, :return, 60_000}, 2_000)

      # He is back, to be fought, and only once.
      trigger(zone, "SideEffects", :on_timer, [:return, nil])
      assert eventually(fn -> match?([_], antons(zone)) end, 3_000)
      trigger(zone, "SideEffects", :on_timer, [:return, nil])
      assert [%{entity: %{guid: back}}] = antons(zone)
      damage(zone, back, guid, 100)
      assert eventually(fn -> match?([%{ai: %{state: :combat}}], antons(zone)) end, 3_000)
      assert script_errors(zone) == []
    end
  end

  test "both sides at once: each has its own specialists and both steps; who leaves before the end has the first alone",
       %{
         id: id,
         zone: zone
       } do
    [other, gone, late] = [id + 500_000, id + 600_000, id + 700_000]
    on_exit(fn -> Enum.each([other, gone, late], &MemoryStore.reset/1) end)
    guid = join(zone, id, 8076, 167, [0, 0, 0, 0])
    second = join(zone, other, 7752, 166, [0, 0, 0, 0])
    third = join(zone, gone, 8076, 167, [0, 0, 0, 0])
    [%{entity: %{guid: anton}}] = antons(zone)

    for player <- [second, third, guid], do: damage(zone, anton, player, 100)
    damage(zone, anton, guid, @health * 3)

    assert eventually(fn -> objectives(gone, 8076) == [1, 0, 0, 0] end, 3_000)
    Instance.leave(zone, third)

    assert eventually(
             fn -> Enum.all?(@exiles ++ @dominion, &match?([_], near(zone, &1, 40.0))) end,
             @long
           )

    # Neither side sees or hears the other's.
    unit = fn creature -> hd(near(zone, creature, 40.0)).entity.guid end
    [exiles, dominion] = for ids <- [@exiles, @dominion], do: Enum.map(ids, unit)
    for u <- exiles, do: refute(MapSet.member?(Instance.hidden_units(zone, guid), u))
    for u <- dominion, do: assert(MapSet.member?(Instance.hidden_units(zone, guid), u))
    for u <- dominion, do: refute(MapSet.member?(Instance.hidden_units(zone, second), u))
    for u <- exiles, do: assert(MapSet.member?(Instance.hidden_units(zone, second), u))

    # Nor does who comes in the middle of it.
    late = join(zone, late, 7752, 166, [0, 0, 0, 0])
    # (as every entry into the world does: the camp's WorldZone)
    Instance.zone_entered(zone, late, 2771)

    assert eventually(
             fn -> MapSet.subset?(MapSet.new(exiles), Instance.hidden_units(zone, late)) end,
             3_000
           )

    for u <- dominion, do: refute(MapSet.member?(Instance.hidden_units(zone, late), u))

    assert eventually(
             fn ->
               objectives(id, 8076) == [1, 1, 0, 0] and objectives(other, 7752) == [1, 1, 0, 0]
             end,
             @long
           )

    assert objectives(gone, 8076) == [1, 0, 0, 0]
    assert script_errors(zone) == []
  end

  test "who left before the hand-over gets it in another fight", %{id: id, zone: zone} do
    guid = join(zone, id, 8076, 167, [1, 0, 4, 4])
    [%{entity: %{guid: anton}}] = antons(zone)
    damage(zone, anton, guid, @health * 3)
    assert eventually(fn -> match?(%{state: 2}, quest(id, 8076)) end, @long)
    assert script_errors(zone) == []
  end

  test "the four pages lie where the other side's do, and show their texts by how many were read",
       %{
         id: id,
         zone: zone
       } do
    guid = join(zone, id, 8076, 167, [0, 0, 0, 0])

    places = fn creature ->
      for %{entity: e} <- creatures_of(zone, creature, @place, 60.0), do: e.position
    end

    exile = Enum.sort(places.(48_498))
    assert length(exile) == 4

    for {{x, y, z}, {cx, cy, cz}} <- Enum.zip(exile, Enum.sort(places.(48_500))) do
      assert_in_delta x, cx, 0.01
      assert_in_delta y, cy, 0.01
      assert_in_delta z, cz, 0.01
    end

    for {text_id, page} <- Enum.zip(@pages, creatures_of(zone, 48_498, @place, 60.0)) do
      Instance.activate_unit(zone, guid, page.entity.guid)
      # In the window below the character (type 3), for 6 s.
      assert panel(5_000) == {text_id, 3, 6_000}
    end

    assert [0, 0, 4, _] = objectives(id, 8076)
    assert script_errors(zone) == []
  end

  test "bound to world 22, and the only one to do its four steps" do
    assert {SideEffects, nil} in BezgelorWorld.Script.Registry.lookup(:map, 22)

    for id <- [15_927, 18_007, 15_931, 14_316],
        do: assert(BezgelorWorld.Script.Registry.owned_objective?(id))

    assert SideEffects.return_ms() == 60_000
    # The camp's own Anton of "Reckless Research" stays where he was.
    refute Enum.any?(
             DesignedSpawns.for_world(22),
             &(&1.creature_id == @other_anton and near_place?(&1.position))
           )
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp quest(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest])
  defp objectives(id, quest), do: quest(id, quest).objectives

  defp join(zone, id, quest, faction, objectives) do
    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    {x, y, z} = @place

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 3.0, y, z},
        character: [level: 39, faction_id: faction],
        health: 1_000_000
      )

    collect_packets(200)
    guid
  end

  defp antons(zone),
    do:
      zone
      |> creatures_of(@anton, @place, 60.0)
      |> Enum.filter(&(&1.entity.health > 0 and &1.ai.state != :dead))

  defp near(zone, creature, range), do: creatures_of(zone, creature, @place, range)

  defp near_place?([x, y, z]), do: near_place?({x, y, z})

  defp near_place?({x, _, z}) do
    {px, _, pz} = @place
    :math.sqrt((x - px) ** 2 + (z - pz) ** 2) < 60.0
  end

  # The lines of `text_ids` in the order they are said, until all were (or `@long` is over).
  defp said_in_order(text_ids) do
    texts = for id <- text_ids, {:ok, text} <- [BezgelorData.get_text(id)], do: {text, id}
    collect_said(texts, [], System.monotonic_time(:millisecond) + @long)
  end

  defp collect_said([], said, _deadline), do: Enum.reverse(said)

  defp collect_said(texts, said, deadline) do
    receive do
      {:sent, :server_chat, data, _verdict} ->
        case List.keytake(texts, chat_text(data), 0) do
          {{_, id}, rest} -> collect_said(rest, [id | said], deadline)
          nil -> collect_said(texts, said, deadline)
        end
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> Enum.reverse(said)
    end
  end

  # The next story panel: its text, type and time (ServerStoryPanelCustomShow: the LocalizedText and a random line 32 bits
  # each, 8 bits for the number of actors, a sound, the type, the time).
  defp panel(ms) do
    receive do
      {:sent, :server_story_panel_custom_show, data, _verdict} ->
        {[text_id, _line, 0, _sound, type, duration], _} =
          Enum.map_reduce([32, 32, 8, 32, 32, 32], PacketReader.new(data), fn bits, r ->
            {:ok, value, r} = PacketReader.read_bits(r, bits)
            {value, r}
          end)

        {text_id, type, duration}
    after
      ms -> nil
    end
  end

  # ServerChat's text: channel 14 bits, chat id 64, three flags, the sender's realm 14 and id 64, name and realm (wide
  # strings), presence 3, then the text.
  defp chat_text(data) do
    r =
      Enum.reduce([14, 64, 3, 14, 64], PacketReader.new(data), fn bits, r ->
        {:ok, _, r} = PacketReader.read_bits(r, bits)
        r
      end)

    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _} = PacketReader.read_wide_string(r)
    text
  end
end
