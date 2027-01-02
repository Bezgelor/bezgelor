defmodule BezgelorWorld.Zone.EntityCommandClientRulesTest do
  @moduledoc """
  The ServerEntityCommand messages a player is sent for the units around it, checked against the rules of the
  client's handler (0x14057a830): it applies the commands in order (0x1405b4ab0) and the whole message fails
  ("Failure Handling network message: Invalid or foreign Message Id #1592", the connection lost) when one of them
  fails:

  * SetPositionPath (4, 0x140781300): the speed (a packed float) below 1e-5 fails (0x80004005); the path itself
    (0x140783910) fails with no point, a Catmull-Rom path with fewer than 3, or a spline type above 1
    (0x80070057).
  * SetPositionSpline (5, 0x140781780 -> 0x140633cb0): the spline must be one the client loaded for the world
    it is in (0x140633380): a Spline2 row of that world, or of a world of type 4. Any other id fails.
  * A command id the client has no case for (above 29) fails.

  Case A24 (owner, vm1, 2026-12-06 19:37): the dialog came up at the Whitevale landing of Thayd's ship (67490),
  Thermock Hold, world 51, as the units round it were sent.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.{CreatureMovement, CreatureView, PacketReader}
  alias BezgelorWorld.Zone.{Creatures, Platforms}

  @whitevale_landing {4494.862793, -936.572693, -572.034485}
  @view 220.0

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp loaded(world, now) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world)
    {_, cs} = Creatures.load_spawns(Creatures.new(world), spawns: defs)
    {cs, _platforms} = Platforms.index(cs, now)
    cs
  end

  # -- the client's reading of ServerEntityCommand (NexusForever's model, the writer's layout) ----------------

  @doc false
  def decode(bin) do
    r = PacketReader.new(bin)
    {:ok, guid, r} = PacketReader.read_uint32(r)
    {:ok, _time, r} = PacketReader.read_uint32(r)
    {:ok, _reset, r} = PacketReader.read_bits(r, 1)
    {:ok, _server, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_bits(r, 5)
    {guid, commands(r, count)}
  end

  defp commands(_r, 0), do: []

  defp commands(r, n) do
    {:ok, id, r} = PacketReader.read_bits(r, 5)
    {command, r} = command(id, r)
    [command | commands(r, n - 1)]
  end

  defp u32(r), do: PacketReader.read_bits(r, 32) |> then(fn {:ok, v, r} -> {v, r} end)

  defp f32(r) do
    {v, r} = u32(r)
    <<f::little-float-32>> = <<v::little-unsigned-32>>
    {f, r}
  end

  defp bits(r, n), do: PacketReader.read_bits(r, n) |> then(fn {:ok, v, r} -> {v, r} end)

  defp vec(r) do
    {x, r} = f32(r)
    {y, r} = f32(r)
    {z, r} = f32(r)
    {{x, y, z}, r}
  end

  # IEEE half, as the client unpacks it (0x1401c9770).
  defp half(r) do
    import Bitwise
    {h, r} = bits(r, 16)
    sign = if band(h, 0x8000) != 0, do: -1.0, else: 1.0
    e = band(bsr(h, 10), 0x1F)
    m = band(h, 0x3FF)

    v =
      cond do
        e == 0 -> m / 1024 * :math.pow(2, -14)
        e == 31 -> 65_504.0
        true -> (1 + m / 1024) * :math.pow(2, e - 15)
      end

    {sign * v, r}
  end

  defp command(1, r), do: u32(r) |> then(fn {u, r} -> {{:set_platform, u}, r} end)

  defp command(2, r) do
    {p, r} = vec(r)
    {_, r} = bits(r, 1)
    {{:set_position, p}, r}
  end

  defp command(4, r) do
    {count, r} = bits(r, 10)
    {points, r} = Enum.map_reduce(List.duplicate(nil, count), r, fn _, r -> vec(r) end)
    {speed, r} = half(r)
    {type, r} = bits(r, 2)
    {mode, r} = bits(r, 4)
    {_offset, r} = u32(r)
    {_blend, r} = bits(r, 1)
    {{:set_position_path, %{points: points, speed: speed, type: type, mode: mode}}, r}
  end

  defp command(5, r) do
    {spline, r} = u32(r)
    {speed, r} = f32(r)
    {t, r} = f32(r)
    {_, r} = half(r)
    {_, r} = half(r)
    {_, r} = half(r)
    {mode, r} = bits(r, 4)
    {_offset, r} = u32(r)
    {_, r} = bits(r, 3)
    {{:set_position_spline, %{spline: spline, speed: speed, t: t, mode: mode}}, r}
  end

  defp command(11, r) do
    {x, r} = half(r)
    {y, r} = half(r)
    {z, r} = half(r)
    {_, r} = bits(r, 1)
    {{:set_move, {x, y, z}}, r}
  end

  defp command(14, r) do
    {p, r} = vec(r)
    {_, r} = bits(r, 1)
    {{:set_rotation, p}, r}
  end

  # SetRotationSpline, 118 bits (the client's pack 0x1400ae910): spline, speed (packed, 16 bits), time
  # parameter, mode, offset, blend, adjust speed to length.
  defp command(16, r) do
    {spline, r} = u32(r)
    {_speed, r} = half(r)
    {t, r} = f32(r)
    {mode, r} = bits(r, 4)
    {_offset, r} = u32(r)
    {_, r} = bits(r, 2)
    {{:set_rotation_spline, %{spline: spline, t: t, mode: mode}}, r}
  end

  defp command(18, r) do
    {u, r} = u32(r)
    {_, r} = bits(r, 1)
    {{:face_unit, u}, r}
  end

  defp command(id, r) when id in [24, 27] do
    {v, r} = u32(r)
    {{id, v}, r}
  end

  defp command(id, r) when id in [10, 13, 21, 26, 29] do
    {_, r} = bits(r, 1)
    {id, r}
  end

  defp command(id, r), do: {{:unknown, id}, r}

  # -- the client's rules --------------------------------------------------------------------------------------

  @doc false
  def failures(commands, world_id) do
    Enum.flat_map(commands, fn
      {:set_position_path, %{speed: speed}} when speed < 1.0e-5 ->
        [{:path_speed, speed}]

      {:set_position_path, %{points: []}} ->
        [:path_no_point]

      {:set_position_path, %{type: 1, points: p}} when length(p) < 3 ->
        [:catmull_rom_short]

      {:set_position_path, %{type: t}} when t > 1 ->
        [{:path_type, t}]

      {:set_position_spline, %{spline: id}} ->
        if loaded?(id, world_id), do: [], else: [{:spline_not_loaded, id}]

      {:unknown, id} when id > 29 ->
        [{:unknown_command, id}]

      _ ->
        []
    end)
  end

  defp loaded?(spline_id, world_id) do
    with {:ok, %{world_id: spline_world}} <- Store.get_spline(spline_id) do
      spline_world == world_id or match?({:ok, %{type: 4}}, Store.get_world(spline_world))
    else
      _ -> false
    end
  end

  defp bad_packets(creatures, world_id) do
    for c <- creatures,
        {:server_entity_command, bin} <- CreatureView.packets_for(c),
        {guid, commands} = decode(bin),
        (f = failures(commands, world_id)) != [],
        do: %{
          creature: c.entity.creature_id,
          guid: guid,
          at: c.entity.position,
          failures: f,
          commands: commands
        }
  end

  test "the units round the Whitevale landing (Thermock Hold) are sent commands the client accepts" do
    now = System.monotonic_time(:millisecond)
    cs = loaded(51, now)

    near =
      cs
      |> Creatures.list()
      |> Enum.filter(&(dist(&1.entity.position, @whitevale_landing) <= @view))

    assert length(near) > 50

    assert bad_packets(near, 51) == []
  end

  # Thermock Hold's two Plainswatch patrols (21776, 53 and 75 m from the landing) walked 1052 and 1713 path points
  # a lap until they took the table's times: SetPositionPath counts its points in 10 bits (at most 1023), so the client read 28 and 689 of them and
  # took the next point's bytes for the speed (-255.0, -26.6): the message failed as the lap started in view.
  test "a path of more points than the count holds is sent whole from end to end" do
    path =
      for i <- 0..1_712, do: {20.0 * :math.cos(i / 10), 0.0, 20.0 * :math.sin(i / 10)}

    {_, commands} = decode(CreatureMovement.encode(1, CreatureMovement.path_commands(path, 3.0)))
    assert failures(commands, 51) == []
    assert [%{points: sent, speed: speed}] = for({:set_position_path, p} <- commands, do: p)
    assert length(sent) == 1_023
    assert_in_delta speed, 3.0, 0.01
    assert dist(hd(sent), hd(path)) < 0.01
    assert dist(List.last(sent), List.last(path)) < 0.01
  end

  # A captured patrol follows the client's own spline: one command as it sets out. The two Plainswatch patrols (21776), whose
  # round leaves the view of where it starts, are under way from the zone's load on.
  test "the patrols round the landing set out along splines the client has" do
    starts =
      for c <- patrols_near_landing(&loaded(&1, System.monotonic_time(:millisecond))), ai <- on_its_way(c) do
        {_elapsed, t} = BezgelorCore.AI.spline_progress(ai, System.monotonic_time(:millisecond))
        bin = CreatureMovement.encode(c.entity.guid, CreatureMovement.spline_commands(ai.patrol_spline, t))
        {c.entity.creature_id, ai.patrol_spline, decode(bin) |> elem(1)}
      end

    assert Enum.count(starts, fn {id, _, _} -> id == 21_776 end) == 2
    assert Enum.any?(starts, fn {id, _, _} -> id != 21_776 end)

    bad =
      for {id, %{spline_id: spline, mode: mode}, commands} <- starts,
          sent = for({:set_position_spline, s} <- commands, do: {s.spline, s.mode}),
          f = failures(commands, 51),
          f != [] or sent != [{spline, mode}],
          do: {id, spline, mode, sent, f}

    assert bad == []
  end

  # A patrol whose spline the client could not follow walks the spline's points instead, leg by leg.
  test "the patrols round the landing without their splines start paths the client reads whole" do
    patrols =
      patrols_near_landing(fn world ->
        {:ok, defs, _designed} = Creatures.world_spawn_defs(world)

        defs =
          for %{spline_config: %{} = config} = spawn <- defs,
              do: %{spawn | spline_config: %{config | spline_id: 0}}

        {_, cs} = Creatures.load_spawns(Creatures.new(world), spawns: defs)
        cs
      end)

    paths = for c <- patrols, segment <- patrol_segments(c.ai, c.entity.position, 6), do: {c, segment}
    assert paths != []

    bad =
      for {c, {path, speed}} <- paths,
          {_, commands} =
            decode(
              CreatureMovement.encode(c.entity.guid, CreatureMovement.path_commands(path, speed))
            ),
          f = failures(commands, 51),
          [%{points: sent}] = for({:set_position_path, p} <- commands, do: p),
          f != [] or dist(hd(sent), hd(path)) > 0.01 or
            dist(List.last(sent), List.last(path)) > 0.01,
          do: {c.entity.creature_id, length(path), length(sent), f}

    assert bad == []
  end

  defp on_its_way(%{ai: %{state: :patrol, patrol_spline: %BezgelorCore.Spline{}} = ai}), do: [ai]

  defp on_its_way(c) do
    case BezgelorCore.AI.tick(c.ai, %{position: c.entity.position, attack_speed: 2000}) do
      {:start_spline_patrol, ai, _position} -> [ai]
      _ -> []
    end
  end

  defp patrols_near_landing(load) do
    51
    |> load.()
    |> Creatures.list()
    |> Enum.filter(&(&1.ai.patrol_enabled and dist(&1.entity.position, @whitevale_landing) <= @view))
  end

  # The paths the AI starts one after the other (Zone.Creatures broadcasts each with path_commands/2).
  defp patrol_segments(ai, position, n) do
    Enum.reduce_while(1..(n * 4), {ai, position, []}, fn _, {ai, pos, acc} ->
      ai =
        if ai.movement_start_time,
          do: %{ai | movement_start_time: ai.movement_start_time - 10_000_000},
          else: ai

      ai = if ai.patrol_pause_until, do: %{ai | patrol_pause_until: 0}, else: ai

      case BezgelorCore.AI.tick(ai, %{position: pos, attack_speed: 2000}) do
        {:start_patrol, new_ai} ->
          acc = [{new_ai.movement_path, new_ai.patrol_speed} | acc]

          if length(acc) >= n,
            do: {:halt, {new_ai, pos, acc}},
            else: {:cont, {new_ai, List.last(new_ai.movement_path), acc}}

        {_, new_ai} when is_struct(new_ai) ->
          {:cont, {new_ai, pos, acc}}

        {_, new_ai, new_pos} when is_struct(new_ai) ->
          {:cont, {new_ai, new_pos, acc}}

        :none ->
          {:cont, {ai, pos, acc}}
      end
    end)
    |> elem(2)
    |> Enum.reverse()
  end

  # -- the client's facing of a unit the server moves ---------------------------------------------------------
  #
  # The client's movement tick (0x1405b5070) turns a server-moved unit to face its move vector, over the facing
  # its rotation commands give it, when the unit's state has bit 0x2 (Move) and the move vector is not zero
  # (|move|^2 >= 1e-10, 0x140c4a548): `if (|move|^2 < 1e-10 || (state & 2) == 0)` keeps the rotation; otherwise
  # the yaw is the move's heading (turned by pi when it points backwards, dot < -0.5), with a +-pi/4 strafe turn
  # (0x3f490fdb, 0xbf490fdb) in the same branch. SetMoveDefaults (13, 0x140715270 -> 0x140782450) makes the
  # move vector the unit's +0xfa0, which the position track (0x1407142a0) fills with its SetPositionSpline's
  # velocity. So a platform sent Move and SetMoveDefaults faces where its path goes, not as SetRotationSpline
  # says: for a lift, whose path is up and down, the heading of the float noise and small drifts across it.
  #
  # Case A9 (owner, vm1 build 6d66452554, 2026-12-06): lifts wiggle along the way; the Walker's Bluff elevator
  # turns about 45 degrees on landing and take-off and hits the floor.
  @doc false
  def faces_from_movement?(commands) do
    state =
      Enum.reduce(commands, 0, fn
        {24, v}, _ -> v
        _, s -> s
      end)

    move =
      Enum.reduce(commands, {0.0, 0.0, 0.0}, fn
        {:set_move, v}, _ -> v
        13, _ -> :spline_velocity
        _, m -> m
      end)

    moving =
      case move do
        :spline_velocity -> Enum.any?(commands, &match?({:set_position_spline, _}, &1))
        {x, y, z} -> x * x + y * y + z * z >= 1.0e-10
      end

    Bitwise.band(state, 0x2) != 0 and moving
  end

  for {name, creature_id, at} <- [
        {"the Walker's Bluff elevator", 52_712, {4312.0, -714.0, -1607.0}},
        {"lift 1 (N22, Celestion)", 33_523, {3125.0, -946.0, -1792.0}}
      ] do
    test "#{name} faces as its rotation spline says, not where its path goes" do
      cs = loaded(51, System.monotonic_time(:millisecond))

      platform =
        cs
        |> Creatures.list()
        |> Enum.filter(&(&1.entity.creature_id == unquote(creature_id)))
        |> Enum.min_by(&dist(&1.entity.position, unquote(Macro.escape(at))))

      assert %{platform: %{spline: %{spline_id: spline_id}}} = platform

      [commands] =
        for {:server_entity_command, bin} <- CreatureView.packets_for(platform),
            {_guid, commands} = decode(bin),
            do: commands

      assert [{:set_rotation_spline, %{spline: ^spline_id}}] =
               Enum.filter(commands, &match?({:set_rotation_spline, _}, &1))

      assert [{:set_position_spline, %{spline: ^spline_id}}] =
               Enum.filter(commands, &match?({:set_position_spline, _}, &1))

      refute faces_from_movement?(commands),
             "the client turns it to its move vector: #{inspect(commands)}"
    end
  end

  test "every unit of world 51 is sent commands the client accepts" do
    cs = loaded(51, System.monotonic_time(:millisecond))
    assert bad_packets(Creatures.list(cs), 51) == []
  end
end
