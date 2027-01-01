defmodule BezgelorWorld.Zone.CreatureGesturesTest do
  @moduledoc """
  People nobody recorded gesture by our choice (`creature_gestures.json`): only while they stand, and only for the players
  near them. Ticked on a simulated clock.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.AI
  alias BezgelorData.{AmbientEmotes, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{CreatureViewers, DesignedSpawns}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @trader 40_585
  # Miner Harlow, a pickaxe in the hand.
  @miner 16_687
  # Fights on its own (as in `CreatureTickModesTest`).
  @snowstalker 11_441
  @home {1000.0, 0.0, 1000.0}
  # Who gives the paths' first quests at the landing sites of the starting areas: placed by us, not captured.
  @exiles [71_085, 71_086, 71_088]
  @dominion [71_137, 71_138, 71_139]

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
    pid = spawn_link(fn -> relay(test, tag, guid) end)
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

  defp relay(test, tag, guid) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {tag, sent(opcode, data, guid)})
      {:sync, from} -> send(from, {:synced, self()})
    end

    relay(test, tag, guid)
  end

  # An opcode; of the stat Sheathed (15) of creature `guid` its value too.
  defp sent(:server_entity_stat_update_integer = opcode, data, guid) do
    {:ok, unit, reader} = data |> PacketReader.new() |> PacketReader.read_uint32()
    {:ok, stat, reader} = PacketReader.read_bits(reader, 5)
    {:ok, value, _reader} = PacketReader.read_uint32(reader)
    if {unit, stat} == {guid, 15}, do: {:sheathed, value}, else: opcode
  end

  defp sent(opcode, _data, _guid), do: opcode

  # What each client got in `seconds`: `[{tag, sent}]` in order.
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
      {tag, {:sheathed, value}} ->
        [{tag, {:sheathed, value}} | mail()]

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

  test "the people we placed at the landing sites gesture where they stand" do
    for {world, ids} <- [{426, @exiles}, {990, @exiles}, {870, @dominion}, {1387, @dominion}] do
      spawns = Enum.filter(DesignedSpawns.for_world(world), &(&1.creature_id in ids))
      {3, cs} = Creatures.load_spawns(Creatures.new(world), spawns: spawns)

      viewers =
        for {guid, %{entity: %{creature_id: id, position: {x, y, z}}}} <- cs.creatures do
          {pid, player} = viewer(guid, 0.0, id)
          on_exit(fn -> CreatureViewers.remove(guid, pid) end)
          {pid, %{player | position: {x + 10.0, y, z}}}
        end

      {_cs, got} = watch(cs, viewers, 120)
      silent = Enum.reject(ids, &({&1, :server_emote} in got))
      assert silent == [], "world #{world}: #{inspect(silent)} played nothing"
    end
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

    # Now it notices the player in that tick: one stand state and one drawn weapon, the fight's, and none after them.
    {cs, got} = watch(cs, [{pid, %{player | stealthed?: false, level: 1}}], 1, now)
    assert cs.creatures[guid].ai.state == :combat
    assert got == [near: :server_entity_stand_state, near: {:sheathed, 0}]
  end

  # Not in State0 for all: a few models draw that differently (GitHub #2482, `AmbientEmoteResetTest`).
  test "after a gesture one stands as it was created, for who was shown the gesture", %{
    cs: cs,
    guid: guid
  } do
    # The packets as they are.
    :ok = CreatureViewers.add(guid, self())
    {far, player} = viewer(guid, 85.0, :far)

    for {stats, state} <- [
          {nil, 0},
          {[%{stat_id: 10, value: 5.0}], 0},
          {[%{stat_id: 12, value: 4.0}], 4}
        ],
        shown_to <- [self(), far] do
      shown = %{
        spawn_def: stats && %{stat_overrides: stats},
        emote_ends_at: 1_001_000,
        emote_for: %{shown_to => true}
      }

      {cs, _casts} =
        cs
        |> Creatures.update(guid, &Map.merge(&1, shown))
        |> Creatures.tick(%{9_001 => player}, 1_001_000, idle: true)

      refute is_map_key(cs.creatures[guid], :emote_for)
      # Unit, StandState (4 bits), emote (14 bits).
      own = <<guid::little-32, state::little-24>>

      if shown_to == self() do
        assert_receive {:"$gen_cast", {:send_packet, :server_entity_stand_state, got}}
        assert got == own, "#{inspect(stats)}: #{inspect(got)}, not #{inspect(own)}"
      else
        refute_receive {:"$gen_cast", {:send_packet, :server_entity_stand_state, _}}, 20
      end
    end
  end

  # The client puts what is in the hand away for a gesture and leaves it there.
  test "someone with a tool in the hand has it back after each gesture", %{cs: cs, guid: guid} do
    cs = person(cs, guid, @miner)
    {_, got} = watch(cs, [viewer(guid, 20.0, :near), viewer(guid, 85.0, :far)], 120)
    assert Enum.filter(got, &match?({:far, _}, &1)) == []

    turns = got |> Enum.chunk_every(3, 3, :discard) |> Enum.uniq()

    assert turns == [
             [near: :server_emote, near: :server_entity_stand_state, near: {:sheathed, 0}]
           ]
  end

  test "what the spawn has put away stays away after a gesture", %{cs: cs, guid: guid} do
    {pid, _} = near = viewer(guid, 20.0, :near)
    drawn = [near: {:sheathed, 0}]

    for {stat, drawn} <- [
          {%{stat_id: 15, value: 0}, drawn},
          {%{stat_id: 15, value: 0.0}, drawn},
          {%{stat_id: 15, value: 1}, []},
          {%{stat_id: 10, value: 5.0}, drawn},
          # An odd row is no reason to stop.
          {%{stat_id: 15}, drawn},
          {%{}, drawn}
        ] do
      held = %{
        spawn_def: %{stat_overrides: [stat]},
        emote_ends_at: 1_001_000,
        emote_for: %{pid => true}
      }

      cs = cs |> person(guid, @miner) |> Creatures.update(guid, &Map.merge(&1, held))
      {_, got} = watch(cs, [near], 1)
      assert got == [{:near, :server_entity_stand_state} | drawn], inspect(stat)
    end
  end

  test "one on a round doesn't draw", %{cs: cs, guid: guid} do
    {x, y, z} = @home
    round = for dx <- [0.0, 40.0], do: %{position: {x + dx, y, z}, pause_ms: 0}
    {pid, _} = near = viewer(guid, 20.0, :near)

    cs =
      cs
      |> person(guid, @miner)
      |> Creatures.update(guid, fn c ->
        ai = AI.new(@home, patrol_waypoints: round, patrol_speed: 2.0)
        Map.merge(c, %{ai: ai, emote_ends_at: 1_001_000, emote_for: %{pid => true}})
      end)

    {_, got} = watch(cs, [near], 1)
    assert got == [near: :server_entity_stand_state]
  end

  # They come every ten seconds or so.
  test "after a recorded emote it stays away", %{cs: cs, guid: guid} do
    {id, _} =
      Enum.find(Enum.sort(AmbientEmotes.all()), fn {id, e} ->
        not Map.has_key?(e, :within) and e.gap_ms < 15_000 and
          match?(
            {:ok, %{itemIdDisplayItemRight: i}} when is_integer(i) and i > 0,
            Store.get_creature_full(id)
          )
      end)

    {_, got} = watch(person(cs, guid, id), [viewer(guid, 150.0, :far)], 120)
    assert {:far, :server_emote} in got
    refute {:far, {:sheathed, 0}} in got
  end

  test "someone who casts or is moved as the gesture ends doesn't draw", %{cs: cs, guid: guid} do
    {pid, _} = near = viewer(guid, 20.0, :near)
    shown = %{emote_ends_at: 1_001_000, emote_for: %{pid => true}}

    going = %{
      from: @home,
      to: {1005.0, 0.0, 1000.0},
      started_at: 1_000_000,
      arrives_at: 2_000_000
    }

    for busy <- [
          %{casting_until: 2_000_000},
          %{tag: %{}},
          %{held_stand: {7, 42}},
          %{move: going}
        ] do
      cs =
        cs
        |> person(guid, @miner)
        |> Creatures.update(guid, &Map.merge(&1, Map.merge(busy, shown)))

      {_, got} = watch(cs, [near], 1)
      assert got == [near: :server_entity_stand_state], inspect(busy)
    end
  end

  test "a recorded emote goes to everyone who has the creature, as before", %{cs: cs, guid: guid} do
    {id, _} =
      Enum.find(Enum.sort(AmbientEmotes.all()), fn {_, e} ->
        not Map.has_key?(e, :within) and e.gap_ms < 10_000
      end)

    {_, got} = watch(person(cs, guid, id), [viewer(guid, 150.0, :far)], 120)
    assert {:far, :server_emote} in got
  end

  # Whom only some players see (Creature2 `prerequisiteIdVisibility`): a Thayd Citizen of Fortune's Ground, by our choice; a
  # Palerock Settler, recorded talking; a Trapped Aurin, a Tempest Refuge Citizen, and Mercenary Terek with his gun at the
  # ready, recorded in a pose.
  @citizen 19_856
  @settler 23_396
  @trapped 29_070
  @cowering 21_039
  @aiming 19_340

  test "someone only some players see gestures for those who were sent them, and for nobody else",
       %{
         cs: cs,
         guid: guid
       } do
    {hidden_from, _} = other = viewer(guid, 10.0, :hidden_from)
    CreatureViewers.remove(guid, hidden_from)

    for id <- [@citizen, @settler] do
      c = person(cs, guid, id)
      assert CreatureCombat.scene_creature?(c.creatures[guid])
      {_, got} = watch(c, [viewer(guid, 20.0, :near), other], 120)
      assert {:near, :server_emote} in got, "creature #{id} played nothing"
      assert Enum.filter(got, &match?({:hidden_from, _}, &1)) == [], "creature #{id}"
    end
  end

  test "someone of a quest scene who was recorded in a pose keeps still", %{cs: cs, guid: guid} do
    near = viewer(guid, 20.0, :near)

    for id <- [@trapped, @cowering, @aiming] do
      assert %{emotes: [_ | _]} = AmbientEmotes.get(id)
      assert {_, []} = watch(person(cs, guid, id), [near], 120)
    end
  end

  test "someone of a quest scene doesn't walk about", %{cs: cs, guid: guid} do
    {_pid, player} = viewer(guid, 20.0, :near)
    now = 1_000_000
    walker = %{wander: @walks, spawn_position: @home, wander_at: now + 1_500}

    for {id, walks?} <- [{@trader, true}, {@citizen, false}] do
      cs = cs |> person(guid, id) |> Creatures.update(guid, &Map.merge(&1, walker))

      {_cs, walked?} =
        Enum.reduce(1..120, {cs, false}, fn n, {cs, walked?} ->
          {cs, _} = Creatures.tick(cs, %{9_001 => player}, now + n * 1000, idle: true, seed: true)
          {cs, walked? or cs.creatures[guid].ai.state == :wandering}
        end)

      assert walked? == walks?, "creature #{id}"
    end
  end

  # The Emperor's Blessing in Ellevar: patrons on its chairs (36627, 36628, 49126) and on the benches by the wall (36629, 36635),
  # each captured exactly on top of a seat, and others of the same kinds on the floor.
  @patrons [36_627, 36_628, 36_629, 36_635, 49_126]
  @floor -773.2111

  defp patrons do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)
    spawns = for d <- defs, d.creature_id in @patrons, do: d
    {12, cs} = Creatures.load_spawns(Creatures.new(22), spawns: spawns)

    Enum.split_with(Creatures.list(cs), fn %{entity: %{position: {_, y, _}}} ->
      abs(y - @floor) > 0.1
    end)
    |> Tuple.insert_at(0, cs)
  end

  # The StandState a client is sent with the unit.
  defp created_in(c) do
    Enum.find_value(ServerEntityCreate.from_creature(c).stats, 0, fn
      {12, _type, state} -> trunc(state)
      _ -> nil
    end)
  end

  # What a player who has come in and stands ten metres from `c` is sent of it in two minutes.
  defp seen_of(cs, %{entity: %{guid: guid, position: {x, y, z}}}) do
    {pid, player} = viewer(guid, 0.0, :seen)
    on_exit(fn -> CreatureViewers.remove(guid, pid) end)
    {_cs, got} = watch(cs, [{pid, %{player | position: {x + 10.0, y, z}}}], 120)
    Enum.map(got, &elem(&1, 1))
  end

  test "the patrons on the chairs and benches of The Emperor's Blessing sit, and drink without standing up" do
    {cs, seated, standing} = patrons()
    kinds = &Enum.frequencies_by(&1, fn c -> c.entity.creature_id end)
    on_seats = %{36_627 => 2, 36_628 => 3, 36_629 => 1, 36_635 => 2, 49_126 => 1}

    assert kinds.(seated) == on_seats
    assert kinds.(standing) == %{36_628 => 1, 36_629 => 1, 36_635 => 1}
    # StandState 1: Default_Sit.
    assert Enum.map(seated, &created_in/1) |> Enum.uniq() == [1]
    assert Enum.map(standing, &created_in/1) |> Enum.uniq() == [0]

    for %{entity: %{creature_id: id}} = c <- seated do
      drinks = if id in [36_627, 36_628], do: [:server_emote], else: []
      assert Enum.uniq(seen_of(cs, c)) == drinks, "patron #{id}"
    end

    # A drink would sit her on the floor beside the bar.
    for c <- standing, do: assert(seen_of(cs, c) == [], "patron #{c.entity.creature_id}")
  end

  # Somebody who only drinks (36627), a patron in Whitevale who eats and sits besides (20527), and a wolf that sits down (30263).
  test "who drinks stays seated until the next sip, and an animal that sits down gets up again",
       %{cs: cs, guid: guid} do
    near = viewer(guid, 20.0, :near)

    for id <- [36_627, 20_527] do
      {_, got} = watch(person(cs, guid, id), [near], 120)
      assert length(got) > 10, "creature #{id}"
      assert Enum.uniq(got) == [near: :server_emote], "creature #{id}"
    end

    {_, got} = watch(person(cs, guid, 30_263), [near], 300)
    assert {:near, :server_emote} in got
    assert {:near, :server_entity_stand_state} in got
  end

  test "a drinker who walks about is stood up, or would slide along sitting", %{
    cs: cs,
    guid: guid
  } do
    walker = %{wander: @walks, spawn_position: @home, wander_at: 9_000_000}
    cs = cs |> person(guid, 36_627) |> Creatures.update(guid, &Map.merge(&1, walker))
    {_, got} = watch(cs, [viewer(guid, 20.0, :near)], 60)

    assert got |> Enum.chunk_every(2, 2, :discard) |> Enum.uniq() ==
             [[near: :server_emote, near: :server_entity_stand_state]]
  end
end
