defmodule BezgelorWorld.Quest.SoulrotSurvivorTest do
  @moduledoc """
  "Soulrot Survivor" (7907, Wilderrun, Kel Ulgar; GitHub #3644): Soulrot Canisters (38434) stand in a mist that hurts
  who comes near, and are destroyed with Lopp Grenades (Spell4 69084, 12 m) from outside it.

  Player report 3997: nothing shows round the canisters. In a retail recording each stands in a red circle with purple
  mist (https://www.youtube.com/watch?v=TgZX9iYvPZw&t=1641), Spell4 69079 "Q7907 - Damage Aura", and there is no
  interaction prompt; the grenade is on the quest tracker with the T key.
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.CombatCase, only: [move: 3, spawn_creature: 3, view: 2]

  import BezgelorWorld.ScriptCase,
    only: [start_zone: 1, connection: 0, connection: 1, enter: 3, collect_packets: 1, collect_packets_for: 1, eventually: 2]

  alias BezgelorData.{StandingAuras, Store}
  alias BezgelorProtocol.{CreatureView, PacketWriter, ServerMessages}
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Handler.QuestHandler.CastObjectiveAbility
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Creatures, Hazards, Instance}

  @quest 7907
  @objective 14_193
  @canister 38_434
  @aura 69_079
  @circle 10_876
  @grenade 69_084
  @osun 691
  @spot {3304.698, -660.0826, -4086.926}

  setup do
    character = System.unique_integer([:positive])
    MemoryStore.reset(character)
    on_exit(fn -> MemoryStore.reset(character) end)

    MemoryStore.save_quest(character, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: [0],
      reset: nil
    })

    {world, 1} = zone = start_zone(scripts: [])
    canister = spawn_creature(world, @spot, creature_id: @canister, faction: @osun, level: 38, health: 1_000, entity_type: 10)
    %{character: character, zone: zone, canister: canister}
  end

  test "the data: the canister's aura is the quest's Soulrot Mist, a 5 m circle that ticks every 500 ms" do
    assert StandingAuras.get(@canister) == @aura
    assert [%{id: @circle, param00: 5.0}] = Store.get_spell4_telegraphs(@aura)
    assert [%{tickTime: 500}] = Enum.filter(Store.get_spell4_effects(@aura), &(&1.effectType == 8))
    assert %{spell: @aura, every_ms: 500, reach: 5.0} = Hazards.all()[@canister]
  end

  test "the grenade is on the quest tracker", %{character: character} do
    log = QuestLog.new([%{id: @quest, state: QuestLog.state(:accepted), objectives: [0]}])
    assert MapSet.member?(Abilities.wanted(log), {@grenade, @objective})
    assert MemoryStore.dump(character).quests[@quest].objectives == [0]
  end

  test "who comes to see a canister is shown its circle, which is never finished", ctx do
    packets = view_packets(ctx)
    cast = StandingAuras.cast_id(ctx.canister)
    ops = Enum.map(packets, &elem(&1, 0))

    assert [:server_spell_finish, :server_spell_start, :server_spell_go] = Enum.take(ops, -3)
    assert hd(ops) == :server_entity_create

    start = ServerMessages.decode(:server_spell_start, packets[:server_spell_start])
    assert %{cast_id: ^cast, spell4_id: @aura, caster_id: caster} = start
    assert caster == ctx.canister
    assert [%{telegraph_id: @circle, unit_id: ^caster}] = start.telegraphs
  end

  test "a dead canister shows none", ctx do
    :ok = Instance.update_creature(ctx.zone, ctx.canister, &%{&1 | ai: %{&1.ai | state: :dead}})
    refute Keyword.has_key?(view_packets(ctx), :server_spell_start)
  end

  # The client keeps the circle of a cast until it is told of its end: it stayed round the body.
  test "the circle ends for who saw it when its unit is killed", ctx do
    player = player(ctx, 9.0)
    cast = StandingAuras.cast_id(ctx.canister)
    Instance.damage_creature(ctx.zone, ctx.canister, player, 1_000_000)
    packets = collect_packets_for(500)
    assert Enum.any?(packets, &match?({:server_spell_finish, <<^cast::little-32, _::bits>>}, &1))
  end

  test "the mist hurts who stands in it, every 500 ms", ctx do
    player = player(ctx, 7.0)
    full = health(ctx, player)
    step(ctx, player, 3.0)
    packets = collect_packets_for(1_900)
    assert health(ctx, player) < full

    # Its ticks are Gos of the cast the client knows: nothing starts, nothing ends.
    # (1.9 s hold four ticks; a busy machine drops some.)
    assert length(ticks(ctx, packets)) in 2..5
    refute Enum.any?(packets, &(elem(&1, 0) in [:server_spell_start, :server_spell_finish]))
  end

  test "a tick names only whom it struck, and takes its entry off them again right after, at every client", ctx do
    # The row lasts until it is removed, and the aura's cast has no end: left there, the client kept the debuff on a player
    # who had walked out.
    other = other_viewer(ctx, 9.0)
    player = player(ctx, 7.0, luck: false)
    step(ctx, player, 3.0)
    cast = StandingAuras.cast_id(ctx.canister)

    messages = messages_for(1_900)

    # The Gos and removals of the aura's cast, in the order they came: the first tick's.
    of_cast = fn packets ->
      for({op, <<^cast::little-32, _::bits>> = data} <- packets, op in [:server_spell_go, :server_spell_buff_remove], do: {op, data})
      |> Enum.take(2)
    end

    mine = of_cast.(for {:sent, op, data, _} <- messages, do: {op, data})
    theirs = of_cast.(for {^other, {:sent, op, data, _}} <- messages, do: {op, data})

    for packets <- [mine, theirs] do
      assert [server_spell_go: go, server_spell_buff_remove: removal] = packets
      assert [%{unit_id: ^player}] = ServerMessages.decode(:server_spell_go, go).targets
      # (server_unique_id, a count of 32 bits, the units)
      assert <<^cast::little-32, 1::little-32, ^player::little-32, _::bits>> = removal
    end
  end

  test "who wakes up in the mist has five seconds to walk out of it", ctx do
    saved = Application.get_env(:bezgelor_world, :death_overrides)
    Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 0, cost: 0, wake_here_cooldown_ms: 0})

    on_exit(fn ->
      if saved,
        do: Application.put_env(:bezgelor_world, :death_overrides, saved),
        else: Application.delete_env(:bezgelor_world, :death_overrides)
    end)

    player = player(ctx, 3.0, luck: false)
    assert {:ok, :killed} = Instance.death_admin(ctx.zone, player, :kill)
    collect_packets(300)
    :ok = Instance.resurrect(ctx.zone, player, BezgelorWorld.Death.flag(:wake_here))
    assert eventually(fn -> health(ctx, player) > 0 end, 3_000)

    assert ticks(ctx, collect_packets_for(4_000)) == []
    assert eventually(fn -> ticks(ctx, collect_packets_for(500)) != [] end, 6_000)
  end

  test "between the circle and the canister's reach the tick strikes nobody and sends nothing", ctx do
    player = player(ctx, 5.8)
    full = health(ctx, player)
    packets = collect_packets_for(1_200)
    # (it did tick)
    assert Map.has_key?(canister_state(ctx), :hazard_ready_at)
    assert health(ctx, player) == full
    refute Keyword.has_key?(packets, :server_spell_go)
  end

  test "outside its reach nobody is hurt", ctx do
    player = player(ctx, 7.0)
    full = health(ctx, player)
    packets = collect_packets_for(1_200)
    assert health(ctx, player) == full
    refute Keyword.has_key?(packets, :server_spell_go)
  end

  test "a captive in the circle is spared, the player beside it is not", ctx do
    # A Kel Ulgar Captive (38197, faction 363) stands 4.9 m from a canister, in the cage of "Unchained" (7905).
    {x, y, z} = @spot
    {world, 1} = ctx.zone
    captive = spawn_creature(world, {x - 4.9, y, z}, creature_id: 38_197, faction: 363, level: 38, health: 10_000)
    player = player(ctx, 7.0, luck: false)
    step(ctx, player, 3.0)

    struck =
      for {:server_spell_go, go} <- ticks(ctx, collect_packets_for(1_900)),
          %{unit_id: unit} <- ServerMessages.decode(:server_spell_go, go).targets,
          do: unit

    assert player in struck
    refute captive in struck
  end

  test "a grenade from outside the circle counts at once; the canister goes with the blast, 1.2 s on", ctx do
    player = player(ctx, 9.0)
    thrown = System.monotonic_time(:millisecond)
    throw_grenade(ctx, player)
    assert eventually(fn -> objectives(ctx) == [1] end, 5_000)
    # The hit does not take it from the thrower's view: it stands while the grenade flies ...
    refute MapSet.member?(Instance.hidden_units(ctx.zone, player), ctx.canister)
    # ... and goes for everybody.
    assert eventually(fn -> Instance.creatures_in_range(ctx.zone, @spot, 5.0) == [] end, 10_000)
    assert System.monotonic_time(:millisecond) - thrown >= 1_200
    assert destroyed?(collect_packets(200), ctx.canister)
  end

  test "the grenade flies to the canister and bursts there: it is the cast's primary target and in the Go", ctx do
    player = player(ctx, 9.0)
    throw_grenade(ctx, player)
    canister = ctx.canister
    assert_receive {:sent, :server_spell_confirm_cast, confirm, _}, 5_000
    assert %{target_id: ^canister} = ServerMessages.decode(:server_spell_confirm_cast, confirm)

    # (its DespawnUnit row: the client plays target visuals only on a unit the Go lists)
    assert_receive {:sent, :server_spell_go, go, _}, 5_000
    assert [%{unit_id: ^canister, flags: flags, effects: [%{spell4_effect_id: 173_110}]}] = SpellPacketDecode.go(go).targets
    assert Bitwise.band(flags, 0x4) != 0
  end

  test "Kiyai and Andro sit in boxes on the Ulgar Skybridge" do
    spawns = DesignedSpawns.for_world(22)

    for lopp <- [37_927, 37_928] do
      at = Enum.find(spawns, &(&1.creature_id == lopp and near?(&1.position, [3260.0, -706.5, -4158.0], 10.0)))
      assert at, "no #{lopp} on the bridge"
      assert Enum.any?(spawns, &(&1.creature_id == 40_511 and near?(&1.position, at.position, 0.5)))
    end
  end

  defp near?([x, y, z], [a, b, c], reach), do: :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2) <= reach

  defp view_packets(ctx) do
    [creature] = Instance.creatures_in_range(ctx.zone, @spot, 5.0, true)
    creature |> Creatures.view_state() |> CreatureView.packets_for()
  end

  # Every message of the next `ms`, in the order they came.
  defp messages_for(ms), do: messages_until(System.monotonic_time(:millisecond) + ms)

  defp messages_until(deadline) do
    receive do
      message -> [message | messages_until(deadline)]
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> []
    end
  end

  # A second player with a connection of their own, whose packets come as `{:other_client, packet}`.
  defp other_viewer(ctx, metres) do
    test = self()
    {x, y, z} = @spot

    relay =
      spawn_link(fn -> Stream.repeatedly(fn -> receive(do: (packet -> send(test, {:other_client, packet}))) end) |> Stream.run() end)

    conn = connection(relay)
    id = System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    enter(ctx.zone, conn, id: id, position: {x + metres, y, z}, character: [class: 1, level: 38, faction_id: 167])
    view(ctx.canister, conn)
    :other_client
  end

  defp canister_state(ctx), do: Enum.find(Instance.creatures_in_range(ctx.zone, @spot, 5.0), &(&1.entity.guid == ctx.canister))

  # The canister's Gos among `packets`.
  defp ticks(ctx, packets) do
    cast = StandingAuras.cast_id(ctx.canister)
    Enum.filter(packets, &match?({:server_spell_go, <<^cast::little-32, _::bits>>}, &1))
  end

  defp step(ctx, player, metres) do
    {x, y, z} = @spot
    move(ctx.zone, player, {x + metres, y, z})
  end

  # An Exile of level 38, `metres` from the canister (`luck: false`: no hit is deflected).
  defp player(ctx, metres, opts \\ []) do
    {x, y, z} = @spot
    conn = connection()
    row = [class: 1, level: 38, faction_id: 167]
    player = enter(ctx.zone, conn, [id: ctx.character, position: {x + metres, y, z}, character: row] ++ opts)
    view(ctx.canister, conn)
    collect_packets(100)
    player
  end

  defp throw_grenade(%{zone: {world, 1}, canister: canister}, player) do
    {x, y, z} = @spot

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(17)
      |> PacketWriter.write_bits(@grenade, 18)
      |> PacketWriter.write_uint32(canister)
      |> PacketWriter.write_float32(x)
      |> PacketWriter.write_float32(y)
      |> PacketWriter.write_float32(z)
      |> PacketWriter.to_binary()

    session = %{world_id: world, instance_id: 1, entity_guid: player}
    assert {:ok, _} = CastObjectiveAbility.handle(payload, %{session_data: session})
  end

  defp health(ctx, player) do
    {:ok, %{health: health}} = Instance.get_entity(ctx.zone, player)
    health
  end

  defp objectives(ctx), do: MemoryStore.dump(ctx.character).quests[@quest].objectives

  defp destroyed?(packets, unit) do
    Enum.any?(packets, fn
      {:server_entity_destroy, <<^unit::little-32, _::binary>>} -> true
      _ -> false
    end)
  end
end
