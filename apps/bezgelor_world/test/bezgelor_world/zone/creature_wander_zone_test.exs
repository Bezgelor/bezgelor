defmodule BezgelorWorld.Zone.CreatureWanderZoneTest do
  @moduledoc """
  Idle creatures walk about (#1291) in a running zone: the Northern Wilds with its captured creatures. The pace
  (5 to 15 s between walks) is not waited for: the test makes a creature's next walk due.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureCombat, CreatureWander}

  @moduletag timeout: 180_000
  @wilds 426

  setup context do
    zone = start_zone(world_id: @wilds, load_timeout: 60_000)

    # A walker nothing hostile stands beside: the player stands 30 m off, out of every aggro range.
    walker =
      zone
      |> Instance.creatures_in_range({4400.0, -740.0, -5550.0}, 2_000.0, false)
      |> Enum.filter(&(not Map.get(context, :fights, false) or fights_back?(&1)))
      |> Enum.filter(&(not Map.get(context, :gossips, false) or gossips?(&1)))
      |> Enum.find(&walks_far?(zone, &1.entity.guid))

    guid = walker.entity.guid
    {x, y, z} = home = walker.spawn_position
    enter(zone, connection(), position: {x + 30.0, y, z}, health: 1_000_000)
    show(zone, guid)
    # It has seen a player now, and always goes straight back home from another place.
    Instance.update_creature(zone, guid, &put_in(&1, [:wander, :home], 1.0))
    {:ok, zone: zone, guid: guid, home: home}
  end

  # Does it fight, and live through a hit of 1? (Critters with 1 health are combatants too: they die of it.)
  defp fights_back?(c), do: CreatureCombat.combatant?(c) and c.entity.health > 1

  # The players in range who don't see the creature yet are sent it, and what it does from now on. (A real connection
  # does this itself as its player moves, `BezgelorProtocol.CreatureView`; a test's does not.)
  defp show({world, instance}, guid),
    do: send(GenServer.whereis(Instance.via_tuple(world, instance)), {:introduce_creature, guid})

  # Has it a walk of 5 m or more from home (some 2 s of walking and more)?
  defp walks_far?(zone, guid) do
    case state(zone, guid) do
      %{wander: walks} -> leg_length(walks, farthest(walks)) >= 5.0
      _ -> false
    end
  end

  # A person who only says a line or two, and keeps a post.
  defp gossips?(%{entity: %{creature_id: id}} = c) do
    {:ok, row} = Store.get_creature_full(id)
    (row[:gossipSetId] || 0) > 0 and match?(%{wander: %{post: true}}, c)
  end

  # The longest walk from home, and how far it leads.
  defp farthest(walks) do
    walks.legs |> Enum.filter(&match?({0, _, _}, &1)) |> Enum.max_by(&leg_length(walks, &1))
  end

  defp leg_length(walks, {0, to, _bends}),
    do: AI.distance(CreatureWander.place(walks, {0.0, 0.0, 0.0}, to), {0.0, 0.0, 0.0})

  # The creature as the zone has it.
  defp state(zone, guid) do
    test = self()

    Instance.update_creature(zone, guid, fn c ->
      send(test, {:creature, c})
      c
    end)

    assert_receive {:creature, c}
    c
  end

  defp due(zone, guid),
    do:
      Instance.update_creature(
        zone,
        guid,
        &Map.put(&1, :wander_at, System.monotonic_time(:millisecond))
      )

  # Its next walk is due now: wait until it is on it.
  defp walk(zone, guid) do
    assert eventually(
             fn ->
               c = state(zone, guid)
               if c.ai.state == :idle, do: due(zone, guid)
               c.ai.state == :wandering
             end,
             20_000
           )
  end

  # The creature on a walk with more than 3 m to go. It has only its longest one from now on.
  defp walk_off(zone, guid) do
    Instance.update_creature(zone, guid, &put_in(&1, [:wander, :legs], [farthest(&1.wander)]))
    walk(zone, guid)
    c = state(zone, guid)

    if c.ai.state == :wandering and left(c) > 3.0 do
      c
    else
      Process.sleep(50)
      walk_off(zone, guid)
    end
  end

  # How far the walk has yet to go, from where the creature is.
  defp left(c), do: AI.distance(at(c), List.last(c.ai.movement_path))

  # The player was sent the creature's movement.
  defp assert_told(guid) do
    data = await_packet(:server_entity_command, 5_000)
    unless SpellPacketDecode.entity_command(data).guid == guid, do: assert_told(guid)
  end

  defp at(c), do: CreatureCombat.current_position(c, System.monotonic_time(:millisecond))

  test "a creature walks off, the player is told, and it comes back home", %{
    zone: zone,
    guid: guid,
    home: home
  } do
    walk(zone, guid)
    assert_told(guid)
    assert eventually(fn -> state(zone, guid).ai.state == :idle end, 30_000)
    away = state(zone, guid)
    assert AI.distance(away.entity.position, home) > 1.0

    walk(zone, guid)
    assert eventually(fn -> state(zone, guid).ai.state == :idle end, 30_000)
    back = state(zone, guid)
    assert AI.distance(back.entity.position, home) < 0.01
    assert back.spawn_position == home
    assert script_errors(zone) == []
  end

  test "a click stops it where it is, and so do a talk and a cast at it", %{
    zone: zone,
    guid: guid
  } do
    for turn_to <- [
          fn -> Instance.set_target(zone, player_guid(), guid) end,
          fn -> Instance.entity_interact(zone, player_guid(), guid) end,
          fn -> Instance.activate_unit(zone, player_guid(), guid, :plain) end,
          fn -> Instance.activate_unit(zone, player_guid(), guid, :cast) end,
          # (Relentless Strikes, far out of its range: the cast is refused, and it was still meant for it.)
          fn ->
            Instance.cast_spell(zone, player_guid(), %{spell4_id: 18_309, target_id: guid})
          end
        ] do
      place = List.last(walk_off(zone, guid).ai.movement_path)
      turn_to.()
      assert eventually(fn -> state(zone, guid).ai.state == :idle end, 2_000)
      c = state(zone, guid)
      assert c.wander_at - System.monotonic_time(:millisecond) > 5_000
      # It stands where it had got to, not at the end of the walk.
      assert at(c) == c.entity.position
      assert AI.distance(c.entity.position, place) > 1.0
    end

    assert script_errors(zone) == []
  end

  @tag gossips: true
  test "a guard who says a line stops for a click, stands to be read, and goes back to the post",
       %{
         zone: zone,
         guid: guid,
         home: home
       } do
    c = walk_off(zone, guid)
    place = List.last(c.ai.movement_path)
    flush()

    # The click: the unit is selected.
    Instance.set_target(zone, player_guid(), guid)
    assert eventually(fn -> state(zone, guid).ai.state == :idle end, 2_000)
    c = state(zone, guid)
    stood = c.entity.position
    assert AI.distance(stood, place) > 1.0
    assert AI.distance(await_stop(guid), stood) < 0.01

    # It stands for ten seconds at the least, and the player is told of nothing more.
    assert c.wander_at - System.monotonic_time(:millisecond) > CreatureWander.hold_ms() - 2_500
    Process.sleep(CreatureWander.hold_ms() - 3_000)
    c = state(zone, guid)
    assert c.ai.state == :idle
    assert c.entity.position == stood
    assert told(guid) == []

    # Then it goes on, and home to its post.
    walk(zone, guid)
    assert eventually(fn -> at_home?(zone, guid, home) end, 60_000)
    assert script_errors(zone) == []
  end

  # Does it stand at its home? (Its next walk is due at once when it stands elsewhere.)
  defp at_home?(zone, guid, home) do
    c = state(zone, guid)
    home? = c.ai.state == :idle and AI.distance(c.entity.position, home) < 0.01
    if c.ai.state == :idle and not home?, do: due(zone, guid)
    home?
  end

  # Where the player was told that the creature stops. (The way it was on may come first: the packets take a moment.)
  defp await_stop(guid) do
    with %{guid: ^guid, commands: commands} <-
           SpellPacketDecode.entity_command(await_packet(:server_entity_command, 5_000)),
         {:set_position, at} <- List.keyfind(commands, :set_position, 0) do
      at
    else
      _other -> await_stop(guid)
    end
  end

  # The commands for this creature among what the player has been sent so far.
  defp told(guid) do
    receive do
      {:sent, :server_entity_command, data, _verdict} ->
        case SpellPacketDecode.entity_command(data) do
          %{guid: ^guid, commands: commands} -> [commands | told(guid)]
          _other -> told(guid)
        end

      {:sent, _opcode, _data, _verdict} ->
        told(guid)
    after
      0 -> []
    end
  end

  # (many who walk are no fighters: those never go into combat)
  @tag fights: true
  test "a fight ends its walk", %{zone: zone, guid: guid, home: home} do
    walk(zone, guid)
    damage(zone, guid, player_guid(), 1)
    assert eventually(fn -> state(zone, guid).ai.state in [:combat, :evade] end, 5_000)
    c = state(zone, guid)
    assert c.spawn_position == home
    refute c.ai.state == :wandering
    assert script_errors(zone) == []
  end

  # The points of the path a creature's movement packet has: a state, two defaults, the path.
  defp path(data) do
    r = PacketReader.new(data)
    {:ok, guid, r} = PacketReader.read_uint32(r)
    {:ok, _time, r} = PacketReader.read_uint32(r)
    {:ok, _flags, r} = PacketReader.read_bits(r, 2)

    with {:ok, 4, r} <- PacketReader.read_bits(r, 5),
         {:ok, 24, r} <- PacketReader.read_bits(r, 5),
         {:ok, _state, r} <- PacketReader.read_bits(r, 32),
         {:ok, 13, r} <- PacketReader.read_bits(r, 5),
         {:ok, _blend, r} <- PacketReader.read_bits(r, 1),
         {:ok, 21, r} <- PacketReader.read_bits(r, 5),
         {:ok, _blend, r} <- PacketReader.read_bits(r, 1),
         {:ok, 4, r} <- PacketReader.read_bits(r, 5) do
      {:ok, count, r} = PacketReader.read_bits(r, 10)
      {points, _r} = Enum.map_reduce(1..count, r, fn _, r -> point(r) end)
      {guid, points}
    else
      _ -> {guid, nil}
    end
  end

  defp point(r) do
    Enum.map_reduce(1..3, r, fn _, r ->
      {:ok, bits, r} = PacketReader.read_bits(r, 32)
      <<value::little-float-32>> = <<bits::little-unsigned-32>>
      {value, r}
    end)
    |> then(fn {xyz, r} -> {List.to_tuple(xyz), r} end)
  end

  defp flush do
    receive do
      {:sent, _opcode, _data, _verdict} -> flush()
    after
      0 -> :ok
    end
  end

  defp await_path(guid) do
    case path(await_packet(:server_entity_command, 5_000)) do
      {^guid, [_ | _] = points} -> points
      _other -> await_path(guid)
    end
  end

  test "a player who comes while it walks sees the rest of the walk, from where it is", %{
    zone: zone,
    guid: guid,
    home: {x, y, z}
  } do
    enter(zone, connection(), id: 2_002, position: {x + 30.0, y, z + 5.0}, health: 1_000_000)
    # Long enough to come in the middle of.
    c = walk_off(zone, guid)
    begun = c.ai.movement_start_time
    left = begun + div(c.ai.movement_duration, 2) - System.monotonic_time(:millisecond)
    Process.sleep(max(left, 0))
    # What the first player was sent of it is not looked at.
    flush()
    before = at(state(zone, guid))

    # The second player gets it in view.
    show(zone, guid)
    [first | _] = points = await_path(guid)
    c = state(zone, guid)
    assert c.ai.movement_start_time == begun, "it was the same walk"

    # It appears on the way it has yet to go, not at the start or the end of the walk.
    assert AI.distance(List.last(points), List.last(c.ai.movement_path)) < 0.01
    assert AI.distance(first, List.last(points)) <= AI.distance(before, List.last(points)) + 0.05
    assert AI.distance(first, List.last(points)) >= AI.distance(at(c), List.last(points)) - 0.05
    assert script_errors(zone) == []
  end
end
