defmodule BezgelorWorld.Script.WorldBossEventTest do
  @moduledoc """
  A world boss's public event and the boss belong together (`BezgelorWorld.Scripts.WorldBoss`): an event nobody
  is in ends quietly after its idle time (three minutes), but a boss who has landed stands until somebody
  defeats her or a week has passed, so her event waits with her. Whoever comes later is in the event, and the
  kill completes it.

  The idle time is a second here, and the arrival a fifth of one; everything else is the data's.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias Bezgelor.Events.TestHelpers, as: Events
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.{Commands, Registry}
  alias BezgelorWorld.Scripts.WorldBoss

  @idle_ms 1_000
  # (the idle time and two of the zone's one-second event ticks)
  @long_after 3_500
  @next_tick 1_500
  @character 7_971
  @bystander 7_972
  @winner 7_973
  # Scorched Wings: the teleporter (objective 18150), then "Kill Scorchwing" (17673).
  @scorched_wings 9229

  defmodule Remover do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:take_away, guid, _ctx), do: [{:despawn, guid}]
    def on_signal(_name, _data, _ctx), do: :ok
  end

  defp boss(slug), do: %{Map.fetch!(Registry.world_bosses(), slug) | arrival_ms: 200}

  defp boss_zone(boss, scripts \\ []) do
    definition = Map.put(Definitions.get(boss.public_event_id), :idle_reset_ms, @idle_ms)
    start_zone(public_events: [definition], scripts: [{:map, :all, WorldBoss, boss} | scripts])
  end

  defp script_name(boss), do: "WorldBoss(#{boss.slug})"
  defp signal(zone, boss, name), do: :ok = trigger(zone, script_name(boss), :on_signal, [name, %{boss: boss.slug}])

  defp lands(zone, boss) do
    signal(zone, boss, :summon)

    eventually(
      fn ->
        case creatures_of(zone, boss.creature_id, boss.position) do
          [landed] -> landed.entity.guid
          _ -> nil
        end
      end,
      5_000
    ) || flunk("#{boss.name} did not land")
  end

  defp comes(zone, {x, y, z}, id \\ @character, away \\ 6.0) do
    enter(zone, connection(),
      id: id,
      position: {x + away, y, z},
      login: false,
      health: 50_000_000,
      character: [level: 50, class: 1]
    )
  end

  defp objective(zone, boss),
    do: Map.new(public_events(zone)[boss.public_event_id].objective_states, &{&1.id, &1.status})[boss.kill_objective_id]

  defp hold_scorched_wings do
    MemoryStore.reset(@character)
    on_exit(fn -> MemoryStore.reset(@character) end)
    MemoryStore.save_quest(@character, %{id: @scorched_wings, state: 1, flags: 0, objectives: [1, 0], reset: nil})
  end

  defp assert_kill_counts_for_scorched_wings do
    data = await_packet(:server_quest_objective_update, 3_000)
    {:ok, @scorched_wings, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, 1, r} = PacketReader.read_uint32(r)
    assert {:ok, 1, _} = PacketReader.read_uint32(r)
  end

  test "Scorchwing lands, nobody comes for longer than the idle time, then a player does: the event is there, the kill completes it and pays" do
    boss = boss("scorchwing")
    zone = boss_zone(boss)
    hold_scorched_wings()
    Events.subscribe([:public_event_finished])
    guid = lands(zone, boss)

    Process.sleep(@long_after)
    player = comes(zone, boss.position)
    await_packet(:server_public_event_start, 3_000)

    {:ok, :killed, _} = damage(zone, guid, player, 2_000_000_000)
    await_packet(:server_public_event_end, 3_000)
    # (what pays the event's reward says so; a player of level 50 gets no experience packet)
    assert_receive {:event, :public_event_finished, %{character_id: @character, public_event_id: 855}}, 3_000
    assert %{855 => %{status: :success, objectives: %{5053 => 1}}} = public_events(zone)
    assert script_state(zone, script_name(boss)).phase == :defeated
    assert script_errors(zone) == []
  end

  test "Scorched Wings counts the kill with her event running" do
    boss = boss("scorchwing")
    zone = boss_zone(boss)
    hold_scorched_wings()
    guid = lands(zone, boss)
    player = comes(zone, boss.position)
    await_packet(:server_public_event_start, 3_000)

    {:ok, :killed, _} = damage(zone, guid, player, 2_000_000_000)
    assert_kill_counts_for_scorched_wings()
  end

  test "Scorched Wings counts the kill without her event too" do
    boss = boss("scorchwing")
    zone = boss_zone(boss)
    hold_scorched_wings()
    guid = lands(zone, boss)
    assert :ok = activity(zone, {:stop, boss.public_event_id, :reset})
    player = comes(zone, boss.position)

    {:ok, :killed, _} = damage(zone, guid, player, 2_000_000_000)
    assert_kill_counts_for_scorched_wings()
  end

  test "every world boss: the event waits with the boss, the kill objective still open" do
    bosses = Registry.world_bosses() |> Map.keys() |> Enum.map(&boss/1)
    assert length(bosses) == 13

    landed =
      for boss <- bosses do
        zone = boss_zone(boss)
        lands(zone, boss)
        {boss, zone}
      end

    Process.sleep(@long_after)

    gone =
      for {boss, zone} <- landed,
          event = public_events(zone)[boss.public_event_id],
          event.status != :active or objective(zone, boss) != :active,
          do: {boss.slug, event.status}

    assert gone == []
  end

  test "a long arrival (Renhakul's is five minutes) keeps its event while nobody is near" do
    boss = %{boss("tower-engineer-renhakul") | arrival_ms: 60_000}
    zone = boss_zone(boss)
    signal(zone, boss, :summon)

    Process.sleep(@long_after)
    assert %{870 => %{status: :active}} = public_events(zone)
    assert script_state(zone, script_name(boss)).phase == :arriving
  end

  test "the despawn signal ends the event with her, and her next arrival opens it again" do
    boss = boss("scorchwing")
    zone = boss_zone(boss)
    lands(zone, boss)
    _player = comes(zone, boss.position)
    await_packet(:server_public_event_start, 3_000)

    signal(zone, boss, :despawn)
    await_packet(:server_public_event_leave, 3_000)
    assert public_events(zone)[855].status != :active
    assert script_state(zone, script_name(boss)).phase == :idle

    lands(zone, boss)
    assert %{855 => %{status: :active}} = public_events(zone)
    assert script_errors(zone) == []
  end

  test "the GM command names one of the two bosses of Blighthaven's world: she lands at once, he does not" do
    [wing, gargantua] = [boss("scorchwing"), boss("gargantua")]
    zone = boss_zone(wing, [{:map, :all, WorldBoss, gargantua}])
    gm = comes(zone, gargantua.position)

    assert Commands.run(["signal", "spawn_now", "scorchwing"], zone, gm) =~ "boss scorchwing"
    assert [_] = creatures_of(zone, wing.creature_id, wing.position)
    assert %{855 => %{status: :active}} = public_events(zone)
    assert creatures_of(zone, gargantua.creature_id, gargantua.position) == []

    Commands.run(["signal", "despawn", "scorchwing"], zone, gm)
    assert creatures_of(zone, wing.creature_id, wing.position) == []
    assert script_state(zone, script_name(wing)).phase == :idle
  end

  test "a boss somebody takes off the map: the event ends and the wait for the next arrival starts" do
    boss = boss("scorchwing")
    zone = boss_zone(boss, [{:map, :all, Remover, nil}])
    guid = lands(zone, boss)

    :ok = trigger(zone, "Remover", :on_signal, [:take_away, guid])
    assert public_events(zone)[855].status != :active
    assert script_state(zone, script_name(boss)).phase == :idle
    assert :natural_spawn in script(zone, script_name(boss)).timers
    assert script_errors(zone) == []
  end

  test "a week nobody defeats her: she leaves with her event, but not out of a fight" do
    boss = boss("scorchwing")
    [{module, encounter}] = Registry.lookup(:creature, boss.creature_id)
    zone = boss_zone(boss, [{:creature, [boss.creature_id], module, encounter}])
    guid = lands(zone, boss)
    assert :week in script(zone, script_name(boss)).timers

    player = comes(zone, boss.position)
    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    :ok = trigger(zone, script_name(boss), :on_timer, [:week, nil])
    assert %{855 => %{status: :active}} = public_events(zone)
    assert Instance.get_creature(zone, guid)
    assert :week in script(zone, script_name(boss)).timers

    quiet = boss_zone(boss)
    guid = lands(quiet, boss)
    :ok = trigger(quiet, script_name(boss), :on_timer, [:week, nil])
    assert Instance.get_creature(quiet, guid) == nil
    assert public_events(quiet)[855].status != :active
    assert script_state(quiet, script_name(boss)).phase == :idle
    assert script_errors(zone) ++ script_errors(quiet) == []
  end

  test "every world boss: near death when the group is gone, he is home at full health, open to be hit, his event still on" do
    bosses = Registry.world_bosses() |> Map.keys() |> Enum.map(&boss/1)
    assert length(bosses) == 13

    for boss <- bosses do
      [{module, encounter}] = Registry.lookup(:creature, boss.creature_id)
      zone = boss_zone(boss, [{:creature, [boss.creature_id], module, encounter}])
      guid = lands(zone, boss)
      player = comes(zone, boss.position)
      max = Instance.get_creature(zone, guid).entity.max_health
      {:ok, :damaged, _} = damage(zone, guid, player, trunc(max * 0.9))
      {:ok, _} = Instance.leave(zone, player)

      assert home_again(zone, guid, boss.position), "#{boss.name} did not come home"
      assert script_state(zone, script_name(boss)).phase == :active
      assert %{status: :active} = public_events(zone)[boss.public_event_id]
      assert objective(zone, boss) == :active
      assert script_errors(zone) == []
    end
  end

  test "a lost fight: the boss stays, her event goes on, and the next group can fight her at once" do
    boss = boss("scorchwing")
    [{module, encounter}] = Registry.lookup(:creature, boss.creature_id)
    zone = boss_zone(boss, [{:creature, [boss.creature_id], module, encounter}])
    guid = lands(zone, boss)
    player = comes(zone, boss.position)
    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    {:ok, _} = Instance.leave(zone, player)

    assert home_again(zone, guid, boss.position)
    Process.sleep(@long_after)
    assert [%{entity: %{guid: ^guid}}] = creatures_of(zone, boss.creature_id, boss.position)
    assert script_state(zone, script_name(boss)).phase == :active
    assert %{855 => %{status: :active}} = public_events(zone)
    assert objective(zone, boss) == :active

    player = comes(zone, boss.position)
    {:ok, :killed, _} = damage(zone, guid, player, 2_000_000_000)
    assert %{855 => %{status: :success, objectives: %{5053 => 1}}} = public_events(zone)
    assert script_errors(zone) == []
  end

  test "a boss sent home again and again: the next fight starts from the beginning, and the lost ones earn nothing" do
    boss = boss("scorchwing")
    [{module, encounter}] = Registry.lookup(:creature, boss.creature_id)
    zone = boss_zone(boss, [{:creature, [boss.creature_id], module, encounter}])
    Events.subscribe([:public_event_finished, :combat_kill])
    guid = lands(zone, boss)
    max = Instance.get_creature(zone, guid).entity.max_health
    event = fn -> public_events(zone)[855] end
    earned = fn id -> Map.get(event.().contributions, id, 0) end
    # (a hit earns something once the event knows her as its unit, on its next tick)
    assert eventually(fn -> event.().units == 1 end, 3_000), "she is no unit of her event"

    # (two of these fights together would take more health than she has)
    for _ <- 1..3 do
      player = comes(zone, boss.position)
      assert {:ok, :damaged, _} = damage(zone, guid, player, trunc(max * 0.9))
      assert eventually(fn -> earned.(@character) in 89..90 end, 2_000), "the hit earned nothing"
      {:ok, _} = Instance.leave(zone, player)
      assert %{ai: ai} = home_again(zone, guid, boss.position), "she did not come home healed"
      assert {ai.threat_table, MapSet.size(ai.combat_participants)} == {%{}, 0}
      assert earned.(@character) == 0
    end

    refute_received {:event, :public_event_finished, _}

    # Who lost those fights watches the next one from afar, beside somebody who never fought her.
    _beaten = comes(zone, boss.position, @character, 60.0)
    _bystander = comes(zone, boss.position, @bystander, 60.0)
    assert eventually(fn -> event.().members == 2 end, 3_000), "the two are not in the event"
    winner = comes(zone, boss.position, @winner)
    {:ok, :killed, _} = damage(zone, guid, winner, 2_000_000_000)

    creature_id = boss.creature_id

    assert_receive {:event, :combat_kill,
                    %{creature_id: ^creature_id, participant_character_ids: credited}},
                   3_000

    assert credited == [@winner]

    [beaten, bystander] =
      for id <- [@character, @bystander] do
        assert_receive {:event, :public_event_finished, %{character_id: ^id} = paid}, 3_000
        {paid.tier, paid.contribution}
      end

    assert beaten == bystander
    assert elem(beaten, 1) == 0
    assert script_errors(zone) == []
  end

  # A boss whose fight is lost walks home and heals, in the same run of the event. What was earned in the lost fight is
  # gone, and the hits of the next one count like the first ones, for the event's scoreboard; the medal asks only who
  # took part in the kill (`world_boss_medal_test.exs`).
  @tag timeout: 240_000
  test "every world boss: the hits count for the event before a reset fight and after it" do
    counted =
      for slug <- Registry.world_bosses() |> Map.keys() |> Enum.sort() do
        boss = boss(slug)
        [{module, encounter}] = Registry.lookup(:creature, boss.creature_id)
        zone = boss_zone(boss, [{:creature, [boss.creature_id], module, encounter}])

        guid = lands(zone, boss)
        player = comes(zone, out_of_reach(boss))
        first = tenth_counts(zone, boss, guid, player)

        {:ok, _} = Instance.leave(zone, player)
        assert home_again(zone, guid, boss.position, 45_000), "#{slug} did not come home"
        assert eventually(fn -> contribution(zone, boss) == 0 end, 2_000), "#{slug}: the lost fight counts"

        player = comes(zone, out_of_reach(boss))
        second = tenth_counts(zone, boss, guid, player)

        assert script_errors(zone) == []
        {slug, first, second}
      end

    assert length(counted) == 13

    assert for(
             {slug, first, second} <- counted,
             first < 9 or second < 9,
             do: {slug, first, second}
           ) == []
  end

  # Nobody leaves here: the player strikes from beyond the boss's reach and stays where they are. The boss comes for them,
  # turns back at the end of its leash and heals, and the same player pulls it again.
  @tag timeout: 900_000
  test "every world boss: a player who stays out of reach through the reset pulls it again, and the hits count" do
    pulled =
      for slug <- Registry.world_bosses() |> Map.keys() |> Enum.sort() do
        boss = boss(slug)
        [{module, encounter}] = Registry.lookup(:creature, boss.creature_id)
        zone = boss_zone(boss, [{:creature, [boss.creature_id], module, encounter}])

        guid = lands(zone, boss)
        player = comes(zone, out_of_reach(boss))
        first = tenth_counts(zone, boss, guid, player)

        if home_again(zone, guid, boss.position, 45_000) do
          assert eventually(fn -> contribution(zone, boss) == 0 end, 2_000), "#{slug}: the lost fight counts"
          second = tenth_counts(zone, boss, guid, player)
          assert script_errors(zone) == []
          {slug, first, second}
        else
          {slug, first, :no_reset}
        end
      end

    assert length(pulled) == 13

    assert for(
             {_, first, second} = p <- pulled,
             second == :no_reset or first < 9 or second < 9,
             do: p
           ) == []
  end

  # (inside the event's area, but no boss walks up to the player before the test's own blow)
  defp out_of_reach(%{position: {x, y, z}}), do: {x + 90.0, y, z}

  # The points of the player's work for the event once it took a tenth of the boss's health. (The event finds its boss
  # on its next tick, up to a second after the landing; the blow waits for that.)
  defp tenth_counts(zone, boss, guid, player) do
    Process.sleep(@next_tick)
    c = Instance.get_creature(zone, guid) || flunk("#{boss.slug} is gone before the blow")
    {:ok, :damaged, _} = damage(zone, guid, player, div(c.entity.max_health, 10))

    assert eventually(
             fn -> match?(%{ai: %{state: :combat}}, Instance.get_creature(zone, guid)) end,
             2_000
           ),
           "the blow does not pull #{boss.slug}"

    eventually(fn -> contribution(zone, boss) > 0 end, 1_000)
    contribution(zone, boss)
  end

  defp contribution(zone, boss),
    do: Map.get(public_events(zone)[boss.public_event_id].contributions, @character, 0)
end
