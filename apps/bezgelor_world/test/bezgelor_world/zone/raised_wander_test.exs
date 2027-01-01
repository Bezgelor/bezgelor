defmodule BezgelorWorld.Zone.RaisedWanderTest do
  @moduledoc """
  Idle creatures that were captured on a prop of the map (a rock, a deck, a platform) walk about on it
  (`BezgelorWorld.Zone.CreatureWander`, `raised` in their entry, #1291). The client takes a walking unit down to the
  terrain by up to 2 m and knows no props, so these are sent without the ground bit, and stand at their own height.
  On the captured creatures of Olyssia (22).
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.AI
  alias BezgelorData.Terrain
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, CreatureWander}

  @moduletag timeout: 300_000

  @olyssia 22
  @player 7_702
  @step_ms 250
  # ServerEntityCommand's SetState and SetStateDefault
  @set_state 24
  @set_state_default 26
  @moving 0x002
  @moving_on_ground 0x102
  @still 0x000

  setup_all do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@olyssia))
    {:ok, cs: cs}
  end

  # Each test writes the map files it needs, and uses none of this machine's.
  setup do
    dir = Path.join(System.tmp_dir!(), "raised_wander_#{System.unique_integer([:positive])}")
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, dir)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(dir)
    end)

    {:ok, dir: dir, map: Terrain.map_name(@olyssia)}
  end

  setup %{cs: cs} do
    # One that has a walk of 4 m or more from home.
    c =
      cs
      |> Creatures.list()
      # (always the same one: the guids are new in each run)
      |> Enum.sort_by(& &1.spawn_position)
      |> Enum.find(fn c ->
        match?(%{wander: %{raised: true, swims: false}}, c) and c.spawn_def.swims == false and
          CreatureCombat.combatant?(c) and
          c.ai.wander_speed <= 3.0 and
          Enum.any?(c.wander.legs, fn {from, to, _} ->
            from == 0 and
              AI.distance(CreatureWander.place(c.wander, c.spawn_position, to), c.spawn_position) >=
                4.0
          end)
      end)

    assert c, "nobody walks on a prop"
    guid = c.entity.guid
    CreatureViewers.add(guid, self())
    on_exit(fn -> CreatureViewers.remove_all(self()) end)
    {:ok, c: c, guid: guid, home: c.spawn_position}
  end

  test "it is made at its own height, walks from the prop to the prop, and is sent without the ground bit",
       %{cs: cs, c: c, guid: guid, home: home} do
    # Its home and the places it walks to are what tells where its prop is.
    assert [^home | [_ | _]] = c.spawn_def.raised
    refute c.spawn_def[:keep_height]
    assert ServerEntityCreate.walk_mode(c) == :raised
    assert ServerEntityCreate.from_creature(c).initial_commands == :explicit

    {cs, now} = set_out(cs, guid, home)
    assert [@moving | _] = states(guid)
    assert %{ai: %{movement_path: [^home | _] = path}, wander: walks} = cs.creatures[guid]

    # Both ends are places of its data, which are on the prop.
    places =
      for i <- 0..div(tuple_size(walks.places), 3), do: CreatureWander.place(walks, home, i)

    assert List.last(path) in places

    # It stops there and is not taken down.
    {cs, _now} = until(cs, now, guid, 30, &(&1.ai.state == :idle))
    assert cs.creatures[guid].entity.position == List.last(path)
    assert states(guid) == []

    # Turned to on its way, it stands at its height too.
    {cs, _now} = set_out(cs, guid, home)
    _ = states(guid)
    _ = Creatures.hold_wander(cs, guid, System.monotonic_time(:millisecond))
    assert [@still] = states(guid)
  end

  test "a fight that begins on its way goes on from there, and it comes home to the prop", %{
    cs: cs,
    guid: guid,
    home: home
  } do
    {cs, now} = set_out(cs, guid, home)
    _ = states(guid)
    now = now + 500
    at = CreatureCombat.current_position(cs.creatures[guid], now)

    cs = Creatures.enter_combat(cs, guid, @player, now)
    assert cs.creatures[guid].ai.state == :combat
    assert AI.distance(cs.creatures[guid].entity.position, at) < 0.01
    # Still on its prop: the client doesn't take it down.
    assert [@still | _] = states(guid)
    assert ServerEntityCreate.from_creature(cs.creatures[guid]).initial_commands == :explicit

    {x, y, z} = at
    beside = %{@player => player({x + 8.0, y, z}, false)}
    {cs, now} = run(cs, beside, now, 5)
    refute cs.creatures[guid].ai.state == :wandering

    # The player is gone: back to where the fight began, at that height.
    {cs, _now} = until(cs, now, guid, 120, &(&1.ai.state == :idle), %{})
    back = cs.creatures[guid].entity.position
    assert AI.distance(back, at) < 0.6
    assert abs(elem(back, 1) - y) < 0.1
    assert List.last(states(guid)) == @still
  end

  test "off its prop a fighter and a corpse stand on the ground, on it at their height, and a new life begins on it",
       %{cs: cs, c: c, guid: guid, home: {x, y, z} = home} do
    now = 1_000_000
    off = {x + 60.0, y - 5.0, z}
    cs = Creatures.enter_combat(cs, guid, @player, now)
    fighting = cs.creatures[guid]
    created = &ServerEntityCreate.from_creature(put_in(&1.entity.position, &2)).initial_commands
    assert [created.(fighting, home), created.(fighting, off)] == [:explicit, :client_defaults]

    # Its way in a fight is on the prop only when all of it is.
    beside = Enum.at(c.spawn_def.raised, 1)
    assert ServerEntityCreate.walk_mode(fighting, [home, beside]) == :raised
    assert ServerEntityCreate.walk_mode(fighting, [home, off]) == 0
    _ = states(guid)
    CreatureCombat.script_move(fighting, beside, 5.0, now)
    CreatureCombat.script_move(fighting, off, 5.0, now)
    assert states(guid) == [@moving, @moving_on_ground]

    {_result, cs} = Creatures.damage(cs, guid, 0, 100_000_000, now)
    :ok = Creatures.cancel_timers(cs)
    dead = cs.creatures[guid]
    assert dead.ai.state == :dead
    assert [created.(dead, home), created.(dead, off)] == [:explicit, :client_defaults]

    alive = Creatures.respawn(cs, guid).creatures[guid]
    assert alive.entity.position == home
    assert alive.spawn_def.raised == c.spawn_def.raised
    assert created.(alive, home) == :explicit
  end

  test "thrown off its prop it stands on the ground, and so does its corpse; thrown along it, both stay on it",
       %{cs: cs, guid: guid, home: {x, y, z} = home, dir: dir, map: map} do
    now = 1_000_000
    # 4 m away, in the same cell of the file, level with its only place.
    side = if Integer.mod(floor(x), 32) < 16, do: 1, else: -1
    there = {x + 4.0 * side, y, z}

    cs =
      cs
      |> Creatures.update(guid, &put_in(&1.spawn_def.raised, [home]))
      |> Creatures.enter_combat(guid, @player, now)

    _ = states(guid)

    for {floors, state, created} <- [
          {[], @set_state_default, :client_defaults},
          {[y - 3.0], @set_state_default, :client_defaults},
          {[y - 3.0, y + 0.5], @still, :explicit}
        ] do
      BezgelorWorld.FloorsFixture.write(dir, map, {x, z}, floors)
      thrown = Creatures.forced_move(cs, guid, there, now)
      assert {floors, states(guid)} == {floors, [state]}

      # Killed there on its next step.
      thrown = Creatures.update(thrown, guid, &CreatureCombat.script_move(&1, home, 0.1, now))
      _ = states(guid)
      {_result, dead} = Creatures.damage(thrown, guid, 0, 100_000_000, now)
      :ok = Creatures.cancel_timers(dead)
      assert dead.creatures[guid].ai.state == :dead
      assert AI.distance(dead.creatures[guid].entity.position, there) < 0.1
      assert {floors, hd(states(guid))} == {floors, state}
      assert ServerEntityCreate.from_creature(dead.creatures[guid]).initial_commands == created
    end
  end

  test "far over the terrain it keeps its height all over the deck, and its way home is drawn as the prop is",
       %{cs: cs, guid: guid, home: {x, y, z} = home, dir: dir, map: map} do
    now = 1_000_000
    side = if Integer.mod(floor(x), 512) < 256, do: 1, else: -1
    away = {x + 30.0 * side, y, z}
    cs = Creatures.update(cs, guid, &put_in(&1.spawn_def.raised, [home]))
    fighting = Creatures.enter_combat(cs, guid, @player, now).creatures[guid]
    _ = states(guid)
    assert ServerEntityCreate.walk_mode(fighting, [home, away]) == 0

    for {under, mode, state} <- [{1.5, 0, @moving_on_ground}, {2.5, :raised, @moving}] do
      BezgelorWorld.FloorsFixture.write_terrain(dir, map, {x, z}, y - under)
      assert ServerEntityCreate.walk_mode(fighting, [home, away]) == mode
      CreatureCombat.script_move(fighting, away, 5.0, now)
      assert states(guid) == [state]
    end

    # From the ground it goes home without the ground bit all the way, and who comes by sees it so.
    File.rm_rf!(dir)

    home_bound = %{
      fighting
      | ai: AI.start_evade(fighting.ai),
        entity: %{fighting.entity | position: away}
    }

    CreatureCombat.script_move(home_bound, home, 5.0, now)
    assert states(guid) == [@moving]
    assert ServerEntityCreate.from_creature(home_bound).initial_commands == :explicit
  end

  test "stopped on its prop in a fight it stands at its height, off it on the ground", %{
    cs: cs,
    c: c,
    guid: guid,
    home: {x, y, z} = home
  } do
    now = 1_000_000
    fighting = Creatures.enter_combat(cs, guid, @player, now).creatures[guid]
    beside = Enum.at(c.spawn_def.raised, 1)

    for {to, state} <- [{beside, @still}, {{x + 60.0, y - 5.0, z}, @set_state_default}] do
      moving = CreatureCombat.script_move(fighting, to, 5.0, now)
      _ = states(guid)
      # (a minute later it is there)
      CreatureCombat.held(moving, now + 60_000)
      assert {to, hd(states(guid))} == {to, state}
    end

    assert home == c.spawn_position
  end

  defp player(position, stealthed?) do
    %{
      position: position,
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 50,
      connection: nil,
      stealthed?: stealthed?
    }
  end

  # Its longest way from home, begun now.
  defp set_out(cs, guid, home) do
    now = 1_000_000

    cs =
      Creatures.update(cs, guid, fn %{wander: walks} = c ->
        away = fn {_, to, _} -> AI.distance(CreatureWander.place(walks, home, to), home) end
        leg = walks.legs |> Enum.filter(&match?({0, _, _}, &1)) |> Enum.max_by(away)

        %{
          c
          | wander: %{walks | legs: [leg]},
            wander_at: now,
            entity: %{c.entity | position: home},
            ai: %{c.ai | state: :idle, movement_start_time: nil}
        }
      end)

    until(cs, now, guid, 60, &(&1.ai.state == :wandering), %{@player => player(home, true)})
  end

  defp run(cs, players, now, seconds) do
    Enum.reduce(1..(seconds * 4), {cs, now}, fn n, {cs, now} ->
      now = now + @step_ms
      {cs, _casts} = Creatures.tick(cs, players, now, idle: rem(n, 4) == 0, seed: true)
      {cs, now}
    end)
  end

  defp until(cs, now, guid, seconds, test, players \\ nil) do
    players = players || %{@player => player(cs.creatures[guid].spawn_position, true)}

    Enum.reduce_while(1..(seconds * 4), {cs, now}, fn _n, {cs, now} ->
      {cs, now} = {cs, now + @step_ms}
      {cs, _casts} = Creatures.tick(cs, players, now, idle: true, seed: true)
      if test.(cs.creatures[guid]), do: {:halt, {:ok, cs, now}}, else: {:cont, {cs, now}}
    end)
    |> case do
      {:ok, cs, now} -> {cs, now}
      _ -> flunk("creature #{guid} did not get there in #{seconds} s")
    end
  end

  # The states `guid` was sent since the last call: a ServerEntityCommand of ours starts with SetState (its value) or
  # SetStateDefault; others (a turn) are left out.
  defp states(guid) do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_command, data}} ->
        {:ok, unit, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        {:ok, _time, r} = PacketReader.read_bits(r, 32)
        {:ok, _flags_and_count, r} = PacketReader.read_bits(r, 7)
        {:ok, id, r} = PacketReader.read_bits(r, 5)

        case id do
          @set_state when unit == guid ->
            {:ok, state, _r} = PacketReader.read_bits(r, 32)
            [state | states(guid)]

          @set_state_default when unit == guid ->
            [@set_state_default | states(guid)]

          _other ->
            states(guid)
        end

      {:"$gen_cast", _other} ->
        states(guid)
    after
      0 -> []
    end
  end
end
