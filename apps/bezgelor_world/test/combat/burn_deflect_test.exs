defmodule BezgelorWorld.Combat.BurnDeflectTest do
  @moduledoc """
  Damage over time is deflected as it is put on, or not at all: a tick of it never is. Its base's hit result says which
  (retail's logs, docs/design/designed-values.md, "Damage over time is deflected by its hit result").

  Ignite's 34754 has a Damage row that ticks at 0 to 7 s and a Proxy row that casts its closing blow (40841) at 8 s.
  Telekinetic Storm's field puts its damage on each foe as it enters.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000
  @moduletag :capture_log

  @pos {1000.0, 10.0, 1000.0}
  @ignite 34_754
  @storm 32_828
  # Hit result 3 (Spell4HitResults flag 0x20): Laceration, Chemical Burn and Venom, and how many ticks they have; 10: what
  # Atomic Surge leaves, and Pyrokinetic Flame's field
  @never [{60_898, 5}, {60_765, 4}, {81_827, 6}, {38_514, 4}, {43_973, 4}]
  # Hit result 6: Nano Virus' and Nullifier T4's
  @once [70_748, 77_102]
  # Creatures': Smoldering (result 3) and Nature (result 1, every 3 s), put on a player; Toxic Web (result 1) and Bile
  # Expulsion (result 3), fields that strike every 500 ms
  @smoldering 63_319
  @nature 25_206
  @web 48_436
  @bile 61_219
  # CombatLogType Deflect
  @log_deflect 17
  # BaseAvoidChance
  @avoid_chance 101

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp foe(ctx),
    do: spawn_creature(ctx.world_id, ahead(@pos, 0.0, 6.0), level: 50, health: 10_000_000)

  defp spellslinger(ctx, id), do: enter_player(ctx.zone, id, class: 7, level: 50, position: @pos)

  # The chance of the creature to deflect an attack, from now on.
  defp deflects(ctx, mob, chance) do
    :ok =
      Instance.update_creature(ctx.zone, mob, fn c ->
        put_in(c.entity.properties[@avoid_chance], chance) |> Map.put(:auto_attack, false)
      end)
  end

  defp put_on(ctx, caster, spell4, target),
    do:
      Instance.cast_spell(ctx.zone, caster, %{
        spell4_id: spell4,
        target_id: target,
        client_cast_id: 1,
        user_initiated: false
      })

  defp health(ctx, mob), do: creature(ctx.zone, mob).entity.health

  defp burns?(ctx, mob),
    do:
      ctx.zone
      |> creature(mob)
      |> Map.get(:auras, %{})
      |> Map.values()
      |> Enum.any?(&is_map(&1[:periodic]))

  # How often the creature lost health in `ms`.
  defp losses(ctx, mob, from, ms) do
    until = System.monotonic_time(:millisecond) + ms

    Stream.repeatedly(fn ->
      Process.sleep(40)
      health(ctx, mob)
    end)
    |> Enum.reduce_while([from], fn now, seen ->
      if System.monotonic_time(:millisecond) > until,
        do: {:halt, seen},
        else: {:cont, [now | seen]}
    end)
    |> Enum.dedup()
    |> length()
    |> Kernel.-(1)
  end

  test "once Ignite is on, every tick and the closing blow land on a foe that deflects every attack",
       ctx do
    mob = foe(ctx)
    player = spellslinger(ctx, 1)
    full = health(ctx, mob)
    put_on(ctx, player, @ignite, mob)
    eventually(fn -> burns?(ctx, mob) end, 3_000, "Ignite was not put on")
    deflects(ctx, mob, 1.0)

    assert losses(ctx, mob, full, 9_000) == 9, "8 ticks and the closing blow were due"
  end

  test "a deflected Ignite leaves no burn and no closing blow, and is told once", ctx do
    mob = foe(ctx)
    player = spellslinger(ctx, 2)
    deflects(ctx, mob, 1.0)
    full = health(ctx, mob)
    flush_sent()
    put_on(ctx, player, @ignite, mob)
    packets = collect(1_500, 2)

    refute burns?(ctx, mob)
    assert length(for {:server_spell_remove, _} <- packets, do: 1) == 1
    assert length(for {:server_combat_log, _} <- packets, do: 1) == 1
    assert losses(ctx, mob, full, 8_000) == 0, "the closing blow landed after a deflected Ignite"
  end

  test "one of hit result 3 or 10 lands in full on a foe that deflects every attack", ctx do
    for {{spell, ticks}, id} <- Enum.with_index(@never, 10) do
      mob = foe(ctx)
      player = spellslinger(ctx, id)
      deflects(ctx, mob, 1.0)
      full = health(ctx, mob)
      put_on(ctx, player, spell, mob)
      assert losses(ctx, mob, full, 9_500) >= ticks, "ticks of #{spell} were deflected"
    end
  end

  test "any other is deflected whole", ctx do
    for {spell, id} <- Enum.with_index(@once, 20) do
      mob = foe(ctx)
      player = spellslinger(ctx, id)
      deflects(ctx, mob, 1.0)
      full = health(ctx, mob)
      flush_sent()
      put_on(ctx, player, spell, mob)
      packets = collect(3_000, id)

      assert health(ctx, mob) == full, "#{spell} was not deflected"
      assert length(for {:server_combat_log, _} <- packets, do: 1) == 1, "log lines of #{spell}"
    end
  end

  test "a burn already on a foe goes on when the next one is deflected", ctx do
    mob = foe(ctx)
    player = spellslinger(ctx, 3)
    put_on(ctx, player, @ignite, mob)
    eventually(fn -> burns?(ctx, mob) end, 3_000, "Ignite was not put on")
    deflects(ctx, mob, 1.0)
    put_on(ctx, player, @ignite, mob)
    Process.sleep(500)
    assert burns?(ctx, mob)
    assert losses(ctx, mob, health(ctx, mob), 3_000) >= 2
  end

  test "a field is deflected once by the foe in it, not again at each of its looks", ctx do
    mob = foe(ctx)
    player = enter_player(ctx.zone, 4, class: 3, level: 50, position: @pos)
    deflects(ctx, mob, 1.0)
    full = health(ctx, mob)
    flush_sent()
    put_on(ctx, player, @storm, mob)
    packets = collect(4_000, 4)

    assert health(ctx, mob) == full
    assert length(for {:server_combat_log, _} <- packets, do: 1) == 1
  end

  describe "a creature's" do
    test "damage over time follows the same rule: Smoldering lands on who deflects every attack, Nature does not", ctx do
      {player, mob} = struck_player(ctx, 30, 1.0)
      creature_casts(ctx, mob, %{spell4_id: @smoldering, target_id: player, target_position: @pos})
      assert %{hits: hits, deflects: 0} = told(collect(5_500, 30), player)
      assert hits >= 5

      creature_casts(ctx, mob, %{spell4_id: @nature, target_id: player, target_position: @pos})
      assert told(collect(7_000, 30), player) == %{hits: 0, deflects: 1}
    end

    test "field with flag 0x20 is never deflected", ctx do
      {player, mob} = struck_player(ctx, 31, 1.0)
      lay(ctx, mob, player, @bile)
      assert %{hits: hits, deflects: 0} = told(collect(3_500, 31), player)
      assert hits >= 3
    end

    test "other field is deflected as a player enters it: nothing of it strikes until they come in again", ctx do
      {player, mob} = struck_player(ctx, 32, 1.0)
      lay(ctx, mob, player, @web)
      assert told(collect(1_800, 32), player) == %{hits: 0, deflects: 1}

      move(ctx.zone, player, ahead(@pos, 0.0, -40.0))
      assert told(collect(1_500, 32), player) == %{hits: 0, deflects: 0}
      move(ctx.zone, player, @pos)
      assert told(collect(1_000, 32), player) == %{hits: 0, deflects: 1}
    end

    test "aura that it always carries, each tick of it a cast of its own, is deflected once as well", ctx do
      {player, mob} = struck_player(ctx, 34, 1.0)
      tick = %{spell4_id: @web, target_id: player, target_position: @pos, aura_tick_of: 4_000_000}

      for deflects <- [1, 0, 0] do
        creature_casts(ctx, mob, tick)
        assert told(collect(500, 34), player) == %{hits: 0, deflects: deflects}
      end
    end

    test "other field that was not deflected strikes at each tick, whatever the player deflects by then", ctx do
      {player, mob} = struck_player(ctx, 33, 0.0)
      lay(ctx, mob, player, @web)
      eventually(fn -> player(ctx.zone, player).health < 1_000_000_000 end, 3_000, "the web never struck")
      avoids(ctx, player, 1.0)
      flush_sent()
      assert %{hits: hits, deflects: 0} = told(collect(3_000, 33), player)
      assert hits >= 3
    end
  end

  # A player who deflects with that chance, and a creature it sees.
  defp struck_player(ctx, id, chance) do
    mob = foe(ctx)
    player = enter_player(ctx.zone, id, class: 7, level: 50, position: @pos, health: 1_000_000)
    avoids(ctx, player, chance)
    Instance.update_creature(ctx.zone, mob, &Map.put(&1, :auto_attack, false))
    view(mob, zone_state(ctx.zone).player_info[player].connection)
    # (its armor went with its properties: two ticks would kill it)
    set_player_health(ctx.zone, player, 1_000_000_000)
    flush_sent()
    {player, mob}
  end

  defp avoids(ctx, player, chance),
    do: :ok = Instance.update_entity(ctx.zone, player, &Map.put(&1, :properties, %{@avoid_chance => chance, 33 => 0.0}))

  defp lay(ctx, mob, player, spell),
    do: creature_casts(ctx, mob, %{spell4_id: spell, target_id: player, target_position: @pos, field: true})

  defp creature_casts(ctx, mob, request) do
    request = Map.put(request, :user_initiated, false)
    send(GenServer.whereis(Instance.via_tuple(ctx.world_id, 1)), {:creature_delayed_cast, mob, request})
  end

  # The hits and the deflects that `player` was shown.
  defp told(packets, player) do
    hits =
      Enum.flat_map(packets, fn
        {:server_spell_go, data} ->
          for target <- SpellPacketDecode.go(data).targets,
              target.unit_id == player,
              %{damage: %{}} <- target.effects,
              do: :hit

        {:server_spell_effect_result_announce, data} ->
          if SpellPacketDecode.effect_result_announce(data).target_id == player, do: [:hit], else: []

        _ ->
          []
      end)

    # (a log line's type is its first 6 bits)
    deflects = for {:server_combat_log, <<first, _::binary>>} <- packets, Bitwise.band(first, 63) == @log_deflect, do: :deflect
    %{hits: length(hits), deflects: length(deflects)}
  end
end
