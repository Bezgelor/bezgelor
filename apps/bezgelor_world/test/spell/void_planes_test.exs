defmodule BezgelorWorld.Spell.VoidPlanesTest do
  @moduledoc """
  GitHub #1039: who is in the Void is shown nothing of the world, and nobody in the world is shown them. The client does
  not do it by itself (it never reads the mask of ServerPlaneVisibility that says where a unit is seen), so the server
  takes the units from it and gives them back (`BezgelorWorld.Planes`). Here from the clients' side: what each has after
  the creates and destroys it was sent (`BezgelorWorld.SeeingClient`).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.SpellInit
  alias BezgelorWorld.{Planes, SeeingClient}
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  @slinger 7
  @void_slip 58_428
  # "[Dungeon] Generic - Add Boss to Void": planes 5.
  @boss_to_void 79_236
  @flamethrower 76_209
  @planes_opcode :server_plane_visibility_spell_slinger_void

  setup do
    previous = Application.get_env(:bezgelor_world, :player_view)
    Application.put_env(:bezgelor_world, :player_view, range: 200.0)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_world, :player_view, previous),
        else: Application.delete_env(:bezgelor_world, :player_view)
    end)

    packet_log()
    {zone, world_id} = start_zone(945_000)
    {:ok, zone: zone, world_id: world_id}
  end

  # A player with a client that sees. (`near`: metres before the others)
  defp enter(zone, id, opts \\ []) do
    position = ahead(@pos, 0.0, Keyword.get(opts, :near, 0.0))
    conn = SeeingClient.start(zone, id, position)

    guid =
      enter_player(
        zone,
        id,
        [class: @slinger, level: 12, position: position, health: 100_000, connection: conn] ++
          opts
      )

    SeeingClient.look(conn)
    {guid, conn}
  end

  defp slip(zone, guid) do
    cast(zone, guid, {:spell4, @void_slip}, 0)
    eventually(fn -> planes(zone, guid) == Planes.void() end, 3_000, "not in the Void")
  end

  # The creature casts "Add Boss to Void" on itself.
  defp to_void(ctx, boss) do
    pid = GenServer.whereis(Instance.via_tuple(ctx.world_id, 1))

    send(
      pid,
      {:creature_delayed_cast, boss, %{spell4_id: @boss_to_void, target_id: boss, fight: nil}}
    )
  end

  defp planes(zone, guid), do: PlayerAuras.planes(zone_state(zone).player_info[guid] || %{})

  defp sees(conn, guids), do: Enum.filter(guids, &SeeingClient.has?(conn, &1))

  defp shown(conn, guids, message \\ "not all shown") do
    eventually(fn -> Enum.sort(sees(conn, guids)) == Enum.sort(guids) end, 3_000, message)
    assert SeeingClient.created_twice(conn) == []
  end

  defp gone(conn, guids, message \\ "still shown"),
    do: eventually(fn -> sees(conn, guids) == [] end, 3_000, message)

  defp passive(zone, guid),
    do: :ok = Instance.update_creature(zone, guid, &Map.put(&1, :script_flags, %{passive: true}))

  defp creatures(ctx) do
    foe = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 20.0), health: 5_000, level: 12)
    npc = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 12.0), faction: 166)
    passive(ctx.zone, foe)
    passive(ctx.zone, npc)
    # (EntityType 8, a Door; 5, a harvest node; 10, a Simple unit)
    scenery =
      for {type, n} <- [{8, 14.0}, {5, 16.0}, {10, 18.0}],
          do: spawn_creature(ctx.world_id, ahead(@pos, 0.0, n), entity_type: type)

    %{foe: foe, npc: npc, scenery: scenery}
  end

  test "creatures and NPCs go with the slip and come back, doors, nodes and clickables stay",
       ctx do
    %{foe: foe, npc: npc, scenery: scenery} = creatures(ctx)
    {guid, conn} = enter(ctx.zone, 1)
    shown(conn, [foe, npc | scenery])
    flush_sent()

    slip(ctx.zone, guid)
    gone(conn, [foe, npc])
    assert sees(conn, scenery) == scenery

    # The client is told of its planes before it loses a unit.
    opcodes =
      for {opcode, _} <- collect(100, 1),
          opcode in [@planes_opcode, :server_entity_destroy],
          do: opcode

    assert [@planes_opcode, :server_entity_destroy | _] = opcodes

    # Moving about in the Void brings nothing back.
    SeeingClient.step(conn, ahead(@pos, 0.0, 9.0))
    assert sees(conn, [foe, npc]) == []

    eventually(fn -> planes(ctx.zone, guid) == Planes.world() end, 6_000)
    shown(conn, [foe, npc | scenery], "not back after the Void")
  end

  test "what changed meanwhile is as it is now: health, a unit that came, one that went", ctx do
    %{foe: foe, npc: npc} = creatures(ctx)
    {guid, conn} = enter(ctx.zone, 1)
    shown(conn, [foe, npc])
    slip(ctx.zone, guid)
    gone(conn, [foe, npc])

    Instance.update_creature(ctx.zone, foe, &put_in(&1.entity.health, 1_234))
    late = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 6.0), faction: 166)
    passive(ctx.zone, late)
    GenServer.whereis(Instance.via_tuple(ctx.world_id, 1)) |> send({:introduce_creature, late})
    zone_state(ctx.zone)
    refute SeeingClient.has?(conn, late), "a unit that came to the world was shown in the Void"
    Instance.update_creature(ctx.zone, npc, &Map.put(&1, :despawned, true))

    eventually(fn -> planes(ctx.zone, guid) == Planes.world() end, 6_000)
    shown(conn, [foe, late])
    refute SeeingClient.has?(conn, npc)

    # The create the client got is that of the creature as it stands, but for the time in it (bytes 23 to 26).
    timeless = fn <<head::binary-23, _time::32, rest::binary>> -> {head, rest} end

    create = fn c ->
      c |> BezgelorProtocol.CreatureView.packets_for() |> hd() |> elem(1) |> timeless.()
    end

    now = creature(ctx.zone, foe)
    assert timeless.(SeeingClient.create_of(conn, foe)) == create.(now)

    refute timeless.(SeeingClient.create_of(conn, foe)) ==
             create.(put_in(now.entity.health, 5_000))
  end

  test "two clients: neither has the other while one is in the Void, and no word of them goes across",
       ctx do
    {a, conn_a} = enter(ctx.zone, 1)
    {b, conn_b} = enter(ctx.zone, 2, near: 5.0)
    shown(conn_a, [b])
    shown(conn_b, [a])

    slip(ctx.zone, a)
    gone(conn_a, [b])
    gone(conn_b, [a])

    # (a movement of either is relayed to who has them: `relay_from_player/4`)
    flush_sent()
    Instance.relay_from_player(ctx.zone, a, :server_entity_command, <<a::little-32, 0::96>>)
    Instance.relay_from_player(ctx.zone, b, :server_entity_command, <<b::little-32, 0::96>>)
    zone_state(ctx.zone)
    refute_receive {:sent, _, :server_entity_command, _}, 200

    # The once-a-second sync of the pairs does not bring them together.
    Process.sleep(1_200)
    assert sees(conn_a, [b]) == [] and sees(conn_b, [a]) == []

    eventually(fn -> planes(ctx.zone, a) == Planes.world() end, 6_000)
    shown(conn_a, [b], "the other player is not back")
    shown(conn_b, [a], "the slinger is not back for the other")
  end

  test "three clients: two in the Void see each other and not the third, whenever each went",
       ctx do
    {a, conn_a} = enter(ctx.zone, 1)
    {b, conn_b} = enter(ctx.zone, 2, near: 5.0)
    {c, conn_c} = enter(ctx.zone, 3, near: 10.0)

    for {conn, others} <- [{conn_a, [b, c]}, {conn_b, [a, c]}, {conn_c, [a, b]}],
        do: shown(conn, others)

    slip(ctx.zone, a)
    gone(conn_a, [b, c])
    Process.sleep(700)
    slip(ctx.zone, b)
    shown(conn_a, [b], "the second to slip is not shown to the first")
    shown(conn_b, [a], "the first is not shown to the second")
    gone(conn_b, [c])
    gone(conn_c, [a, b])

    # The first is back in the world: gone for the second, who is still there, and back for the third.
    eventually(fn -> planes(ctx.zone, a) == Planes.world() end, 6_000)
    shown(conn_c, [a])
    shown(conn_a, [c])
    gone(conn_a, [b])
    gone(conn_b, [a])

    eventually(fn -> planes(ctx.zone, b) == Planes.world() end, 6_000)

    for {conn, others} <- [{conn_a, [b, c]}, {conn_b, [a, c]}, {conn_c, [a, b]}],
        do: shown(conn, others)
  end

  test "a player who enters meanwhile does not get who is in the Void, and gets them after",
       ctx do
    {a, conn_a} = enter(ctx.zone, 1)
    slip(ctx.zone, a)
    {b, conn_b} = enter(ctx.zone, 2, near: 5.0)
    assert sees(conn_b, [a]) == []
    assert sees(conn_a, [b]) == []
    eventually(fn -> planes(ctx.zone, a) == Planes.world() end, 6_000)
    shown(conn_b, [a])
    shown(conn_a, [b])
  end

  test "a boss in both planes stays in sight", ctx do
    boss = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 10.0), health: 1_000_000, level: 12)
    passive(ctx.zone, boss)
    to_void(ctx, boss)
    eventually(fn -> Planes.of_creature(creature(ctx.zone, boss)) == {5, 5} end)
    {guid, conn} = enter(ctx.zone, 1)
    shown(conn, [boss])
    slip(ctx.zone, guid)
    Process.sleep(1_200)
    assert SeeingClient.has?(conn, boss)
    assert SeeingClient.created_twice(conn) == []
  end

  describe "everything is back" do
    setup ctx do
      units = creatures(ctx)
      {b, conn_b} = enter(ctx.zone, 2, near: 5.0)
      {a, conn} = enter(ctx.zone, 1)
      all = [b, units.foe, units.npc | units.scenery]
      shown(conn, all)
      slip(ctx.zone, a)
      gone(conn, [b, units.foe, units.npc])
      {:ok, a: a, conn: conn, b: b, conn_b: conn_b, all: all}
    end

    test "after a death in the Void", ctx do
      assert {:ok, :killed} = Instance.death_admin(ctx.zone, ctx.a, :kill)
      shown(ctx.conn, ctx.all)
      shown(ctx.conn_b, [ctx.a])
    end

    test "when the aura is taken off", ctx do
      assert {:ok, _} = Instance.clear_auras(ctx.zone, ctx.a)
      shown(ctx.conn, ctx.all)
      shown(ctx.conn_b, [ctx.a])
    end

    test "after a second press", ctx do
      Process.sleep(1_100)
      cast(ctx.zone, ctx.a, {:spell4, @void_slip}, 0, 2)

      eventually(
        fn -> planes(ctx.zone, ctx.a) == Planes.world() end,
        1_000,
        "the second press did not end it"
      )

      shown(ctx.conn, ctx.all)
      shown(ctx.conn_b, [ctx.a])
    end

    test "for the player who comes in again after a logout, and nothing of them stays with the other",
         ctx do
      assert {:ok, _entity} = Instance.leave(ctx.zone, ctx.a)
      gone(ctx.conn_b, [ctx.a])
      {a, conn} = enter(ctx.zone, 1)
      shown(conn, ctx.all)
      shown(ctx.conn_b, [a])
    end

    test "in the next zone after a change of world", ctx do
      assert {:ok, _entity, _spells} = Instance.transfer_out(ctx.zone, ctx.a)
      {next, next_world} = start_zone(946_000)
      npc = spawn_creature(next_world, ahead(@pos, 0.0, 12.0), faction: 166)
      {_, conn} = enter(next, 1)
      shown(conn, [npc])
    end
  end

  test "a player who is gone from the Void with their connection leaves nothing behind", ctx do
    {b, conn_b} = enter(ctx.zone, 2, near: 5.0)
    conn = SeeingClient.start(ctx.zone, 1, @pos)

    a =
      enter_player(ctx.zone, 1,
        class: @slinger,
        level: 12,
        position: @pos,
        health: 100_000,
        connection: conn
      )

    SeeingClient.look(conn)
    shown(conn_b, [a])
    slip(ctx.zone, a)
    Process.unlink(conn)
    Process.exit(conn, :kill)

    eventually(
      fn -> not Map.has_key?(zone_state(ctx.zone).player_info, a) end,
      10_000,
      "still in the zone"
    )

    assert sees(conn_b, [a]) == []
    assert Map.get(zone_state(ctx.zone), :player_views, %{}) == %{}
    assert b in Map.keys(zone_state(ctx.zone).player_info)
  end

  test "the effects on a unit are in the create that brings it back, with the time left", ctx do
    %{foe: foe} = creatures(ctx)
    {guid, conn} = enter(ctx.zone, 1)
    shown(conn, [foe])
    slip(ctx.zone, guid)

    until = System.monotonic_time(:millisecond) + 20_000

    aura = %{
      effect_unique_id: 77_001,
      effect_id: 48_594,
      spell4_id: 28_262,
      type: 17,
      cc_state: nil,
      caster_guid: guid,
      cast_id: 77_000,
      cast_key: {guid, 77_000},
      stacks: 2,
      applied_at: until - 30_000,
      expires_at: until
    }

    Instance.update_creature(ctx.zone, foe, &Map.put(&1, :auras, %{77_001 => aura}))
    eventually(fn -> planes(ctx.zone, guid) == Planes.world() end, 6_000)
    shown(conn, [foe])

    # The entry as bits, up to the time left, which is not known to the millisecond.
    entry = fn left ->
      %{
        caster_id: guid,
        target_id: foe,
        server_unique_id: 77_000,
        spell4_id: 28_262,
        targets: [
          %{
            unit_id: foe,
            target_flags: 2,
            instance_count: 2,
            effects: [%{spell4_effect_id: 48_594, effect_unique_id: 77_001, time_remaining: left}]
          }
        ]
      }
    end

    [listed] = BezgelorWorld.Zone.PlaneViews.spell_inits(%{77_001 => aura}, foe, until - 15_000)
    assert listed == entry.(15_000)

    create = SeeingClient.create_of(conn, foe)
    lefts = 14_000..20_000

    assert Enum.any?(lefts, &holds?(create, SpellInit.write(entry.(&1), PacketWriter.new()))),
           "no such effect in the create"
  end

  # Is the entry among the create's bits, wherever it starts?
  defp holds?(create, writer) do
    want = PacketWriter.to_binary(writer)
    # (the last byte is filled up)
    bits = bit_size(want) - 40

    Enum.any?(0..7, fn shift ->
      :binary.match(shifted(create, shift), binary_part(want, 0, div(bits, 8))) != :nomatch
    end)
  end

  # The client's bits run from the lowest of each byte.
  defp shifted(data, 0), do: data

  defp shifted(data, n) do
    number = :binary.decode_unsigned(data, :little)
    :binary.encode_unsigned(Bitwise.bsr(number, n), :little)
  end

  test "a cast under way ends for the client that loses its caster, and is there when it is back",
       ctx do
    foe = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 10.0), health: 1_000_000, level: 12)
    passive(ctx.zone, foe)
    {guid, conn} = enter(ctx.zone, 1)
    shown(conn, [foe])

    # A cast that has not gone off, as `Spell.Caster` keeps one.
    start = %BezgelorProtocol.Packets.World.ServerSpellStart{
      server_unique_id: 88_001,
      spell4_id: 41_187,
      caster_id: foe
    }

    caster = %{
      BezgelorWorld.Spell.Caster.new()
      | pending: %{88_001 => %{begun: start, spell4: %{id: 41_187}}}
    }

    pid = GenServer.whereis(Instance.via_tuple(ctx.world_id, 1))
    :sys.replace_state(pid, fn state -> put_in(state.creature_casters[foe], caster) end)
    flush_sent()

    slip(ctx.zone, guid)
    assert_receive {:sent, 1, :server_spell_finish, <<88_001::little-32, _::binary>>}, 1_000
    assert_receive {:sent, 1, :server_entity_destroy, <<^foe::little-32, _::binary>>}, 1_000
    refute_received {:sent, 1, :server_spell_start, <<88_001::little-32, _::binary>>}

    eventually(fn -> planes(ctx.zone, guid) == Planes.world() end, 6_000)
    assert_receive {:sent, 1, :server_entity_create, <<^foe::little-32, _::binary>>}, 1_000
    assert_receive {:sent, 1, :server_spell_start, <<88_001::little-32, _::binary>>}, 1_000
  end

  # A beam a script holds on (Gromka's Flamethrower: a hit every half second, until its creature lets go).
  test "a cast that is held on ends for the client that loses its caster, and is drawn once when it is back",
       ctx do
    foe = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 30.0), health: 1_000_000, level: 12)
    passive(ctx.zone, foe)
    {guid, conn} = enter(ctx.zone, 1)
    # (somebody else who sees it all the while)
    {_, other} = enter(ctx.zone, 2, near: 1.0)
    shown(conn, [foe])
    shown(other, [foe])

    send(
      GenServer.whereis(Instance.via_tuple(ctx.world_id, 1)),
      {:creature_delayed_cast, foe,
       %{
         spell4_id: @flamethrower,
         target_id: 0,
         user_initiated: false,
         repeat_ms: 500,
         fight: nil
       }}
    )

    held = fn ->
      for {id, %{shown: [_, _]}} <-
            (zone_state(ctx.zone).creature_casters[foe] || %{pending: %{}}).pending,
          do: id
    end

    eventually(fn -> held.() != [] end, 3_000, "the beam is not held on")
    [cast] = held.()
    flush_sent()

    slip(ctx.zone, guid)

    assert_receive {:sent, 1, :server_spell_finish, <<^cast::little-32, _::binary>>},
                   1_000,
                   "the beam stays drawn"

    assert_receive {:sent, 1, :server_entity_destroy, <<^foe::little-32, _::binary>>}, 1_000
    refute_received {:sent, 2, :server_spell_finish, <<^cast::little-32, _::binary>>}
    # (a hit on its way out as the planes changed)
    flush_sent()

    eventually(fn -> planes(ctx.zone, guid) == Planes.world() end, 6_000)
    shown(conn, [foe])
    assert held.() == [cast], "the beam was over before the slinger was back"

    of_cast =
      for {opcode, <<^cast::little-32, _::binary>>} <- collect(300, 1),
          opcode in [:server_spell_start, :server_spell_go, :server_spell_finish],
          do: opcode

    assert [:server_spell_start, :server_spell_go | hits] = of_cast
    assert Enum.all?(hits, &(&1 == :server_spell_go)), "drawn more than once: #{inspect(of_cast)}"
  end

  test "a player's pet goes and comes with its owner", ctx do
    {a, conn_a} = enter(ctx.zone, 1, class: 2, level: 50)
    {_b, conn_b} = enter(ctx.zone, 2, near: 5.0)
    cast(ctx.zone, a, 27_082, a)

    bot =
      eventually(fn ->
        zone_state(ctx.zone).player_info[a][:pets] |> Kernel.||(%{}) |> Map.keys() |> List.first()
      end)

    shown(conn_a, [bot])
    shown(conn_b, [bot])

    slip(ctx.zone, a)
    gone(conn_b, [bot], "the other player still has the bot")
    assert SeeingClient.has?(conn_a, bot), "the owner lost the bot"

    eventually(fn -> planes(ctx.zone, a) == Planes.world() end, 6_000)
    shown(conn_b, [bot])
    shown(conn_a, [bot])
  end
end
