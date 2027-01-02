defmodule BezgelorWorld.Combat.CreatureChargeTest do
  @moduledoc """
  A creature's charge takes the time its ForcedMove row gives it (dataBits03): the Plagued Strawgrazer Bull's
  Resounding Charge (53416) runs its 30 m in 2 s. It was put at the end of it at once, so its players saw it
  slide there in a moment, or saw no charge at all (GitHub #1347).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.{CreatureMovement, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityCommand
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  # Resounding Charge: its first phase, 0.7 s into the cast, is a ForcedMove of kind 3 (forward), 30 m in 2000 ms.
  @charge 53_416
  # The Berserker Stalker's Pounce: to its target in 250 ms, its hit (43865) a Proxy on itself at 350 ms.
  @pounce 43_864
  @pounce_hit 43_865
  # Spastic Sinew: 1.25 s of cast, then 30 m in 500 ms.
  @spastic_sinew 61_207
  # Twin Shock Field: 30 m in 7 s and, in the same phase, a Proxy on itself of its field 35032, whose telegraph is on
  # the caster and lasts 7 s too.
  @twin_shock_field 34_981
  @twin_field 35_032
  # The Aggressor's Grinder: it proxies 77937, 45 m in 750 ms. The five areas of 77937, one each 150 ms, are drawn 10 m
  # further on each time, from -2 to 48 m: from where the run began (the warning 14544 is one of 50 m there).
  @grinder 77_970
  @grinder_run 77_937

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp distance({x, _, z}, {px, _, pz}), do: :math.sqrt((x - px) * (x - px) + (z - pz) * (z - pz))

  defp at(ctx, guid), do: creature(ctx.zone, guid).entity.position

  # A creature `away` metres in front of a player, fighting it with `spell`, and where it stands.
  defp fight(ctx, spell, away, change \\ & &1) do
    conn = connection(2)

    player =
      enter_player(ctx.zone, 2, position: @pos, yaw: 0.0, health: 10_000_000, connection: conn)

    start = ahead(@pos, 0.0, away)
    guid = spawn_creature(ctx.world_id, start, health: 100_000)
    view(guid, conn)

    :ok =
      Instance.update_creature(
        ctx.zone,
        guid,
        &(&1 |> Map.put(:attack_override, spell) |> change.())
      )

    Instance.creature_enter_combat(ctx.zone, guid, player)
    {guid, start}
  end

  # The ServerSpellGo packets of the casts of `spell4_id`, in order.
  defp gos(packets, spell4_id) do
    ids =
      for {:server_spell_start, data} <- packets,
          %{spell4_id: ^spell4_id, server_unique_id: id} <- [SpellPacketDecode.start(data)],
          do: id

    for {:server_spell_go, data} <- packets,
        go = SpellPacketDecode.go(data),
        go.server_unique_id in ids,
        do: go
  end

  # The first place it is seen at away from where it stood.
  defp first_seen_away(ctx, guid, start) do
    eventually(
      fn ->
        position = at(ctx, guid)
        distance(position, start) > 0.5 && position
      end,
      5_000,
      "the creature never moved"
    )
  end

  test "a charge runs its way in the time of its row, and its viewers are sent the run", ctx do
    {guid, start} = fight(ctx, @charge, 4.0)
    first = first_seen_away(ctx, guid, start)
    seen_at = System.monotonic_time(:millisecond)

    assert distance(first, start) < 20.0,
           "it was #{distance(first, start)} m away the first time it was seen to move"

    assert %{from: from, to: to, started_at: started, arrives_at: arrives} =
             creature(ctx.zone, guid).move

    assert_in_delta distance(from, to), 30.0, 0.1
    assert arrives - started == 2_000

    commands = CreatureMovement.carry_commands(from, to, 2_000)
    assert %{speed: speed} = Enum.find(commands, &(&1.type == :set_position_path))
    assert_in_delta speed, 15.0, 0.1

    sent = for {:server_entity_command, data} <- collect(200, 2), do: data

    assert Enum.any?(sent, fn <<_guid::binary-size(4), time::little-32, _::binary>> = data ->
             {:ok, w} =
               ServerEntityCommand.write(
                 %ServerEntityCommand{
                   guid: guid,
                   time: time,
                   server_controlled: true,
                   commands: commands
                 },
                 PacketWriter.new()
               )

             data == PacketWriter.to_binary(w)
           end)

    eventually(
      fn -> distance(at(ctx, guid), start) > 29.9 end,
      5_000,
      "it did not reach the end of its charge"
    )

    assert System.monotonic_time(:millisecond) - seen_at >= 600
    assert_consistent(ctx.zone)
  end

  test "a creature stunned on its charge stops where it has got to", ctx do
    {guid, start} = fight(ctx, @charge, 4.0)
    first_seen_away(ctx, guid, start)

    :ok =
      Instance.update_creature(ctx.zone, guid, fn c ->
        aura = %{
          effect_unique_id: 900_001,
          cast_key: 1,
          spell4_id: 1,
          cc_state: 0,
          expires_at: nil,
          caster_guid: c.ai.target_guid
        }

        Map.put(c, :auras, %{900_001 => aura})
      end)

    eventually(
      fn -> Map.get(creature(ctx.zone, guid), :move) == nil end,
      1_500,
      "the stun did not stop it"
    )

    assert distance(at(ctx, guid), start) < 29.0
  end

  test "a creature keeps the facing of its charge until it arrives", ctx do
    {guid, start} = fight(ctx, @spastic_sinew, 4.0)
    first_seen_away(ctx, guid, start)

    under_way =
      Stream.repeatedly(fn ->
        Process.sleep(15)
        creature(ctx.zone, guid)
      end)
      |> Enum.take_while(
        &(match?(%{carried: true}, Map.get(&1, :move)) and
            distance(&1.entity.position, start) < 29.0)
      )

    assert length(under_way) > 5
    assert Enum.all?(under_way, &Map.has_key?(&1, :facing_held)), "it turned on its way"
  end

  test "a field a creature casts on itself as it sets off starts there and goes with it", ctx do
    {guid, start} = fight(ctx, @twin_shock_field, 4.0)
    first_seen_away(ctx, guid, start)

    assert %{started_at: started, arrives_at: arrives} = creature(ctx.zone, guid).move
    assert arrives - started == 7_000

    assert [%{initial_positions: [%{unit_id: ^guid, position: placed} | _]} | _] =
             gos(collect(500, 2), @twin_field)

    assert distance(placed, start) < 5.0,
           "the field began #{distance(placed, start)} m into the charge"
  end

  test "Grinder's areas lie along the run from where it began", ctx do
    far = enter_player(ctx.zone, 3, position: ahead(@pos, 0.0, -30.0), health: 10_000_000)
    {_guid, _start} = fight(ctx, @grinder, 30.0)

    packets =
      eventually(
        fn ->
          packets = Process.get(:seen, []) ++ collect(100, 2)
          Process.put(:seen, packets)
          length(gos(packets, @grinder_run)) >= 5 && packets
        end,
        10_000,
        "it never ran"
      )

    [first | _] = gos = gos(packets, @grinder_run)

    hit =
      for go <- gos, go.server_unique_id == first.server_unique_id, id <- go.target_ids, do: id

    assert BezgelorCore.EntityId.player(2) in hit
    refute far in hit
  end

  test "a leap takes its time too, and the hit it casts at its landing lands there", ctx do
    {guid, start} = fight(ctx, @pounce, 15.0)
    first_seen_away(ctx, guid, start)

    # Where it stood as the hit was cast: at the end of the leap, 1.5 m from its target.
    assert [%{initial_positions: [%{unit_id: ^guid, position: placed} | _]} | _] =
             gos(collect(800, 2), @pounce_hit)

    assert_in_delta distance(placed, @pos), 1.5, 0.1
  end

  test "a scripted creature's charge is made at once, as before", ctx do
    {guid, start} = fight(ctx, @charge, 4.0, &Map.put(&1, :script_flags, %{}))
    first = first_seen_away(ctx, guid, start)
    assert_in_delta distance(first, start), 30.0, 0.1
  end
end
