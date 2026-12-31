defmodule BezgelorWorld.Scripts.AutomatedDemolitionTest do
  @moduledoc """
  Automated Demolition (4771, First Strike Mine, Algoroc), player reports 1118, 1302, 1304, 1318:
  the Demolition Bot (Item2 12452, Spell4 26699, a RavelSignal only) did nothing and "Use the
  Demolition Bot ... to destroy Loftite Formations" (6603) stayed at 0/3.
  `BezgelorWorld.Scripts.AutomatedDemolition` now brings the bot to the nearest Loftite Formation
  (Creature2 17581) and counts it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.AutomatedDemolition
  alias BezgelorWorld.Zone.Instance

  @quest 4771
  @bot 17_573
  @formation 17_581
  # The formation at the mine's first chamber (spawn at 4032.0 -1089.3 -3694.8), and where the player
  # of report 1318 stood by it, 3.5 m away.
  @formation_at {4032.011, -1089.253, -3694.844}
  @by_it {4029.5, -1089.9, -3692.4}
  # The mine's entrance hall, 60 m from any formation.
  @far {3978.5, -1044.5, -3880.0}
  # Where the player of report 2309 stood (GitHub #1724): 15.5 m from that formation, the nearest.
  @report_2309 {4031.8, -1087.5, -3679.4}

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    {:ok, id: id}
  end

  defp progress(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives]) |> hd()

  defp in_mine(id, at) do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 840_000 + System.unique_integer([:positive]),
        scripts: [{:spell, [26_699], AutomatedDemolition, nil}]
      )

    guid =
      enter(zone, connection(), id: id, position: at, character: [level: 12], health: 100_000)

    collect_packets(200)
    {zone, guid}
  end

  # The item's use: its ItemSpecial's spell cast through the zone's normal path.
  defp use_bot(zone, guid, at) do
    request = %{spell4_id: 26_699, tier: 1, target_id: 0, client_cast_id: 0, position: at}
    assert :started = Instance.use_item(zone, guid, request, 0, %{})
  end

  # The same once the spell's 5 s cooldown lets it.
  defp use_bot_again(zone, guid, at) do
    request = %{spell4_id: 26_699, tier: 1, target_id: 0, client_cast_id: 0, position: at}
    assert eventually(fn -> Instance.use_item(zone, guid, request, 0, %{}) == :started end, 8_000)
  end

  # The system lines the player's chat gets within `ms` that speak of the Demolition Bot.
  defp bot_lines(ms) do
    for {:server_chat, payload} <- collect_packets_for(ms),
        line = chat_line(payload),
        line =~ "Demolition Bot",
        do: line
  end

  defp chat_line(payload) do
    {:ok, _channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
    {:ok, _id, r} = PacketReader.read_bits(r, 64)
    {:ok, _flags, r} = PacketReader.read_bits(r, 3)
    {:ok, _realm, r} = PacketReader.read_bits(r, 14)
    {:ok, _from, r} = PacketReader.read_bits(r, 64)
    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, line, _} = PacketReader.read_wide_string(r)
    line
  end

  test "the bot comes to the Loftite Formation beside the player and the formation counts", %{
    id: id
  } do
    {zone, guid} = in_mine(id, @by_it)
    use_bot(zone, guid, @by_it)

    # The bot appears between the formation and the player.
    assert eventually(fn -> creatures_of(zone, @bot, @formation_at, 5.0) != [] end, 4_000)
    assert eventually(fn -> progress(id) == 1 end, 6_000)
    # And goes once it has done its work.
    assert eventually(fn -> creatures_of(zone, @bot, @formation_at, 5.0) == [] end, 6_000)
  end

  test "the same formation counts once", %{id: id} do
    {zone, guid} = in_mine(id, @by_it)
    use_bot(zone, guid, @by_it)
    assert eventually(fn -> progress(id) == 1 end, 6_000)

    # After the spell's 5 s cooldown, at the same spot: no other formation is in reach.
    Process.sleep(3_500)
    use_bot(zone, guid, @by_it)
    Process.sleep(4_500)
    assert progress(id) == 1
  end

  test "with no formation in reach nothing comes and nothing counts", %{id: id} do
    {zone, guid} = in_mine(id, @far)
    use_bot(zone, guid, @far)

    Process.sleep(4_500)
    assert creatures_of(zone, @bot, @far, 30.0) == []
    assert progress(id) == 0
  end

  test "a use with no formation within 10 m tells the player to move closer (#1724)", %{id: id} do
    for at <- [@report_2309, @far] do
      {zone, guid} = in_mine(id, at)
      use_bot(zone, guid, at)

      # One line, once the 1.5 s cast is done, and no bot.
      assert [line] = bot_lines(4_000)
      assert line =~ "within #{round(AutomatedDemolition.reach())} m"
      assert creatures_of(zone, @bot, at, 30.0) == []
      assert progress(id) == 0
    end
  end

  test "a use at a formation the bot has destroyed says so, and a use that works says nothing (#1724)",
       %{id: id} do
    {zone, guid} = in_mine(id, @by_it)
    use_bot(zone, guid, @by_it)
    assert bot_lines(7_000) == []
    assert progress(id) == 1

    # The 5 s cooldown of the spell is over.
    use_bot(zone, guid, @by_it)
    assert [line] = bot_lines(4_000)
    assert line =~ "already destroyed"
    assert progress(id) == 1
  end

  test "a formation counts again for the quest abandoned and taken again (#1724)", %{id: id} do
    {zone, guid} = in_mine(id, @by_it)
    use_bot(zone, guid, @by_it)
    assert eventually(fn -> progress(id) == 1 end, 6_000)

    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> not Map.has_key?(MemoryStore.dump(id).quests, @quest) end, 3_000)
    assert {:ok, {:added, @quest, _}} = Instance.quest_command(zone, guid, {:add, @quest})
    assert eventually(fn -> Map.has_key?(MemoryStore.dump(id).quests, @quest) end, 3_000)
    assert progress(id) == 0

    use_bot_again(zone, guid, @by_it)
    assert eventually(fn -> progress(id) == 1 end, 6_000)
    assert script_errors(zone) == []
  end

  test "a formation counts again once its record in the quest log has run out (#1724)", %{id: id} do
    {zone, guid} = in_mine(id, @by_it)
    use_bot(zone, guid, @by_it)
    assert eventually(fn -> progress(id) == 1 end, 6_000)

    # As if the use were an hour ago (a record holds for the unit's respawn time).
    {world_id, instance_id} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      update_in(state.player_info[guid].quests.quests[@quest].used_units, fn [_ | _] = used ->
        for {objective, unit, at} <- used, do: {objective, unit, at - 3_600_000}
      end)
    end)

    use_bot_again(zone, guid, @by_it)
    assert eventually(fn -> progress(id) == 2 end, 6_000)
  end

  test "with the three formations done the bot says nothing (#1724)", %{id: id} do
    MemoryStore.save_quest(id, %{id: @quest, state: 2, flags: 2, objectives: [3], reset: nil})
    {zone, guid} = in_mine(id, @far)
    use_bot(zone, guid, @far)
    assert bot_lines(4_000) == []
  end

  test "the script is bound to the Demolition Bot's spell" do
    assert Enum.any?(Registry.lookup(:spell, 26_699), &match?({AutomatedDemolition, _}, &1))
  end

  test "three formations complete the step" do
    {:ok, info} = BezgelorWorld.Quest.Info.get(@quest)
    assert [%{id: 6603} = objective] = info.objectives
    assert BezgelorWorld.Quest.Info.max_progress(objective) == 3
  end
end
