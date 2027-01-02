defmodule BezgelorWorld.Script.ExileMinesTest do
  @moduledoc """
  The Exile Mines of "Beware of Mines and Scrabions" (5593; `BezgelorWorld.Scripts.DisarmedMines`), at a
  mine of Mondo's Beachhead (world 870): disarmed, the mine casts 26537 and its explosion 30675 at
  itself, and 30675's DespawnUnit takes it away.

  Test report N20 (2026-12-05): the camera stayed on the mine after it went off. The mine was destroyed
  on the client (ServerEntityDestroy, 100 ms after the explosion) while its explosion cast and the
  player's disarm on it were still open there (their ServerSpellFinish came 1 and 3 s later). It now
  leaves once its own casts have ended, so every spell naming it is finished before it is destroyed.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.DisarmedMines

  @moduletag timeout: 60_000

  @mine_at {-8116.2, -995.7, -189.7}

  setup do
    id = 62_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: 5593, state: 1, flags: 2, objectives: [0, 0], reset: nil})

    zone = start_zone(world_id: 870, scripts: [{:creature, [24_251], DisarmedMines, nil}])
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

  # ServerSpellStart: {cast id, caster, primary target}.
  defp start(payload) do
    r = PacketReader.new(payload)
    {:ok, cast_id, r} = PacketReader.read_uint32(r)
    {:ok, _spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, r} = PacketReader.read_uint32(r)
    {:ok, _unused, r} = PacketReader.read_uint16(r)
    {:ok, target, _} = PacketReader.read_uint32(r)
    {cast_id, caster, target}
  end

  # ServerSpellConfirmCast: the player's own cast (client cast id, server cast id, primary target).
  defp confirmed(payload) do
    r = PacketReader.new(payload)
    {:ok, _client_cast_id, r} = PacketReader.read_uint32(r)
    {:ok, cast_id, r} = PacketReader.read_uint32(r)
    {:ok, target, _} = PacketReader.read_uint32(r)
    {cast_id, target}
  end

  test "a disarmed mine is destroyed only after every spell naming it has finished", %{
    id: id,
    zone: zone
  } do
    {x, y, z} = @mine_at
    # (within the 5 m from which it is disarmed, outside the 1.5 m at which it goes off by itself)
    near = {x + 2.5, y, z}
    conn = connection()

    guid =
      enter(zone, conn,
        id: id,
        position: near,
        character: [faction_id: 166, level: 10],
        health: 100_000
      )

    [%{entity: %{guid: mine}} | _] = creatures_of(zone, 24_251, @mine_at, 3.0)
    BezgelorWorld.CreatureViewers.add(mine, conn)

    Instance.player_moved(zone, guid, near, {Telegraph.angle_to(near, @mine_at), 0.0, 0.0})
    _ = collect_packets(300)
    Instance.activate_unit(zone, guid, mine, :cast, 7)

    # The 2 s disarm, then step 8 m away from the 5 s explosion (as the report did).
    early = packets_until(System.monotonic_time(:millisecond) + 2_500)
    far = {x + 8.0, y, z}
    Instance.player_moved(zone, guid, far, {Telegraph.angle_to(far, @mine_at), 0.0, 0.0})

    # The explosion (5 s) and the casts' ends.
    packets = early ++ packets_until(System.monotonic_time(:millisecond) + 9_500)
    indexed = Enum.with_index(packets)

    disarm =
      Enum.find_value(packets, fn
        {:server_spell_confirm_cast, p} -> with {cast_id, ^mine} <- confirmed(p), do: cast_id
        _ -> nil
      end) || flunk("the disarm was not confirmed")

    mine_casts =
      for {:server_spell_start, p} <- packets, {cast_id, ^mine, _} = start(p), do: cast_id

    assert length(mine_casts) == 2, "the mine cast #{inspect(mine_casts)}"

    destroyed =
      Enum.find_value(indexed, fn
        {{:server_entity_destroy, p}, i} -> if uint32(p) == mine, do: i
        _ -> nil
      end) || flunk("the mine was not despawned")

    for cast_id <- [disarm | mine_casts] do
      finished =
        Enum.find_value(indexed, fn
          {{:server_spell_finish, p}, i} -> if uint32(p) == cast_id, do: i
          _ -> nil
        end)

      assert finished, "cast #{cast_id} was not finished"
      assert finished < destroyed, "cast #{cast_id} was finished after the mine was destroyed"
    end
  end
end
