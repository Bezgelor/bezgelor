defmodule BezgelorWorld.Script.MunitionsCacheTest do
  @moduledoc """
  GitHub #4245: in "Fire and Forget" (5021, Gallow Fields, Algoroc) a sabotaged Munitions Cache (Creature2
  19755) counted and vanished without an explosion. The quest has one of its own, "[HAZARD] Q5021 - Knock
  Back" 28157: a circle of 6 m under a 3 s cast, whose DespawnUnit row then takes the cache away. Nothing
  cast it. The scripts come from the registry, as on a live server.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @moduletag timeout: 60_000

  @cache 19_755
  @cache_at {3934.8, -1036.1, -3955.0}
  @explosion 28_157

  setup do
    id = 64_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: 5021, state: 1, flags: 2, objectives: [0], reset: nil})

    scripts =
      for {module, args} <- Registry.lookup(:creature, @cache),
          do: {:creature, [@cache], module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 4_245_000 + System.unique_integer([:positive]),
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

  test "a sabotaged cache casts the quest's explosion, then is gone", %{
    id: id,
    zone: zone
  } do
    {x, y, z} = @cache_at
    near = {x + 1.5, y, z}
    conn = connection()

    guid =
      enter(zone, conn,
        id: id,
        position: near,
        character: [faction_id: 166, level: 6],
        health: 100_000
      )

    [%{entity: %{guid: cache}} | _] = creatures_of(zone, @cache, @cache_at, 3.0)
    BezgelorWorld.CreatureViewers.add(cache, conn)

    Instance.player_moved(zone, guid, near, {Telegraph.angle_to(near, @cache_at), 0.0, 0.0})
    _ = collect_packets(300)
    Instance.activate_unit(zone, guid, cache, :cast, 7)

    # The use, then a step out of the circle, to 8 m.
    early = packets_until(System.monotonic_time(:millisecond) + 2_500)
    far = {x + 8.0, y, z}
    Instance.player_moved(zone, guid, far, {Telegraph.angle_to(far, @cache_at), 0.0, 0.0})

    # The explosion of 3 s, its Finish, and the cache's leaving.
    packets = early ++ packets_until(System.monotonic_time(:millisecond) + 9_500)
    indexed = Enum.with_index(packets)

    cache_casts =
      for {:server_spell_start, p} <- packets,
          {cast_id, spell4, ^cache} <- [start(p)],
          do: {cast_id, spell4}

    assert [{explosion, @explosion}] = cache_casts

    finished =
      Enum.find_value(indexed, fn
        {{:server_spell_finish, p}, i} -> if uint32(p) == explosion, do: i
        _ -> nil
      end) || flunk("the explosion was not finished")

    destroyed =
      Enum.find_value(indexed, fn
        {{:server_entity_destroy, p}, i} -> if uint32(p) == cache, do: i
        _ -> nil
      end) || flunk("the spent cache stayed in the player's view")

    assert finished < destroyed, "the cache was gone before its explosion ended"
  end
end
