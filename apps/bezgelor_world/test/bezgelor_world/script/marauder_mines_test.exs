defmodule BezgelorWorld.Script.MarauderMinesTest do
  @moduledoc """
  GitHub #999 (player reports 546, 972, 1287, 1584): in "Sweep and Clear" (4544, Tremor Ridge, Algoroc) a
  detonated Marauder Mine (Creature2 16718) showed no telegraph and no explosion: the objective advanced and
  the mine vanished. The mine's own Detonate spells (Jabbithole lists 26440 and 26443 for it) were never cast.

  Detonated, the mine now casts at itself "Q4544 - Detonate Mine - Fluff" 26537 and "Q4544 - Mine Disarm
  Explosion" 26443 (2 s, telegraph 2298), the way a disarmed Exile Mine does, and leaves the player's view
  once its explosion has played out. The scripts come from the registry, as on a live server.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @moduletag timeout: 60_000

  @mine 16_718
  @mine_at {3590.29, -1029.813, -4507.244}
  @fluff 26_537
  @explosion 26_443

  setup do
    id = 63_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: 4544, state: 1, flags: 2, objectives: [0], reset: nil})

    scripts =
      for {module, args} <- Registry.lookup(:creature, @mine),
          do: {:creature, [@mine], module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 999_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  # Every packet until `deadline` (monotonic ms), each accepted by the client's parser.
  defp packets_until(deadline) do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        [{op, data} | packets_until(deadline)]
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> []
    end
  end

  defp uint32(payload), do: payload |> PacketReader.new() |> PacketReader.read_uint32() |> elem(1)

  # ServerSpellStart: {cast id, spell4 id, caster}.
  defp start(payload) do
    r = PacketReader.new(payload)
    {:ok, cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {cast_id, spell4, caster}
  end

  test "a detonated mine casts its telegraphed explosion, then leaves the player's view", %{
    id: id,
    zone: zone
  } do
    {x, y, z} = @mine_at
    near = {x + 1.5, y, z}
    conn = connection()

    guid =
      enter(zone, conn,
        id: id,
        position: near,
        character: [faction_id: 166, level: 6],
        health: 100_000
      )

    [%{entity: %{guid: mine}} | _] = creatures_of(zone, @mine, @mine_at, 3.0)
    BezgelorWorld.CreatureViewers.add(mine, conn)

    Instance.player_moved(zone, guid, near, {Telegraph.angle_to(near, @mine_at), 0.0, 0.0})
    _ = collect_packets(300)
    Instance.activate_unit(zone, guid, mine, :cast, 7)

    # The 2 s detonation, then step 8 m away from the 2 s explosion ("avoid the blast damage").
    early = packets_until(System.monotonic_time(:millisecond) + 2_500)
    far = {x + 8.0, y, z}
    Instance.player_moved(zone, guid, far, {Telegraph.angle_to(far, @mine_at), 0.0, 0.0})

    # The explosion and its Finish (held 3 s for its knockback).
    packets = early ++ packets_until(System.monotonic_time(:millisecond) + 8_500)
    indexed = Enum.with_index(packets)

    mine_casts =
      for {:server_spell_start, p} <- packets,
          {cast_id, spell4, ^mine} <- [start(p)],
          do: {cast_id, spell4}

    assert Enum.sort(Enum.map(mine_casts, &elem(&1, 1))) == Enum.sort([@fluff, @explosion]),
           "the mine cast #{inspect(mine_casts)}"

    {explosion, _} = List.keyfind(mine_casts, @explosion, 1)

    finished =
      Enum.find_value(indexed, fn
        {{:server_spell_finish, p}, i} -> if uint32(p) == explosion, do: i
        _ -> nil
      end) || flunk("the explosion was not finished")

    destroyed =
      Enum.find_value(indexed, fn
        {{:server_entity_destroy, p}, i} -> if uint32(p) == mine, do: i
        _ -> nil
      end) || flunk("the spent mine stayed in the player's view")

    assert finished < destroyed, "the mine left the player's view before its explosion ended"
  end

  # GitHub #3792: the explosion hurt who stayed in its circle and threw nobody.
  test "a player who stays by the mine is thrown by its explosion", %{id: id, zone: zone} do
    {x, y, z} = @mine_at
    near = {x + 1.5, y, z}
    conn = connection()

    guid =
      enter(zone, conn,
        id: id,
        position: near,
        character: [faction_id: 166, level: 6],
        health: 100_000,
        luck: false
      )

    [%{entity: %{guid: mine}} | _] = creatures_of(zone, @mine, @mine_at, 3.0)
    BezgelorWorld.CreatureViewers.add(mine, conn)

    Instance.player_moved(zone, guid, near, {Telegraph.angle_to(near, @mine_at), 0.0, 0.0})
    _ = collect_packets(300)
    Instance.activate_unit(zone, guid, mine, :cast, 7)

    thrown? = fn -> is_map_key(player_info(zone, guid), :fall_thrown) end
    assert eventually(thrown?, 8_000), "not thrown"
  end

  defp player_info({world_id, instance_id}, guid) do
    state = GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state)
    state.player_info[guid]
  end
end
