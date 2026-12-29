defmodule BezgelorWorld.Death.DeadPoseTest do
  @moduledoc """
  A dead player lies as its corpse until it wakes, for itself and for everyone who
  sees it (owner report 2026-10-21: "when I'm dead a zombie stands in my place. I
  should just be the corpse on the ground"; docs/research/2026-10-21-dead-pose.md).

  In the client the dead pose is the unit's corpse flag (+0x1348), set by
  ServerEntityDeathState with `dead` 1 (0x1403db870 -> 0x14045e740 -> 0x14045ec90)
  or by a create whose Health stat is 0 (0x140456960), and played by the unit's
  animation update (0x14046cdc0). Only an alive death state, a create with
  health, unit flags without 0x100 (message 0x0889) or a cinematic take it away.
  A ghost unit never takes it (its type is in mask 0x1042ce5d12) and is drawn as a
  player: it stood on the corpse.

  A real zone with a creature that kills the player, a watcher who saw it die, a
  watcher who arrives later, and Wake Here; every packet checked by the client
  oracle when it is available (`CombatCase.packet_log/0`).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Ability.Wallet
  alias BezgelorWorld.Death
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @owner 20
  @watcher 21
  @late 22
  @ghost_type 23

  # Built at start-up on a server (`BezgelorWorld.Application`), where no wake has to wait for them.
  setup_all do
    BezgelorWorld.HoloCrypt.warm()
    BezgelorWorld.BindPoint.all()
    :ok
  end

  setup do
    keys = [:death_penalty, :death_overrides, :death_ghost, :ability_store]
    saved = for key <- keys, do: {key, Application.get_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :death_penalty, :gentle)
    Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 0})
    Application.delete_env(:bezgelor_world, :death_ghost)
    Application.put_env(:bezgelor_world, :ability_store, :memory)

    on_exit(fn ->
      for {key, value} <- saved,
          do:
            if(value == nil,
              do: Application.delete_env(:bezgelor_world, key),
              else: Application.put_env(:bezgelor_world, key, value)
            )
    end)

    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  test "killed by a creature: the corpse lies until Wake Here, for the player, a watcher and a later arrival",
       ctx do
    Wallet.set_memory(@owner, 1_000)
    player = enter_player(ctx.zone, @owner, position: @pos, health: 1_000)
    enter_player(ctx.zone, @watcher, position: ahead(@pos, 0.0, 12.0), health: 1_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 1_000_000, level: 15)

    Instance.creature_enter_combat(ctx.zone, creature, player)
    eventually(fn -> player(ctx.zone, player).health < 1_000 end, 6_000, "never hit")
    flush_sent()
    set_player_health(ctx.zone, player, 1)

    eventually(
      fn -> zone_state(ctx.zone).player_info[player].ghost != nil end,
      6_000,
      "never died"
    )

    # Dead for a while: the creature leaves combat, the zone and its creatures tick.
    owner = collect(2_500, @owner)
    watcher = collect(200, @watcher)

    # The player: its death state (dead), then the dialog without a ghost unit.
    died = index(owner, &death_state?(&1, player, 1))
    assert died, "the player got no death state: #{inspect(ops(owner))}"
    shown = index(owner, &match?({:server_resurrection_show, _}, &1))
    assert shown && shown > died, "the dialog before the death state: #{inspect(ops(owner))}"
    assert resurrection_show(elem(Enum.at(owner, shown), 1)) == %{ghost: 0, dead: 1}

    # Nothing after the death stands the corpse up or puts a standing ghost on it.
    assert_lies(Enum.drop(owner, died), player, "the player")

    assert index(watcher, &death_state?(&1, player, 1)),
           "the watcher never saw it die: #{inspect(ops(watcher))}"

    assert_lies(watcher, player, "the watcher")

    # Someone who comes into view now gets the player created dead (Health 0).
    enter_player(ctx.zone, @late, position: ahead(@pos, 0.0, 20.0), health: 1_000)
    late = collect(1_000, @late)
    creates = for {:server_entity_create, data} <- late, do: create_unit(data)
    assert [%{type: 20, health: 0}] = Enum.filter(creates, &(&1.guid == player))
    assert_lies(late, player, "the later arrival")

    # Wake Here: the alive death state stands the corpse up for everyone, the dialog is told.
    flush_sent()
    Instance.resurrect(ctx.zone, player, Death.flag(:wake_here))
    # Half its health, read as it wakes: the creature notices it anew and strikes within a second or two.
    woken = player(ctx.zone, player)
    assert woken.health >= round(woken.max_health * 0.5)

    woke = collect(1_000, @owner)
    rez = index(woke, &death_state?(&1, player, 0))
    assert rez, "no alive death state: #{inspect(ops(woke))}"
    alive = index(woke, &match?({:server_resurrection_show, _}, &1))
    assert alive > rez
    assert resurrection_show(elem(Enum.at(woke, alive), 1)).dead == 0

    refute Enum.any?(
             woke,
             &match?({op, _} when op in [:server_movement_control, :server_entity_destroy], &1)
           )

    for id <- [@watcher, @late] do
      assert index(collect(300, id), &death_state?(&1, player, 0)),
             "player #{id} never saw it wake"
    end
  end

  test "a Holo-Crypt wake stands the corpse up before the move", ctx do
    player = enter_player(ctx.zone, @owner, position: @pos, health: 1_000)
    enter_player(ctx.zone, @watcher, position: ahead(@pos, 0.0, 12.0), health: 1_000)
    flush_sent()

    assert {:ok, :killed} = Instance.death_admin(ctx.zone, player, :kill)
    owner = collect(500, @owner)
    assert index(owner, &death_state?(&1, player, 1))
    assert_lies(owner, player, "the player")

    flush_sent()
    Instance.resurrect(ctx.zone, player, Death.flag(:holocrypt))
    assert index(collect(500, @owner), &death_state?(&1, player, 0))
    assert index(collect(200, @watcher), &death_state?(&1, player, 0))
  end

  # -- what stands a corpse up --------------------------------------------------------

  defp assert_lies(packets, player, who) do
    standing =
      Enum.filter(packets, fn
        # Alive again.
        {:server_entity_death_state, _} = p ->
          death_state?(p, player, 0)

        # Created again with health, or a ghost unit drawn as a player.
        {:server_entity_create, data} ->
          (u = create_unit(data)).type == @ghost_type or (u.guid == player and u.health > 0)

        # Control moved to another unit (a ghost).
        {:server_movement_control, _} ->
          true

        # A stand state of the body.
        {:server_entity_stand_state, <<^player::little-32, _::binary>>} ->
          true

        # Health back while dead.
        {op, <<^player::little-32, health::little-32, _::binary>>}
        when op in [:server_player_health_update, :server_entity_health_update] ->
          health > 0

        _ ->
          false
      end)

    assert standing == [],
           "#{who}: packets that stand the corpse up: #{inspect(Enum.map(standing, &elem(&1, 0)))}"
  end

  # ServerEntityDeathState: unit 32, dead 1, reason 5, rez health 32.
  defp death_state?({:server_entity_death_state, data}, unit, dead) do
    {:ok, u, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, d, _} = PacketReader.read_bits(r, 1)
    u == unit and d == dead
  end

  defp death_state?(_, _, _), do: false

  # ServerResurrectionShow: ghost 32, cost 32, countdown 32, dead 1 (client unpack 0x14008def0).
  defp resurrection_show(data) do
    {:ok, ghost, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, _cost, r} = PacketReader.read_bits(r, 32)
    {:ok, _countdown, r} = PacketReader.read_bits(r, 32)
    {:ok, dead, _} = PacketReader.read_bits(r, 1)
    %{ghost: ghost, dead: dead}
  end

  # ServerEntityCreate: guid, type and, for a player, its Health stat (the model as
  # `ServerEntityCreate` writes it, then CreateFlags and the stats).
  defp create_unit(data) do
    {:ok, guid, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, type, r} = PacketReader.read_bits(r, 6)
    %{guid: guid, type: type, health: if(type == 20, do: player_health(r))}
  end

  defp player_health(r) do
    {:ok, _id, r} = PacketReader.read_bits(r, 64)
    {:ok, _realm, r} = PacketReader.read_bits(r, 14)
    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _race_class_sex, r} = PacketReader.read_bits(r, 12)
    {:ok, _group, r} = PacketReader.read_bits(r, 64)
    {:ok, pets, r} = PacketReader.read_bits(r, 8)
    r = skip(r, pets * 32)
    {:ok, _guild, r} = PacketReader.read_wide_string(r)
    {:ok, _guild_type, r} = PacketReader.read_bits(r, 4)
    {:ok, guilds, r} = PacketReader.read_bits(r, 5)
    r = skip(r, guilds * 64)
    {:ok, bones, r} = PacketReader.read_bits(r, 6)
    r = skip(r, bones * 32)
    {:ok, _pvp_unknown_title, r} = PacketReader.read_bits(r, 25)
    {:ok, _create_flags, r} = PacketReader.read_bits(r, 8)
    {:ok, count, r} = PacketReader.read_bits(r, 5)
    stat_health(r, count)
  end

  defp stat_health(_r, 0), do: nil

  defp stat_health(r, n) do
    {:ok, stat, r} = PacketReader.read_bits(r, 5)
    {:ok, type, r} = PacketReader.read_bits(r, 2)
    {:ok, value, r} = PacketReader.read_bits(r, 32)
    r = if type == 2, do: skip(r, 32), else: r
    if stat == 0, do: value, else: stat_health(r, n - 1)
  end

  defp skip(r, 0), do: r

  defp skip(r, bits) do
    n = min(bits, 32)
    {:ok, _, r} = PacketReader.read_bits(r, n)
    skip(r, bits - n)
  end

  defp index(packets, fun), do: Enum.find_index(packets, fun)
  defp ops(packets), do: Enum.map(packets, &elem(&1, 0))
end
