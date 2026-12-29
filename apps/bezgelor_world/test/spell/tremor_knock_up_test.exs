defmodule BezgelorWorld.Spell.TremorKnockUpTest do
  @moduledoc """
  Tremor knocks a foe without interrupt armor up (issue 3720). Its Pushback row (84635) names CCStateAdditionalData 308,
  whose spell "Warrior - Tremor - Knockup" (79649) is a ForcedMove of kind 4: 0.1 m away from the Warrior, over 500 ms
  (dataBits03), up an arc of 2 m (dataBits06). The zone set the foe down 0.1 m further, with no arc.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @tremor 36_227
  @grapple 32_132
  @kinetic_energy 6
  @player_id 1
  # ServerEntityCommand's SetPositionKeys.
  @position_keys 3

  setup do
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, @player_id,
        class: 1,
        level: 50,
        position: @pos,
        health: 1_000_000,
        luck: false
      )

    Instance.change_vital(zone, player, @kinetic_energy, 1_000)
    {:ok, zone: zone, world_id: world_id, player: player}
  end

  test "a foe is thrown 2 m up for half a second and lands beside where it stood", ctx do
    foe = foe(ctx)
    {x, y, z} = from = creature(ctx.zone, foe).entity.position

    assert [keys] = arcs(strike(ctx, foe), foe)
    times = Enum.map(keys, &elem(&1, 0))
    heights = for {_, {_, height, _}} <- keys, do: height - y

    assert List.last(times) - hd(times) == 500
    assert hd(heights) == 0.0 and List.last(heights) == 0.0
    # (a key every 100 ms: the ones on either side of the top are at 96% of it)
    assert_in_delta Enum.max(heights), 1.92, 0.001
    assert elem(hd(keys), 1) == from

    {_, {lx, _, lz}} = List.last(keys)
    assert_in_delta :math.sqrt((lx - x) ** 2 + (lz - z) ** 2), 0.1, 0.001
  end

  test "it does not cut its flight short to run after the Warrior, and runs once it has landed",
       ctx do
    foe = foe(ctx)
    Instance.creature_enter_combat(ctx.zone, foe, ctx.player)
    cast(ctx.zone, ctx.player, {:spell4, @tremor}, foe)
    eventually(fn -> creature(ctx.zone, foe)[:airborne_until] end, 10_000)

    # (a flight of 2 s, so that several of its ticks fall in it)
    airborne = now() + 2_000
    landing = creature(ctx.zone, foe).entity.position
    :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :airborne_until, airborne))
    move(ctx.zone, ctx.player, ahead(@pos, 0.0, -20.0))
    collect(1_600, @player_id)

    c = creature(ctx.zone, foe)
    assert CreatureCombat.airborne?(c, now())

    assert c[:move] == nil and c.entity.position == landing,
           "the foe set off while it was in the air"

    assert eventually(fn -> creature(ctx.zone, foe)[:move] end)
    refute Map.has_key?(creature(ctx.zone, foe), :airborne_until)
  end

  test "armor keeps it on the ground", ctx do
    foe = foe(ctx, interrupt_armor: 1)
    assert arcs(strike(ctx, foe), foe) == []
  end

  test "a pull has no arc", ctx do
    pulled = foe(ctx)
    cast(ctx.zone, ctx.player, {:spell4, @grapple}, pulled, 2)
    assert arcs(collect(1_500, @player_id), pulled) == []
  end

  @tag :client_oracle
  test "the client reads the flight", ctx do
    foe = foe(ctx)
    commands = for {:server_entity_command, data} <- strike(ctx, foe), of?(data, foe), do: data
    assert Enum.any?(commands, &(first_command(&1) == @position_keys))
    for data <- commands, do: assert(:ok = ClientOracle.accepts?(:server_entity_command, data))
  end

  defp foe(ctx, opts \\ []) do
    guid =
      spawn_creature(
        ctx.world_id,
        ahead(@pos, 0.0, 3.0),
        [level: 50, health: 50_000_000, luck: false] ++ opts
      )

    view(guid, zone_state(ctx.zone).player_info[ctx.player].connection)
    guid
  end

  # Tremor at the foe: the packets until it is hit, and a little after that.
  defp strike(ctx, foe) do
    before = creature(ctx.zone, foe).entity.health
    flush_sent()
    cast(ctx.zone, ctx.player, {:spell4, @tremor}, foe)
    eventually(fn -> creature(ctx.zone, foe).entity.health < before end, 10_000)
    collect(500, @player_id)
  end

  defp now, do: System.monotonic_time(:millisecond)

  # The position keys, `{time, position}`, of each ServerEntityCommand on `guid` that begins with them.
  defp arcs(packets, guid) do
    for {:server_entity_command, data} <- packets,
        of?(data, guid),
        first_command(data) == @position_keys do
      {:ok, count, r} = data |> commands() |> skip(5) |> PacketReader.read_bits(10)

      {times, r} =
        Enum.map_reduce(1..count, r, fn _, r -> read(PacketReader.read_bits(r, 32)) end)

      {positions, _} =
        Enum.map_reduce(1..count, r, fn _, r ->
          {[x, y, z], r} =
            Enum.map_reduce(1..3, r, fn _, r -> read(PacketReader.read_float32(r)) end)

          {{x, y, z}, r}
        end)

      Enum.zip(times, positions)
    end
  end

  defp of?(<<guid::little-32, _::binary>>, unit), do: guid == unit

  defp first_command(data),
    do: data |> commands() |> PacketReader.read_bits(5) |> read() |> elem(0)

  # After the guid, the time, two flags and the count of commands.
  defp commands(data), do: data |> PacketReader.new() |> skip(32) |> skip(32) |> skip(7)
  defp skip(r, bits), do: r |> PacketReader.read_bits(bits) |> read() |> elem(1)
  defp read({:ok, value, r}), do: {value, r}
end
