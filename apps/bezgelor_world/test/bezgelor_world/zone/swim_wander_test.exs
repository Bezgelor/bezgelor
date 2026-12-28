defmodule BezgelorWorld.Zone.SwimWanderTest do
  @moduledoc """
  Idle creatures that swim (Creature2 flag 0x200) move about in the water (`BezgelorWorld.Zone.CreatureWander`, #1291): one that
  was captured far over the bed keeps its depth. The client would take it down to the bed by up to 2 m, so it is sent at
  its own height. One whose ways are all in deep water does so in the client's Swim mode, for the models of fish have
  no animation for a walk; in a fight, thrown, or dead it is in Walk mode as every other creature. On the captured
  creatures of Olyssia (22), in the zone's own ticks.
  """
  use ExUnit.Case, async: false

  import Bitwise

  alias BezgelorCore.AI
  alias BezgelorData.{Fish, Store}
  alias BezgelorProtocol.{CreatureMovement, CreatureView, PacketReader}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, CreatureWander}

  @moduletag timeout: 300_000

  @olyssia 22
  @swimmer 0x200
  @player 7_702
  @step_ms 250
  # ServerEntityCommand's SetMode, SetState, and SetStateDefault; the modes; the states of who moves
  @set_mode 27
  @set_state 24
  @set_state_default 26
  @walk 0
  @swim 1
  @swimming 0x282
  @moving 0x002
  @moving_on_ground 0x102

  setup_all do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@olyssia))
    {:ok, cs: cs}
  end

  test "it swims level to its place and back, at its own height", %{cs: cs} do
    c = level(cs)
    assert ServerEntityCreate.walk_mode(c) == :raised
    assert [_home | [_ | _]] = c.spawn_def.raised

    {cs, there, now} = goes(cs, c, :out, 1_000_000)
    assert AI.distance(there, c.spawn_position) >= 2.5
    assert_in_delta elem(there, 1), elem(c.spawn_position, 1), 0.02

    {_cs, back, _now} = goes(cs, c, :back, now)
    assert back == c.spawn_position
  end

  describe "in deep water" do
    setup %{cs: cs} do
      c =
        cs
        |> Creatures.list()
        |> Enum.sort_by(& &1.spawn_position)
        |> Enum.find(&(match?(%{wander: %{swims: true}}, &1) and CreatureCombat.combatant?(&1)))

      assert c, "nobody swims in deep water"
      guid = c.entity.guid
      CreatureViewers.add(guid, self())
      me = self()
      on_exit(fn -> CreatureViewers.remove_all(me) end)
      {:ok, c: c, guid: guid, home: c.spawn_position}
    end

    test "it is made swimming, sets out swimming, and rests swimming", %{cs: cs, c: c, guid: guid} do
      assert %{mode: @swim, initial_commands: :client_defaults} =
               ServerEntityCreate.from_creature(c)

      {cs, now} = set_out(cs, c)
      assert told(guid) == [{@swim, @swimming}]
      assert %{mode: @swim} = ServerEntityCreate.from_creature(cs.creatures[guid])

      # Who comes by meanwhile is told so too.
      assert for(
               {:server_entity_command, data} <- CreatureView.packets_for(cs.creatures[guid]),
               do: heads(data)
             ) == [{guid, {@swim, @swimming}}]

      # Turned to by a player, it stays where it is, in the water.
      _ = Creatures.hold_wander(cs, guid, System.monotonic_time(:millisecond))
      assert told(guid) == [{@swim, :default}]

      {cs, _now} = until(cs, now, guid, c.spawn_position, &(&1.ai.state == :idle))
      assert told(guid) == []
      assert %{mode: @swim} = ServerEntityCreate.from_creature(cs.creatures[guid])
    end

    test "one that chases onto land walks there, and swims again when it is home",
         %{cs: cs, c: c, guid: guid, home: {x, y, z} = home} do
      {cs, now} = set_out(cs, c)
      _ = told(guid)
      cs = Creatures.enter_combat(cs, guid, @player, now + 500)
      assert [{@walk, _still}] = told(guid)
      fighting = cs.creatures[guid]
      assert ServerEntityCreate.from_creature(fighting).mode == nil

      # Its ways in the fight say nothing of a mode: it keeps Walk, near its places at its height, on land on the ground.
      ashore = {x + 60.0, y + 5.0, z}
      CreatureCombat.script_move(fighting, Enum.at(c.spawn_def.raised, 1), 5.0, now)
      CreatureCombat.script_move(fighting, ashore, 5.0, now)
      assert [{nil, near}, {nil, @moving_on_ground}] = told(guid)
      assert near in [@moving, @moving_on_ground]
      there = put_in(fighting.entity.position, ashore)
      assert ServerEntityCreate.from_creature(there).mode == nil

      # On its way back it walks still; at home it swims.
      back = %{there | ai: AI.start_evade(there.ai)}
      assert ServerEntityCreate.from_creature(back).mode == nil
      CreatureCombat.script_move(back, home, 5.0, now)
      assert [{nil, _}] = told(guid)

      {cs, _now} = until(cs, now + 500, guid, home, &(&1.ai.state == :idle), %{})
      assert {@swim, :default} = guid |> told() |> Enum.filter(&elem(&1, 0)) |> List.last()
      assert ServerEntityCreate.from_creature(cs.creatures[guid]).mode == @swim
    end

    test "attacked where it rests, it is told to walk too, at its height", %{cs: cs, guid: guid} do
      cs = Creatures.enter_combat(cs, guid, @player, 1_000_000)
      assert told(guid) == [{@walk, 0}]
      assert ServerEntityCreate.from_creature(cs.creatures[guid]).mode == nil
    end

    test "killed at one blow it lies as every other, and a new life begins swimming",
         %{cs: cs, guid: guid} do
      {_result, cs} = Creatures.damage(cs, guid, 0, 100_000_000, 1_000_000)
      :ok = Creatures.cancel_timers(cs)
      assert cs.creatures[guid].ai.state == :dead
      assert [{@walk, _} | later] = told(guid)
      refute Enum.any?(later, &match?({@swim, _}, &1))
      assert ServerEntityCreate.from_creature(cs.creatures[guid]).mode == nil

      cs = Creatures.respawn(cs, guid)
      assert [{@swim, :default} | _] = told(guid)
      assert ServerEntityCreate.from_creature(cs.creatures[guid]).mode == @swim
    end

    test "thrown it is in Walk mode where it comes down", %{cs: cs, guid: guid, home: {x, y, z}} do
      Creatures.forced_move(cs, guid, {x + 60.0, y + 5.0, z}, 1_000_000)
      assert [{@walk, _} | _] = told(guid)
      Creatures.forced_move(cs, guid, {x + 60.0, y + 5.0, z}, 1_000_000, blend: false)
      assert [{@walk, _} | _] = told(guid)
    end
  end

  test "a fish that stands still swims where it is, and walks in a fight", %{cs: cs} do
    fish =
      for c <- Creatures.list(cs),
          Fish.fish?(c.entity.creature_id),
          c.ai.state == :idle,
          not Map.has_key?(c, :wander),
          do: c

    assert fish != []

    for c <- fish do
      packet = ServerEntityCreate.from_creature(c)
      # (one with a route keeps to it as before)
      assert packet.mode == if(not c.ai.patrol_enabled, do: @swim)
      assert packet.position == c.entity.position
    end

    c = Enum.find(fish, &(ServerEntityCreate.swims?(&1) and CreatureCombat.combatant?(&1)))
    guid = c.entity.guid
    CreatureViewers.add(guid, self())
    me = self()
    on_exit(fn -> CreatureViewers.remove_all(me) end)
    cs = Creatures.enter_combat(cs, guid, @player, 1_000_000)
    assert told(guid) == [{@walk, :default}]
    assert ServerEntityCreate.from_creature(cs.creatures[guid]).mode == nil
  end

  test "one that wades, or walks on a deck, does not swim, unless it is a fish", %{cs: cs} do
    others =
      for %{wander: %{raised: true, swims: false}} = c <- Creatures.list(cs),
          not Fish.fish?(c.entity.creature_id),
          do: ServerEntityCreate.from_creature(c)

    assert others != []
    assert Enum.all?(others, &(&1.mode == nil and &1.initial_commands == :explicit))

    refute Enum.any?(
             CreatureMovement.path_commands([{0, 0, 0}, {1, 0, 0}], 1.0, :raised),
             &(&1.type == :set_mode)
           )
  end

  # It sets out from home on its first way.
  defp set_out(cs, %{entity: %{guid: guid}, spawn_position: home}) do
    now = 1_000_000
    cs = Creatures.update(cs, guid, &%{&1 | wander_at: now})
    until(cs, now, guid, home, &(&1.ai.state == :wandering))
  end

  # `{mode, state}` of each ServerEntityCommand `guid` was sent since the last call that begins with them: the mode nil when it
  # says none, the state `:default` for SetStateDefault. Turns are left out.
  defp told(guid) do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_command, data}} ->
        case heads(data) do
          {^guid, {_mode, _state} = head} -> [head | told(guid)]
          _ -> told(guid)
        end

      {:"$gen_cast", _other} ->
        told(guid)
    after
      0 -> []
    end
  end

  defp heads(data) do
    {:ok, unit, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, _time, r} = PacketReader.read_bits(r, 32)
    {:ok, _flags_and_count, r} = PacketReader.read_bits(r, 7)
    {:ok, id, r} = PacketReader.read_bits(r, 5)

    {mode, id, r} =
      if id == @set_mode do
        {:ok, mode, r} = PacketReader.read_bits(r, 32)
        {:ok, id, r} = PacketReader.read_bits(r, 5)
        {mode, id, r}
      else
        {nil, id, r}
      end

    case id do
      @set_state ->
        {:ok, state, _r} = PacketReader.read_bits(r, 32)
        {unit, {mode, state}}

      @set_state_default ->
        {unit, {mode, :default}}

      _turn ->
        {unit, nil}
    end
  end

  # A swimmer whose walks are all level: it was captured clear of the bed.
  defp level(cs) do
    c =
      cs
      |> Creatures.list()
      |> Enum.find(fn c ->
        match?(%{wander: %{raised: true}}, c) and swims?(c.entity.creature_id) and
          Enum.all?(legs(c), &(abs(dy(c, &1)) < 0.02))
      end)

    assert c, "nobody swims about"
    put_in(c.wander.legs, [hd(legs(c))])
  end

  defp swims?(creature_id) do
    {:ok, row} = Store.get_creature_full(creature_id)
    (row.flags &&& @swimmer) != 0
  end

  defp legs(%{wander: %{legs: legs}}), do: Enum.filter(legs, &match?({0, _, _}, &1))

  defp dy(%{wander: walks, spawn_position: {_, y, _} = home}, {_, to, _}),
    do: elem(CreatureWander.place(walks, home, to), 1) - y

  # It takes its one leg, all the way in the air: {creatures, where it stops, now}.
  defp goes(cs, %{entity: %{guid: guid}, spawn_position: home} = c, which, now) do
    cs = Creatures.update(cs, guid, &%{&1 | wander: c.wander, wander_at: now})
    {cs, now} = until(cs, now, guid, home, &(&1.ai.state == :wandering))
    path = cs.creatures[guid].ai.movement_path
    [{0, to, _}] = c.wander.legs
    place = CreatureWander.place(c.wander, home, to)
    assert List.first(path) == if(which == :out, do: home, else: place)

    {cs, now} = until(cs, now, guid, home, &(&1.ai.state == :idle))
    assert cs.creatures[guid].entity.position == List.last(path)
    assert List.last(path) == if(which == :out, do: place, else: home)
    {cs, List.last(path), now}
  end

  # Ticks with a player beside its home whom it does not notice.
  defp until(cs, now, guid, home, test, players \\ nil) do
    player = %{
      position: home,
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 50,
      connection: nil,
      stealthed?: true
    }

    Enum.reduce_while(1..400, {cs, now}, fn _n, {cs, now} ->
      now = now + @step_ms

      {cs, _casts} =
        Creatures.tick(cs, players || %{@player => player}, now, idle: true, seed: true)

      if test.(cs.creatures[guid]), do: {:halt, {:ok, cs, now}}, else: {:cont, {cs, now}}
    end)
    |> case do
      {:ok, cs, now} -> {cs, now}
      _ -> flunk("creature #{guid} did not get there")
    end
  end
end
