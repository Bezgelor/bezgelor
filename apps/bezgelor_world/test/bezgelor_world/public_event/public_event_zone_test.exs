defmodule BezgelorWorld.PublicEventZoneTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, {x, y, z}, count}, _ctx),
    do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned, count: count}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.PublicEventZoneTest do
  @moduledoc """
  Public events and challenges in a real zone instance (ScriptCase): a
  proximity event starts when a player comes near its unit, the tracker
  packets go out (each checked by the client oracle), the kill completes it
  with an End and a reward; a sequenced event spawns its units; leaving the
  area; GM and portal operations; a world boss's event from its script;
  challenges from unlock to gold.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.PublicEvent.Definitions

  @ultrabot 12_526
  @contractor 31_895

  defp defs(events), do: Definitions.parse(%{"events" => events}) |> Map.values()

  defp ultrabot_def(extra \\ %{}) do
    Map.merge(
      %{
        "id" => 154,
        "start" => %{"kind" => "proximity"},
        "anchor" => [0.0, 0.0, 0.0],
        "radius" => 40,
        "units" => [%{"objective" => 371, "creature_ids" => [@ultrabot]}],
        "cooldown_ms" => 600_000
      },
      extra
    )
  end

  defp zone(opts \\ []),
    do: start_zone(Keyword.put(opts, :scripts, [{:map, :all, BezgelorWorld.PublicEventZoneTest.Spawner, nil}]))

  # Spawn `count` creatures through the helper script; their guids.
  defp spawn_units(zone, creature_id, position, count \\ 1) do
    before = creatures_of(zone, creature_id, position, 60.0) |> Enum.map(& &1.entity.guid)
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {creature_id, position, count}])
    (creatures_of(zone, creature_id, position, 60.0) |> Enum.map(& &1.entity.guid)) -- before
  end

  defp flush do
    receive do
      {:sent, _, _, _} -> flush()
    after
      50 -> :ok
    end
  end

  test "a proximity event: start near its unit, the tracker, the kill, End and the reward" do
    zone = zone(public_events: defs([ultrabot_def()]))
    [bot] = spawn_units(zone, @ultrabot, {5.0, 0.0, 5.0})

    # A player far away: nothing starts.
    player = enter(zone, connection(), position: {200.0, 0.0, 200.0})
    Process.sleep(1_200)
    assert public_events(zone) == %{}

    Instance.player_moved(zone, player, {3.0, 0.0, 3.0}, {0.0, 0.0, 0.0})
    await_packet(:server_public_event_start, 3_000)
    assert %{154 => %{status: :active, members: 1, units: 1}} = public_events(zone)

    %{running: [running]} = activity(zone, :public_events)
    assert running.started_by == :proximity
    assert [%{character_id: 7701}] = running.members_list

    # The kill: the objective succeeds, the event ends (0x10), End and the reward.
    damage(zone, bot, player, 10_000_000)
    await_packet(:server_public_event_objective_status_update)
    await_packet(:server_public_event_end)
    await_packet(:server_experience_gained)
    assert %{154 => %{status: :success, objectives: %{371 => 1}}} = public_events(zone)

    # The cooldown keeps it from starting again at once.
    assert %{defined: [%{id: 154, active: false, cooldown_until_ms: cd}]} = activity(zone, :public_events)
    assert cd > 500_000
  end

  describe "the rest of an event with a shorter one for a run in which nothing was done" do
    @rests %{"cooldown_ms" => 1_800_000, "untouched_cooldown_ms" => 300_000, "idle_reset_ms" => 1_500}

    # A player comes into the event's area, does what `fun` does, and goes; then the event ends for want of players.
    defp rest_after(rests, fun) do
      zone = zone(public_events: defs([ultrabot_def(rests)]))
      [_bot] = spawn_units(zone, @ultrabot, {5.0, 0.0, 5.0})
      [other] = spawn_units(zone, @contractor, {8.0, 0.0, 8.0})
      player = enter(zone, connection(), position: {3.0, 0.0, 3.0})
      await_packet(:server_public_event_start, 3_000)
      fun.(zone, player, other)
      Instance.player_moved(zone, player, {300.0, 0.0, 300.0}, {0.0, 0.0, 0.0})

      assert eventually(fn -> match?(%{154 => %{status: :failure}}, public_events(zone)) end, 10_000)
      %{defined: [%{id: 154, active: false, cooldown_until_ms: rest}]} = activity(zone, :public_events)
      rest
    end

    test "is the short one when a player only passed through" do
      assert rest_after(@rests, fn _zone, _player, _other -> :ok end) in 200_000..300_000
    end

    test "is the long one when a player there killed anything, one of the event's own or not" do
      rest =
        rest_after(@rests, fn zone, player, other ->
          damage(zone, other, player, 10_000_000)
          assert eventually(fn -> alive(zone, other) == false end, 5_000)
        end)

      assert rest in 1_700_000..1_800_000
    end

    test "control: an event without the shorter one always has its one rest" do
      rests = Map.delete(@rests, "untouched_cooldown_ms")
      assert rest_after(rests, fn _zone, _player, _other -> :ok end) in 1_700_000..1_800_000
    end

    test "the six wards of the Lightspire rest half an hour after a run, five minutes after one nobody took up" do
      for id <- 699..704 do
        d = Definitions.get(id)
        assert {id, d.cooldown_ms, d.untouched_cooldown_ms} == {id, 1_800_000, 300_000}
      end

      # Of the other events only Fate of the Frozen (872) has a shorter rest beside its own 59 minutes.
      others = for {id, d} <- Definitions.all(), id not in 699..704, Map.get(d, :untouched_cooldown_ms) != nil, do: id
      assert others == [872]
      frozen = Definitions.get(872)
      assert {frozen.cooldown_ms, frozen.untouched_cooldown_ms} == {3_540_000, 300_000}
    end

    defp alive(zone, guid) do
      case Instance.get_entity(zone, guid) do
        {:ok, %{health: health}} -> health > 0
        _ -> false
      end
    end
  end

  test "a successful event credits the CompleteEvent objective of the player's quest (#95)" do
    # "Here They Come" (5655), objective 8449 = CompleteEvent 163, The Iron Sentry.
    alias BezgelorProtocol.PacketReader
    alias BezgelorWorld.Quest.MemoryStore

    MemoryStore.reset(7701)
    MemoryStore.save_quest(7701, %{id: 5655, state: 1, flags: 0, objectives: [0, 0, 0, 0, 0], reset: nil})
    on_exit(fn -> MemoryStore.reset(7701) end)

    warbot = 25_992
    unit = %{"objective" => 417, "creature_ids" => [warbot]}
    zone = zone(public_events: defs([ultrabot_def(%{"id" => 163, "units" => [unit]})]))
    [bot] = spawn_units(zone, warbot, {5.0, 0.0, 5.0})
    player = enter(zone, connection(), position: {3.0, 0.0, 3.0})
    await_packet(:server_public_event_start, 3_000)

    damage(zone, bot, player, 10_000_000)
    await_packet(:server_public_event_end)

    assert_receive {:sent, :server_quest_objective_update, data, _}, 3_000
    {:ok, 5655, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, 1, r} = PacketReader.read_uint32(r)
    assert {:ok, 1, _} = PacketReader.read_uint32(r)
  end

  test "leaving the area: ServerPublicEventLeave; the GM can advance and stop" do
    zone = zone(public_events: defs([ultrabot_def(%{"start" => %{"kind" => "script"}})]))
    player = enter(zone, connection(), position: {1.0, 0.0, 1.0})
    flush()

    assert :ok = activity(zone, {:start, 154, :gm})
    await_packet(:server_public_event_start)
    assert {:error, :already_active} = activity(zone, {:start, 154, :gm})

    Instance.player_moved(zone, player, {300.0, 0.0, 300.0}, {0.0, 0.0, 0.0})
    await_packet(:server_public_event_leave, 3_000)
    assert %{154 => %{members: 0}} = public_events(zone)

    assert :ok = activity(zone, {:advance, 154, 371, 1})
    assert %{154 => %{status: :success}} = public_events(zone)
    assert {:error, :not_active} = activity(zone, {:stop, 154, :failure})
    assert {:error, :unknown_event} = activity(zone, {:start, 99_999, :gm})
  end

  test "a sequenced event spawns its units; killing them activates the next objective" do
    defs =
      defs([
        %{
          "id" => 142,
          "start" => %{"kind" => "script"},
          "anchor" => [0.0, 0.0, 0.0],
          "radius" => 60,
          "objective_spawns" => %{"773" => [%{"creature_id" => @contractor, "count" => 5, "radius" => 6}]},
          "sequence" => [[773], [774], [308]]
        }
      ])

    zone = zone(public_events: defs)
    player = enter(zone, connection(), position: {1.0, 0.0, 1.0}, health: 10_000_000)
    assert :ok = activity(zone, {:start, 142, :gm})

    contractors = eventually(fn -> match?([_, _, _, _, _], creatures_of(zone, @contractor, {0.0, 0.0, 0.0}, 50.0)) and creatures_of(zone, @contractor, {0.0, 0.0, 0.0}, 50.0) end, 2_000)
    assert length(contractors) == 5
    for c <- contractors, do: damage(zone, c.entity.guid, player, 10_000_000)

    assert eventually(fn -> match?(%{142 => %{objective_states: _}}, public_events(zone)) and
                              Enum.find(public_events(zone)[142].objective_states, &(&1.id == 774)).status == :active end, 2_000)

    assert Enum.find(public_events(zone)[142].objective_states, &(&1.id == 773)).status == :succeeded
    # Stopping as a failure ends it for the members.
    flush()
    assert :ok = activity(zone, {:stop, 142, :failure})
    await_packet(:server_public_event_end)
    assert %{142 => %{status: :failure}} = public_events(zone)
  end

  test "votes from the client reach the event (ClientPublicEventVote)" do
    zone = zone(public_events: defs([ultrabot_def(%{"start" => %{"kind" => "script"}})]))
    player = enter(zone, connection(), position: {1.0, 0.0, 1.0})
    assert :ok = activity(zone, {:start, 154, :gm})
    await_packet(:server_public_event_start)
    # A vote id the event has no vote for is ignored without harm.
    Instance.activity(zone, player, {:vote, %{event_id: 154, vote_id: 3, team: 1, choice: 0}})
    Instance.activity(zone, player, {:scoreboard, %{event_id: 154, subscribe: true}})
    await_packet(:server_public_event_stats_update)
  end

  describe "challenges" do
    test "unlock, activate, tiers, gold: Update and Result packets, the reward" do
      zone = zone()
      player = enter(zone, connection(), position: {0.0, 0.0, 0.0}, health: 10_000_000)
      await_packet(:server_challenge_update)

      assert :ok = activity(zone, {:challenge, player, :unlock, 77, 1})
      await_packet(:server_challenge_update)
      await_packet(:server_challenge_result)

      assert :ok = activity(zone, {:challenge, player, :activate, 77, 1})
      await_packet(:server_challenge_update)
      await_packet(:server_challenge_result)

      # Gronyx (TargetGroup 2248: Creature2 21001) kills. The gold goal is 8, and a Gronyx (weight 1) counts
      # 1 / 1.275 for this challenge (`Challenge.weight_per_count/1`): 11 kills.
      for g <- spawn_units(zone, 21_001, {2.0, 0.0, 2.0}, 11), do: damage(zone, g, player, 10_000_000)

      assert eventually(fn -> activity(zone, {:player_challenges, player}).challenges.active == %{} end, 3_000)
      p = activity(zone, {:player_challenges, player})
      assert %{completion_count: 1, best_tier: 3} = p.challenges.records[77]
      await_packet(:server_experience_gained)

      %{} = hd(activity(zone, :challenges))
      assert {:error, :unknown_challenge} = activity(zone, {:challenge, player, :activate, 99_999, 1})
    end

    test "ClientChallengeChoice: activate refused on cooldown, abandon" do
      zone = zone()
      player = enter(zone, connection(), position: {0.0, 0.0, 0.0})
      assert :ok = activity(zone, {:challenge, player, :unlock, 77, 1})
      flush()
      Instance.activity(zone, player, {:challenge, %{challenge_id: 77, choice: :activate, data: 0}})
      await_packet(:server_challenge_result)
      assert Map.has_key?(activity(zone, {:player_challenges, player}).challenges.active, 77)
      Instance.activity(zone, player, {:challenge, %{challenge_id: 77, choice: :abandon, data: 0}})
      await_packet(:server_challenge_result)
      assert activity(zone, {:player_challenges, player}).challenges.active == %{}
    end
  end
end
