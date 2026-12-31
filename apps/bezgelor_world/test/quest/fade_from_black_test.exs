defmodule BezgelorWorld.Quest.FadeFromBlackTest do
  @moduledoc """
  Fade from Black (Quest2 6880, Dominion, Ellevar; GitHub #1183, report 1153): "Activate a chamber to release pressure"
  (12603) released nothing. The augmented creature in the cell stayed Friendly To All and stood still, and it could be
  attacked in its cell without the Holding Cell Monitor.

  Played on the captured spawns of the east wing, at the monitor of the cell that holds the Augmented Canimid the report
  names, with the scripts the registry binds to the units.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Registry

  @moduletag timeout: 180_000

  @quest 6880
  @monitor 32_827
  @canimid 32_981
  @augmented [32_981, 32_982, 32_983, 32_984]
  # The monitor of the Canimid's cell, and the Canimid in it.
  @monitor_at {-2835.5, -851.6, -2387.9}
  @canimid_at {-2832.3, -851.6, -2396.2}
  @wings {-2937.0, -851.6, -2373.0}

  @friendly_to_all 219
  @hates_player 218

  # The window (RapidTap), what a failed one does, and the use without a window after two failures.
  @window 36_543
  @shock 66_470
  @second_shock 66_471
  @no_window 66_469
  @started 3
  @yes 1
  @no 0

  # "Inspect augmentation chambers" done: a checklist counts its units.
  @inspected 4

  setup do
    id = 68_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    scripts =
      for creature <- [@monitor | @augmented],
          {module, args} <- Registry.lookup(:creature, creature),
          do: {:creature, [creature], module, args}

    zone =
      start_zone(
        world_id: 22,
        instance_id: 688_000 + System.unique_integer([:positive]),
        scripts: scripts,
        load_timeout: 60_000
      )

    {:ok, id: id, zone: zone}
  end

  defp on_quest(id, objectives, checklist \\ %{}) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: objectives,
      checklist: checklist,
      reset: nil
    })
  end

  defp stand(zone, id) do
    {x, y, z} = @monitor_at

    guid =
      enter(zone, connection(),
        id: id,
        position: {x, y, z + 2.0},
        character: [level: 11, faction_id: 166],
        health: 1_000_000
      )

    collect_packets(300)
    guid
  end

  defp near(zone, creature_id, {x, y, z}, range) do
    # (the height is the captured one, not the rounded one of the attribute)
    assert [unit] =
             Enum.filter(creatures_of(zone, creature_id, {x, y, z}, range + 5.0), fn c ->
               {cx, _, cz} = c.entity.position
               :math.sqrt((cx - x) ** 2 + (cz - z) ** 2) <= range
             end)

    unit
  end

  defp monitor(zone), do: near(zone, @monitor, @monitor_at, 1.0)
  defp canimid(zone), do: near(zone, @canimid, @canimid_at, 1.0).entity.guid

  defp cast_of(data) do
    {:ok, cast_id, _} = PacketReader.read_uint32(PacketReader.new(data))
    cast_id
  end

  defp press(zone, guid), do: Instance.activate_unit(zone, guid, monitor(zone).entity.guid)

  defp answer(zone, guid, answer) do
    cast_id = cast_of(await_spell_start(@window, 5_000))
    Instance.client_side_interaction(zone, guid, cast_id, @started)
    Instance.client_side_interaction(zone, guid, cast_id, answer)
  end

  defp faction(zone, creature), do: Instance.get_creature(zone, creature).spawn_def[:faction1]
  defp ai(zone, creature), do: Instance.get_creature(zone, creature).ai

  defp attacks?(zone, creature, player) do
    ai = ai(zone, creature)
    ai.state == :combat and Map.has_key?(ai.threat_table, player)
  end

  defp quest(id), do: MemoryStore.dump(id).quests[@quest]

  defp release(zone, guid) do
    creature = canimid(zone)
    press(zone, guid)
    answer(zone, guid, @yes)

    assert eventually(fn -> faction(zone, creature) == @hates_player end, 5_000),
           "the monitor did not release the creature of its cell"

    creature
  end

  test "every augmented creature is held in its cell: it cannot be hurt before its monitor is used",
       %{
         id: id,
         zone: zone
       } do
    on_quest(id, [1, @inspected, 0, 0])
    player = stand(zone, id)

    held = Enum.flat_map(@augmented, &creatures_of(zone, &1, @wings, 160.0))
    assert length(held) == 8

    for %{entity: %{guid: creature}} <- held do
      assert {:error, :invulnerable} = damage(zone, creature, player, 50)
      assert faction(zone, creature) == @friendly_to_all
      assert ai(zone, creature).state != :combat
    end

    assert script_errors(zone) == []
  end

  test "the monitor releases the creature of its cell, which attacks, and its death does the quest",
       %{
         id: id,
         zone: zone
       } do
    on_quest(id, [1, @inspected, 0, 0])
    player = stand(zone, id)

    creature = release(zone, player)
    assert eventually(fn -> attacks?(zone, creature, player) end, 3_000)
    assert eventually(fn -> match?(%{objectives: [1, @inspected, 1, 0]}, quest(id)) end, 3_000)

    # Free, it fights like any other of its kind: a unit with a flag left uses none of its own abilities.
    refute Map.has_key?(Instance.get_creature(zone, creature), :script_flags)

    # The other creatures of the zone stay in their cells.
    for augmented <- @augmented,
        %{entity: %{guid: other}} <- creatures_of(zone, augmented, @wings, 160.0),
        other != creature,
        do: assert(faction(zone, other) == @friendly_to_all)

    assert {:ok, :killed, _} = damage(zone, creature, player, 10_000_000)

    assert eventually(fn -> quest(id).state == QuestLog.state(:achieved) end, 3_000),
           "the quest is not achieved: #{inspect(quest(id))}"

    # Its next life begins in the cell.
    assert eventually(fn -> faction(zone, creature) == @friendly_to_all end, 3_000)
    assert script_errors(zone) == []
  end

  test "the last of the four inspections releases nothing", %{id: id, zone: zone} do
    bit = monitor(zone).spawn_def[:quest_checklist_idx]
    others = 0..7 |> Enum.reject(&(&1 == bit)) |> Enum.take(3)
    on_quest(id, [1, 3, 0, 0], %{1 => Enum.sum(for(b <- others, do: Integer.pow(2, b)))})
    player = stand(zone, id)

    press(zone, player)

    assert eventually(fn -> quest(id).objectives == [1, @inspected, 0, 0] end, 10_000),
           "the inspection did not count: #{inspect(quest(id))}"

    creature = canimid(zone)
    assert faction(zone, creature) == @friendly_to_all
    assert {:error, :invulnerable} = damage(zone, creature, player, 50)
    assert script_errors(zone) == []
  end

  test "a creature whose fight ends goes back into its cell, and the monitor releases it again",
       %{
         id: id,
         zone: zone
       } do
    on_quest(id, [1, @inspected, 0, 0])
    player = stand(zone, id)
    creature = release(zone, player)
    assert eventually(fn -> attacks?(zone, creature, player) end, 3_000)

    # The player is gone: it has no one to fight.
    {x, y, z} = @monitor_at
    Instance.player_moved(zone, player, {x + 1_500.0, y, z}, {0.0, 0.0, 0.0})

    assert eventually(fn -> faction(zone, creature) == @friendly_to_all end, 30_000),
           "still free: #{inspect(ai(zone, creature).state)}"

    assert {:error, :invulnerable} = damage(zone, creature, player, 50)

    # "Activate a chamber" is done; the monitor still works for "Kill the Augmented creature".
    Instance.player_moved(zone, player, {x, y, z + 2.0}, {0.0, 0.0, 0.0})
    collect_packets(300)
    assert ^creature = release(zone, player)
    assert eventually(fn -> attacks?(zone, creature, player) end, 3_000)
    assert script_errors(zone) == []
  end

  test "the monitor used is still there for a player who was chased off and comes back", %{
    id: id,
    zone: {world_id, instance_id} = zone
  } do
    on_quest(id, [1, @inspected, 0, 0])
    player = stand(zone, id)
    monitor = monitor(zone).entity.guid
    {x, y, z} = @monitor_at

    # The player's connection: what the zone tells it, then the view sync at a place.
    told = fn session ->
      Enum.reduce(connection_messages(), session, fn message, session ->
        {:noreply, %{session_data: session}} =
          BezgelorProtocol.Connection.handle_info(message, %{session_data: session})

        session
      end)
    end

    at = fn session, position ->
      BezgelorProtocol.CreatureView.maybe_sync(%{
        session_data:
          session |> Map.put(:entity, %{position: position}) |> Map.put(:last_view_sync, nil)
      }).session_data
    end

    session =
      %{world_id: world_id, instance_id: instance_id, visible_creatures: MapSet.new()}
      |> told.()
      |> at.(@monitor_at)

    assert monitor in session.visible_creatures

    release(zone, player)
    assert eventually(fn -> match?(%{objectives: [1, @inspected, 1, 0]}, quest(id)) end, 3_000)

    # A used unit goes at once, or 2 s later when the client has a look for it as done.
    refute_receive {:connection_message, {tag, ^monitor}}
                   when tag in [:hide_creature, :hide_creature_later],
                   2_500

    refute monitor in Instance.hidden_units(zone, player)

    session = session |> told.() |> at.({x + 400.0, y, z})
    refute monitor in session.visible_creatures
    session = at.(session, @monitor_at)
    assert monitor in session.visible_creatures
  end

  # What the zone sent the player's connection besides packets, oldest first.
  defp connection_messages do
    receive do
      {:connection_message, {tag, _} = message}
      when tag in [:hide_creature, :hide_creature_later, :unhide_creature] ->
        [message | connection_messages()]
    after
      0 -> []
    end
  end

  test "a failed window shocks the player; after the second the monitor needs no window", %{
    id: id,
    zone: zone
  } do
    on_quest(id, [1, @inspected, 0, 0])
    player = stand(zone, id)
    creature = canimid(zone)

    press(zone, player)
    answer(zone, player, @no)
    await_spell_start(@shock, 3_000)
    assert faction(zone, creature) == @friendly_to_all

    press_when_up(zone, player, @window)
    answer(zone, player, @no)
    await_spell_start(@second_shock, 3_000)
    assert faction(zone, creature) == @friendly_to_all

    press_when_up(zone, player, @no_window)

    assert eventually(fn -> faction(zone, creature) == @hates_player end, 10_000),
           "the monitor without a window did not release the creature"

    assert script_errors(zone) == []
  end

  # The shock knocks the player down for 4 s (CCStateSet 8), in which nothing can be used.
  defp press_when_up(zone, player, spell4_id) do
    assert eventually(fn -> up?(zone, player) end, 8_000), "still down"
    press(zone, player)

    if spell4_id == @no_window,
      do: await_spell_start(@no_window, 3_000)
  end

  defp up?({zone_id, instance_id}, player) do
    state = :sys.get_state(Instance.via_tuple(zone_id, instance_id))

    (state.player_info[player][:auras] || %{})
    |> Enum.all?(fn {_, aura} -> Map.get(aura, :cc_state) == nil end)
  end
end
