defmodule BezgelorWorld.Zone.CreatureGesturesTest do
  @moduledoc """
  People nobody recorded gesture by our choice (`creature_gestures.json`): only while they stand, and only for the players
  near them. Ticked on a simulated clock.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.AI
  alias BezgelorData.{AmbientEmotes, Store}
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.Creatures

  @trader 40_585
  # Fights on its own (as in `CreatureTickModesTest`).
  @snowstalker 11_441
  @home {1000.0, 0.0, 1000.0}

  setup do
    {{:ok, guid}, cs} = Creatures.spawn(Creatures.new(1), 1, @home)

    on_exit(fn ->
      for {^guid, pid} <- :ets.lookup(:bezgelor_creature_viewers, guid),
          do: CreatureViewers.remove(guid, pid)
    end)

    {:ok, cs: person(cs, guid, @trader), guid: guid}
  end

  # Creature `guid` as somebody of kind `id` who stands.
  defp person(cs, guid, id) do
    Creatures.update(cs, guid, fn c ->
      c = put_in(c, [Access.key(:entity), Access.key(:creature_id)], id)
      %{c | ai: %{AI.new(@home) | wander_enabled: false}}
    end)
  end

  # A client that sees creature `guid` from `metres` away, and the packets it gets are this process's (`tag`).
  defp viewer(guid, metres, tag) do
    test = self()
    pid = spawn_link(fn -> relay(test, tag) end)
    CreatureViewers.add(guid, pid)
    {x, y, z} = @home

    {pid,
     %{
       position: {x + metres, y, z},
       hit_radius: 1.0,
       faction: 166,
       alive?: true,
       level: 50,
       connection: pid,
       stealthed?: true
     }}
  end

  defp relay(test, tag) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, _data}} -> send(test, {tag, opcode})
      {:sync, from} -> send(from, {:synced, self()})
    end

    relay(test, tag)
  end

  # What each client got in `seconds`: `[{tag, opcode}]` in order.
  defp watch(cs, viewers, seconds, now \\ 1_000_000) do
    players = viewers |> Enum.with_index(1) |> Map.new(fn {{_pid, p}, i} -> {9_000 + i, p} end)

    cs =
      Enum.reduce(1..seconds, cs, fn n, cs ->
        {cs, _casts} = Creatures.tick(cs, players, now + n * 1000, idle: true)
        cs
      end)

    for {pid, _} <- viewers do
      send(pid, {:sync, self()})
      assert_receive {:synced, ^pid}, 5_000
    end

    {cs, mail()}
  end

  defp mail do
    receive do
      {tag, opcode} when opcode in [:server_emote, :server_entity_stand_state] ->
        [{tag, opcode} | mail()]
    after
      0 -> []
    end
  end

  test "someone who stands gestures for a player near, and stands plainly again after each", %{
    cs: cs,
    guid: guid
  } do
    assert %{gap_ms: gap, within: 80} = AmbientEmotes.get(@trader)
    {_cs, got} = watch(cs, [viewer(guid, 75.0, :near)], 300)
    gestures = Enum.count(got, &(&1 == {:near, :server_emote}))

    # Every 75 to 125 % of the gap, and up to a second more: the idle tick's.
    assert gestures in floor(290_000 / (gap * 1.25 + 1000))..ceil(300_000 / (gap * 0.75))
    # One and the other in turn.
    turns = got |> Enum.chunk_every(2, 2, :discard) |> Enum.uniq()
    assert turns == [[near: :server_emote, near: :server_entity_stand_state]]
  end

  # The client puts what is in the hand away for a gesture at one stroke, which looks restless when it comes often.
  test "who was captured with a weapon or a tool in the hand gestures seldom" do
    gaps =
      for zone <- Store.get_all_spawn_zones(),
          %{creature_id: id} = spawn <- zone.creature_spawns,
          %{within: _, gap_ms: gap} <- [AmbientEmotes.get(id)],
          Enum.any?(
            spawn[:stat_overrides] || [],
            &match?(%{stat_id: 15, value: v} when v == 0, &1)
          ),
          match?(
            {:ok, %{itemIdDisplayItemRight: item}} when is_integer(item) and item > 0,
            Store.get_creature_full(id)
          ),
          uniq: true,
          do: {id, gap}

    assert {16_687, 45_000} in gaps
    assert Enum.filter(gaps, fn {_id, gap} -> gap < 45_000 end) == []
  end

  test "a player farther than 80 m is sent nothing, also while one near is", %{cs: cs, guid: guid} do
    far = viewer(guid, 85.0, :far)
    assert {_, []} = watch(cs, [far], 120)

    {_, got} = watch(cs, [far, viewer(guid, 20.0, :near)], 120)
    assert {:near, :server_emote} in got
    assert Enum.filter(got, &match?({:far, _}, &1)) == []
  end

  test "a player near who has not been sent the creature is sent nothing", %{cs: cs, guid: guid} do
    {pid, player} = viewer(guid, 20.0, :near)
    CreatureViewers.remove(guid, pid)
    assert {_, []} = watch(cs, [{pid, player}], 120)
  end

  test "the one who saw the gesture is told of its end after walking off", %{cs: cs, guid: guid} do
    {pid, player} = viewer(guid, 20.0, :near)
    now = 1_000_000
    cs = Creatures.update(cs, guid, &Map.put(&1, :next_emote_at, now + 1000))
    {cs, got} = watch(cs, [{pid, player}], 1, now)
    assert got == [near: :server_emote]

    {cs, got} = watch(cs, [{pid, %{player | position: {1150.0, 0.0, 1000.0}}}], 10, now + 1000)
    assert got == [near: :server_entity_stand_state]
    refute Map.has_key?(cs.creatures[guid], :emote_ends_at)
    refute Map.has_key?(cs.creatures[guid], :emote_for)
  end

  test "someone on a round does not gesture", %{cs: cs, guid: guid} do
    {x, y, z} = @home
    round = for dx <- [0.0, 40.0], do: %{position: {x + dx, y, z}, pause_ms: 0}

    cs =
      Creatures.update(
        cs,
        guid,
        &%{&1 | ai: AI.new(@home, patrol_waypoints: round, patrol_speed: 2.0)}
      )

    {cs, got} = watch(cs, [viewer(guid, 20.0, :near)], 120)
    assert cs.creatures[guid].ai.state == :patrol
    assert got == []
  end

  test "someone who is moved or casts does not gesture, and does again afterwards", %{
    cs: cs,
    guid: guid
  } do
    near = viewer(guid, 20.0, :near)
    now = 1_000_000

    going = %{from: @home, to: {1005.0, 0.0, 1000.0}, started_at: now, arrives_at: now + 600_000}

    for held <- [
          %{tag: %{}},
          %{move: going},
          %{held_stand: {7, 42}},
          %{casting_until: now + 600_000}
        ] do
      busy = Creatures.update(cs, guid, &Map.merge(&1, held))
      assert {_, []} = watch(busy, [near], 120, now)
    end

    casting = Creatures.update(cs, guid, &Map.put(&1, :casting_until, now + 10_000))
    {_, got} = watch(casting, [near], 120, now)
    assert {:near, :server_emote} in got
  end

  # Two places 8 and 9 m from home and the legs between them (Zone.CreatureWander).
  @walks %{
    kind: "test",
    home: 0.3,
    evidence: :name,
    radius: 9.0,
    places: {800, 0, 0, 0, 0, 900},
    legs: [{0, 1, {}}, {0, 2, {}}, {1, 2, {}}]
  }

  test "a walker sets off only after its gesture, and gestures only between its walks", %{
    cs: cs,
    guid: guid
  } do
    {_pid, player} = viewer(guid, 20.0, :near)
    players = %{9_001 => player}
    now = 1_000_000

    walker = %{
      wander: @walks,
      spawn_position: @home,
      wander_at: now + 1_500,
      next_emote_at: now + 1_000
    }

    cs = Creatures.update(cs, guid, &Map.merge(&1, walker))

    {_cs, seen} =
      Enum.reduce(1..300, {cs, []}, fn n, {before, seen} ->
        {cs, _casts} = Creatures.tick(before, players, now + n * 1000, idle: true, seed: true)
        c = cs.creatures[guid]

        played? =
          Map.has_key?(c, :emote_ends_at) and
            not Map.has_key?(before.creatures[guid], :emote_ends_at)

        {cs, [{c.ai.state, Map.has_key?(c, :emote_ends_at), played?} | seen]}
      end)

    seen = Enum.reverse(seen)
    assert {:idle, true, true} = hd(seen), "the gesture that was due did not play"
    refute Enum.any?(seen, &match?({:wandering, true, _}, &1)), "it walked with a gesture held"
    assert Enum.any?(seen, &match?({:wandering, _, _}, &1)), "it never walked"
    assert Enum.count(seen, &elem(&1, 2)) > 3, "it stopped gesturing"
  end

  test "one that begins to fight as its gesture ends keeps its combat stance", %{
    cs: cs,
    guid: guid
  } do
    {pid, player} = viewer(guid, 20.0, :near)
    now = 1_000_000

    fighter = %{
      spawn_def: %{faction1: 171, faction2: 171, entity_type: 0},
      script_flags: %{aggro_range: 60.0},
      emote_ends_at: now + 1_000
    }

    cs = cs |> person(guid, @snowstalker) |> Creatures.update(guid, &Map.merge(&1, fighter))

    # With nobody to fight, the gesture ends in the idle stand state.
    {calm, got} = watch(cs, [{pid, player}], 1, now)
    assert {calm.creatures[guid].ai.state, got} == {:idle, [near: :server_entity_stand_state]}

    # Now it notices the player in that tick: one stand state, the fight's, and none after it.
    {cs, got} = watch(cs, [{pid, %{player | stealthed?: false, level: 1}}], 1, now)
    assert cs.creatures[guid].ai.state == :combat
    assert got == [near: :server_entity_stand_state]
  end

  test "a recorded emote goes to everyone who has the creature, as before", %{cs: cs, guid: guid} do
    {id, _} =
      Enum.find(Enum.sort(AmbientEmotes.all()), fn {_, e} ->
        not Map.has_key?(e, :within) and e.gap_ms < 10_000
      end)

    {_, got} = watch(person(cs, guid, id), [viewer(guid, 150.0, :far)], 120)
    assert {:far, :server_emote} in got
  end
end
